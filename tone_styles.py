"""Breeze tone labels and the matching training and inference prompts."""

TONES = {
    "neutral": ("默认", None),
    "question": ("提问", "像日常聊天中的自然提问，句尾轻微上扬。"),
    "comfort": ("安慰", "用温和、安慰的语气说，语速稍慢，句尾轻收。"),
    "bright": ("轻快", "用轻快、真诚的语气说，重读重点，保持日常聊天的节奏。"),
    "serious": ("认真", "用认真、平稳的语气说，清楚地强调重点。"),
    "emphasis": ("强调", "用有力度的语气说，重读重点，保持自然语速。"),
    "gentle": ("温柔", "像在和熟悉的人轻声说话，温柔克制，语速略慢但不拖字，按意思自然停顿，重音轻一点，句尾轻轻收住。"),
    "playful": ("调侃", "带着俏皮调侃和笑意说话，语调灵动有起伏，像熟人互相打趣一样自然活泼。"),
    "surprised": ("惊讶", "带着惊讶和好奇的语气说话，语调明显上扬，前半句稍快，重点词加重。"),
    "aggrieved": ("委屈", "带着一点撒娇和委屈的语气说话，声音偏软，语速略慢，句尾轻轻拉软。"),
    "whisper": ("低声", "像在耳边悄悄说话一样亲近温柔，气息轻柔细腻，语速放慢，咬字轻缓清晰。"),
    "angry": ("生气", "带着明显不满和质问的语气说话，语速偏快、吐字干脆、重音有力。"),
}

VOICE_TONE_INSTRUCTIONS = {
    "gentle": TONES["gentle"][1],
    "bright": "非常开心明快地说话，语调轻盈上扬，带着笑意和活力，节奏轻松自然。",
    "playful": TONES["playful"][1],
    "comfort": "用温暖贴心、安抚的语气说话，声音柔和舒缓，语速稍慢，句尾轻轻收住。",
    "serious": "用认真沉稳、有分量的语气说话，吐字清晰，语调平稳偏低，重点字稍作强调。",
    "whisper": TONES["whisper"][1],
}

TAG_TO_INSTRUCTION = {
    "平静": None,
    "正常": None,
    "默认": None,
    "开心": VOICE_TONE_INSTRUCTIONS["bright"],
    "高兴": VOICE_TONE_INSTRUCTIONS["bright"],
    "兴奋": "非常开心兴奋地说话，语调明快上扬，充满笑意和活力，语速稍快。",
    "轻快": TONES["bright"][1],
    "温柔": TONES["gentle"][1],
    "轻柔": TONES["gentle"][1],
    "调侃": TONES["playful"][1],
    "俏皮": TONES["playful"][1],
    "打趣": TONES["playful"][1],
    "撒娇": TONES["aggrieved"][1],
    "委屈": TONES["aggrieved"][1],
    "无奈": "带着一点无奈又好笑的语气说话，先轻叹一口气般放松，语调平稳微降。",
    "安慰": VOICE_TONE_INSTRUCTIONS["comfort"],
    "暖心": VOICE_TONE_INSTRUCTIONS["comfort"],
    "认真": VOICE_TONE_INSTRUCTIONS["serious"],
    "严肃": VOICE_TONE_INSTRUCTIONS["serious"],
    "惊讶": TONES["surprised"][1],
    "惊喜": TONES["surprised"][1],
    "低声": TONES["whisper"][1],
    "轻声": TONES["whisper"][1],
    "悄悄": TONES["whisper"][1],
    "生气": TONES["angry"][1],
    "疑问": TONES["question"][1],
}
