"""Choose a Breeze delivery instruction from the text of a spoken sentence."""
from __future__ import annotations

import re

from realtime_runtime import SentenceSplitter
from tone_styles import TAG_TO_INSTRUCTION, TONES

_COMFORT = ("别担心", "别着急", "慢慢来", "没关系", "我理解", "辛苦了")
_POSITIVE = ("太好了", "恭喜", "真棒", "真不错")
_SERIOUS = ("请注意", "务必", "认真说", "重要的是")

_PLAYFUL_CUES = ("哈哈", "笑死", "逗你", "开玩笑", "嘴上哄", "贫嘴", "调皮", "嘻嘻", "嘿嘿", "行吧")
_HAPPY_CUES = ("太棒了", "好开心", "真开心", "太开心", "好耶", "厉害", "赞", "喜欢", "期待")
_COMFORT_CUES = ("抱抱", "别难过", "别怕", "没事的", "我在呢", "陪着你", "早点休息", "照顾好自己")
_WHISPER_CUES = ("悄悄", "偷偷", "小声", "晚安", "睡吧")
_SERIOUS_CUES = ("说真的", "老实说", "其实", "必须", "千万别", "冷静")
_SURPRISED_CUES = ("天哪", "真的假的", "不会吧", "居然", "竟然", "哇")

_OPEN_BRACKETS = ("[", "【")
_CLOSE_FOR = {"[": "]", "【": "】"}
_MAX_TAG_INNER = 6
_TAG_PATTERN = re.compile(
    r"[\[【](" + "|".join(re.escape(k) for k in sorted(TAG_TO_INSTRUCTION, key=len, reverse=True)) + r")[\]】]"
)


def tone_instruction(sentence):
    opening = sentence.lstrip(" “‘「『\"")
    ending = sentence.rstrip(" ”’」』）)】\"'")
    if opening.startswith(_COMFORT):
        return TONES["comfort"][1]
    if opening.startswith(_POSITIVE):
        return TONES["bright"][1]
    if opening.startswith(_SERIOUS):
        return TONES["serious"][1]
    if ending.endswith(("？", "?")):
        return TONES["question"][1]
    if ending.endswith(("！", "!")):
        return TONES["emphasis"][1]
    return None


def rich_tone_instruction(sentence):
    """Broader conversational tone matcher used as fallback in auto-emotion mode."""
    base = tone_instruction(sentence)
    if base is not None:
        return base
    text = sentence.strip()
    if any(cue in text for cue in _COMFORT_CUES):
        return TAG_TO_INSTRUCTION["安慰"]
    if any(cue in text for cue in _WHISPER_CUES):
        return TAG_TO_INSTRUCTION["低声"]
    if any(cue in text for cue in _PLAYFUL_CUES):
        return TAG_TO_INSTRUCTION["调侃"]
    if any(cue in text for cue in _HAPPY_CUES):
        return TAG_TO_INSTRUCTION["开心"]
    if any(cue in text for cue in _SURPRISED_CUES):
        return TAG_TO_INSTRUCTION["惊讶"]
    if any(cue in text for cue in _SERIOUS_CUES):
        return TAG_TO_INSTRUCTION["认真"]
    return None


def instruction_for_tag(tag, sentence):
    """Resolve an explicit tag (if any) or fall back to conversational cues."""
    if tag is not None and tag in TAG_TO_INSTRUCTION:
        return TAG_TO_INSTRUCTION[tag]
    return rich_tone_instruction(sentence)


def strip_tone_tags(text):
    """Remove recognized inline emotion tags from text for clean display/storage."""
    return _TAG_PATTERN.sub("", text)


def strip_and_parse_tone_segments(text):
    """Parse text with optional [语气] tags into (clean_text, [(sentence, instruction)])."""
    current_tag = None
    tagged_runs = []
    pos = 0
    for match in _TAG_PATTERN.finditer(text):
        before = text[pos:match.start()]
        if before:
            tagged_runs.append((before, current_tag))
        current_tag = match.group(1)
        pos = match.end()
    tail = text[pos:]
    if tail:
        tagged_runs.append((tail, current_tag))

    clean_text = "".join(chunk for chunk, _ in tagged_runs).strip()
    splitter = SentenceSplitter()
    segments = []
    for chunk, tag in tagged_runs:
        for line in chunk.splitlines():
            for sentence in splitter.feed(line.strip()):
                if any(char.isalnum() for char in sentence):
                    segments.append((sentence, instruction_for_tag(tag, sentence)))
            flushed = splitter.flush()
            if flushed and any(char.isalnum() for char in flushed):
                segments.append((flushed, instruction_for_tag(tag, flushed)))
    if not segments and clean_text:
        segments = [(clean_text, instruction_for_tag(current_tag, clean_text))]
    return clean_text, segments


class ToneTagStreamFilter:
    """Streaming filter that strips recognized [语气] tags before display or TTS."""

    def __init__(self):
        self._buf = ""
        self.current_tag = None

    def feed(self, delta):
        """Consume a delta and return list of (clean_text, active_tag) chunks."""
        if not delta:
            return []
        self._buf += delta
        out = []
        while self._buf:
            idx = -1
            for bracket in _OPEN_BRACKETS:
                found = self._buf.find(bracket)
                if found != -1 and (idx == -1 or found < idx):
                    idx = found
            if idx == -1:
                out.append((self._buf, self.current_tag))
                self._buf = ""
                break
            if idx > 0:
                out.append((self._buf[:idx], self.current_tag))
                self._buf = self._buf[idx:]
            opener = self._buf[0]
            closer = _CLOSE_FOR[opener]
            close_idx = self._buf.find(closer, 1)
            if close_idx != -1:
                inner = self._buf[1:close_idx]
                if inner in TAG_TO_INSTRUCTION:
                    self.current_tag = inner
                    self._buf = self._buf[close_idx + 1:]
                    continue
                # Not a recognized emotion tag: emit literally up through closer.
                out.append((self._buf[:close_idx + 1], self.current_tag))
                self._buf = self._buf[close_idx + 1:]
                continue
            # No closing bracket yet. Wait if it could still be a short tag.
            if len(self._buf) - 1 <= _MAX_TAG_INNER and "\n" not in self._buf:
                break
            # Too long to be a tone tag; emit the opening bracket and continue.
            out.append((self._buf[0], self.current_tag))
            self._buf = self._buf[1:]
        return out

    def flush(self):
        if not self._buf:
            return []
        leftover = self._buf
        self._buf = ""
        return [(leftover, self.current_tag)]


def spoken_segments(text):
    splitter = SentenceSplitter()
    sentences = []
    for line in text.splitlines():
        sentences.extend(splitter.feed(line.strip()))
        tail = splitter.flush()
        if tail:
            sentences.append(tail)
    spoken = [(sentence, tone_instruction(sentence)) for sentence in sentences
              if any(char.isalnum() for char in sentence)]
    # shortcut: explicit phrases and punctuation only, add a classifier when context is needed.
    return spoken or [(text, None)]
