#!/usr/bin/env python3
"""tools/voice_similarity.py -- quantify "训练后不像", and keep the A/B files.

For one published voice, synthesizes several sentences under three conditions
and scores each against the reference with the app's own metric
(speaker-cosine-v2, Qwen3-Voice-Embedding-14Hz):

  base        reference conditioning + base weights   (训练前起点)
  adapter     reference conditioning + LoRA adapter   (训练后实际听感)
  adapter-x   no reference, LoRA adapter only         (adapter 自身能带多少音色)

Read the per-sentence spread before the mean: a delta inside the spread is noise.

run:
  HF_HUB_OFFLINE=1 .venv/bin/python tools/voice_similarity.py --voice <UUID>
  HF_HUB_OFFLINE=1 .venv/bin/python tools/voice_similarity.py --voice <UUID> \
      --out web-test-artifacts/voice-sim --texts '短句一。' '短句二。'
"""
import argparse
import json
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

DEFAULT_TEXTS = [
    "你好，很高兴见到你。",
    "今天天气不错，我们出去走走吧。",
    "这个问题我需要再想一想。",
]


def main():
    parser = argparse.ArgumentParser(description="声音相似度诊断（含 A/B 音频）")
    parser.add_argument("--voice", required=True, help="声音 UUID")
    parser.add_argument("--texts", nargs="+", default=DEFAULT_TEXTS, help="合成文本，默认三句")
    parser.add_argument("--data-dir", default="data")
    parser.add_argument("--out", default=None,
                        help="A/B 音频目录，默认 web-test-artifacts/voice-sim-<时间>")
    args = parser.parse_args()

    from benchmark_voice import load_voice
    from voice_app import Breeze
    from voice_metrics import compute_speaker_similarity, SpeakerEmbeddingModel

    data_dir = Path(args.data_dir)
    reference, transcript, label, model_id = load_voice(data_dir, args.voice)
    out = Path(args.out or f"web-test-artifacts/voice-sim-{time.strftime('%Y%m%d-%H%M%S')}")
    out.mkdir(parents=True, exist_ok=True, mode=0o700)
    print(f"voice={args.voice} adapter={'yes' if model_id else 'no'} "
          f"reference={Path(reference).name} -> {out}", flush=True)

    files = {"base": [], "adapter": [], "adapter-x": []}
    engine = Breeze()
    engine.load()
    try:
        for i, text in enumerate(args.texts):
            target = out / f"{i:02d}-base.wav"
            engine.synthesize(text, reference, transcript, target)
            files["base"].append(str(target))
        if model_id:
            engine.select_adapter((data_dir / "voice_models" / model_id).resolve())
            for i, text in enumerate(args.texts):
                target = out / f"{i:02d}-adapter.wav"
                engine.synthesize(text, reference, transcript, target)
                files["adapter"].append(str(target))
                target = out / f"{i:02d}-adapter-noref.wav"
                engine.synthesize(text, None, None, target)
                files["adapter-x"].append(str(target))
        else:
            print("该声音未绑定训练 adapter，只测基座 + 参考。", flush=True)
    finally:
        engine.close()

    model = SpeakerEmbeddingModel()
    result = {}
    try:
        for name, paths in files.items():
            if not paths:
                continue
            report = compute_speaker_similarity([reference], paths, model=model)
            scores = [r["score"] for r in report["generated"] if r["status"] == "ok"]
            failures = [r for r in report["generated"] if r["status"] != "ok"]
            result[name] = {
                "per_sentence": [round(s, 2) for s in scores],
                "mean": None if not scores else round(statistics.mean(scores), 2),
                "min": None if not scores else round(min(scores), 2),
                "max": None if not scores else round(max(scores), 2),
                "failures": [r.get("reason") for r in failures],
            }
    finally:
        model.close()

    print()
    print(f"{'condition':12s} {'per-sentence':<28s} {'mean':>6s} {'spread':>7s}")
    for name, row in result.items():
        per = ", ".join(f"{s:.2f}" for s in row["per_sentence"])
        spread = "-" if row["mean"] is None else f"{row['max'] - row['min']:.2f}"
        mean = "  n/a" if row["mean"] is None else f"{row['mean']:6.2f}"
        print(f"{name:12s} {per:<28s} {mean} {spread:>7s}"
              + (f"  failures={row['failures']}" if row["failures"] else ""))

    if "base" in result and "adapter" in result:
        delta = result["adapter"]["mean"] - result["base"]["mean"]
        spread = max(result["base"]["max"] - result["base"]["min"],
                     result["adapter"]["max"] - result["adapter"]["min"])
        verdict = "噪声内" if abs(delta) < spread else "超出噪声"
        print(f"\ndelta adapter-base = {delta:+.2f}  (句间极差 {spread:.2f}) -> {verdict}")

    doc = {"voice": args.voice, "texts": args.texts, "conditions": result,
           "audio_dir": str(out.resolve())}
    (out / "similarity.json").write_text(json.dumps(doc, ensure_ascii=False, indent=2),
                                         encoding="utf-8")
    print(f"\nA/B 音频与 similarity.json: {out.resolve()}")
    print("listen order: 00-base → 00-adapter → 00-adapter-noref")


if __name__ == "__main__":
    main()