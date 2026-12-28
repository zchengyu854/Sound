import unittest
import test_voice_app as fixtures


class HistorySyncTests(unittest.TestCase):
    setUp = fixtures.VoiceAppTests.setUp
    tearDown = fixtures.VoiceAppTests.tearDown
    open_client = fixtures.VoiceAppTests.open_client
    reply = fixtures.VoiceAppTests.reply
    wait_for = fixtures.VoiceAppTests.wait_for
    voice = fixtures.VoiceAppTests.voice
    upload = fixtures.VoiceAppTests.upload
    conversation = fixtures.VoiceAppTests.conversation
    send = fixtures.VoiceAppTests.send
    finished = fixtures.VoiceAppTests.finished

    def test_history_suffix_and_conversation_scope(self):
        chat = self.conversation()
        other = self.conversation()
        path = f"/api/conversations/{chat['id']}/messages"
        cursor = self.finished(self.send(chat))["id"]
        self.assertEqual(self.client.get(path, params={"after": cursor}).json(), [])
        self.finished(self.send(other))
        self.finished(self.send(chat, "再见"))
        history = self.client.get(path).json()
        self.assertEqual(len(history), 4)
        self.assertEqual(self.client.get(path, params={"after": cursor}).json(), history[2:])
        self.assertEqual(self.client.get(path, params={"after": "bad"}).status_code, 422)
        foreign = f"/api/conversations/{other['id']}/messages"
        self.assertEqual(self.client.get(foreign, params={"after": cursor}).status_code, 409)
