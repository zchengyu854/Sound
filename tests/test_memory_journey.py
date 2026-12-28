"""Inspect actual chat inputs across sessions. The reply model itself is a stub."""
import json
import unittest

import test_characters


class MemoryJourneyTests(unittest.TestCase):
    def setUp(self):
        # Compose the existing temporary service without inheriting its test methods.
        self.app = test_characters.CharacterTests()
        self.app.setUp()
        self.addCleanup(self.app.tearDown)
        self.app.response = '{"items":[]}'
        self.person = self.app.character()
        self.original = self.app.conversation(self.person)

    def ask(self, conversation, question="我有什么饮食偏好？", mode="standard"):
        index = len(self.app.histories)
        reply = self.app.send(conversation, question, mode=mode)
        self.assertEqual(reply["status"], "complete")
        self.app.wait(lambda: not self.app.store.gate.locked())
        history = self.app.histories[index]
        self.assertEqual(history[-1], {"role": "user", "content": question})
        return history

    def facts(self, history):
        payload = history[0]["content"].split("<character_data>", 1)[1].split("</character_data>", 1)[0]
        return json.loads(payload)["memories"]

    def test_candidate_needs_approval_and_deletion_leaves_recent_source_in_original_chat(self):
        source = "我喜欢清淡的食物。"
        self.ask(self.original, source)
        self.app.response = None  # Fixture extracts a single fact from the first user message.
        self.app.refresh(self.person)
        candidate, = self.app.candidates(self.person)
        self.assertEqual(candidate["source_text"], source)
        self.app.response = '{"items":[]}'
        second = self.app.conversation(self.person)
        self.assertEqual(self.facts(self.ask(second)), [])
        self.assertEqual(self.app.review(self.person, candidate).status_code, 200)
        expected = [{"key": candidate["key"], "content": candidate["content"]}]
        self.assertEqual(self.facts(self.ask(second, mode="realtime")), expected)

        item, = self.app.memory(self.person)["items"]
        url = f"/api/characters/{self.person['id']}/memories/{item['id']}"
        self.assertEqual(self.app.client.delete(url).status_code, 200)
        history = self.ask(self.original)
        self.assertEqual(self.facts(history), [])
        self.assertIn({"role": "user", "content": source}, history[1:-1])
        fresh = self.ask(self.app.conversation(self.person), mode="realtime")
        self.assertNotIn(candidate["content"], json.dumps(fresh, ensure_ascii=False))

    def test_correction_reaches_open_and_future_sessions_after_recent_window_rolls(self):
        old, new = "饮料选桂花茶", "饮料选乌龙茶"
        item, = self.app.manual(self.person, "饮料", old).json()["items"]
        self.assertEqual(self.facts(self.ask(self.original, "饮料选什么？"))[0]["content"], old)
        correction = "改一下，现在饮料选乌龙茶。"
        history = self.ask(self.original, correction)
        # Chat alone has not approved a replacement.
        self.assertEqual(self.facts(history)[0]["content"], old)
        url = f"/api/characters/{self.person['id']}/memories/{item['id']}"
        edit = self.app.client.put(url, json={"key": "饮料", "content": new})
        self.assertEqual(edit.status_code, 200, edit.text)
        for turn in range(10):
            self.ask(self.original, f"接着聊第{turn + 1}页。")
        for chat in (self.original, self.app.conversation(self.person)):
            history = self.ask(chat, "饮料选什么？", mode="realtime")
            self.assertNotIn(correction, [entry["content"] for entry in history])
            self.assertEqual(self.facts(history), [{"key": "饮料", "content": new}])

    def test_same_voice_and_same_key_do_not_mix_conflicting_values(self):
        other = self.app.character("小陈")
        first, second = "早餐喜欢豆浆", "早餐喜欢牛奶"
        self.assertEqual(self.app.manual(self.person, "早餐", first).status_code, 201)
        self.assertEqual(self.app.manual(other, "早餐", second).status_code, 201)
        alternate = self.app.conversation(other)
        for chat, expected, forbidden, mode in (
            (self.original, first, second, "standard"),
            (alternate, second, first, "realtime"),
            (self.original, first, second, "realtime"),
        ):
            history = self.ask(chat, "早餐吃什么？", mode)
            self.assertEqual(self.facts(history), [{"key": "早餐", "content": expected}])
            self.assertNotIn(forbidden, json.dumps(history, ensure_ascii=False))
        voice = self.app.client.post("/api/conversations", json={"voice_id": self.app.voice["id"]})
        self.assertEqual(voice.status_code, 201)
        plain = json.dumps(self.ask(voice.json()), ensure_ascii=False)
        for value in (first, second, "<character_data>"):
            self.assertNotIn(value, plain)

    def test_rejected_update_does_not_leak_into_later_chat_or_replace_confirmed_fact(self):
        old = "周末喜欢吃火锅"
        self.assertEqual(self.app.manual(self.person, "饮食偏好", old).status_code, 201)
        self.ask(self.original, "我喜欢清淡的食物。")
        self.app.response = None
        self.app.refresh(self.person)
        candidate, = self.app.candidates(self.person)
        self.assertEqual(candidate["old_content"], old)
        self.assertEqual(self.app.review(self.person, candidate, action="reject").status_code, 200)
        self.app.response = '{"items":[]}'
        self.app.refresh(self.person)
        self.assertEqual(self.app.candidates(self.person), [])
        history = self.ask(self.app.conversation(self.person))
        self.assertEqual(self.facts(history), [{"key": "饮食偏好", "content": old}])
        self.assertNotIn(candidate["content"], json.dumps(history, ensure_ascii=False))
