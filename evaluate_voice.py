"""Offline multi-seed checks for previously synthesized WAVs. Never loads a model."""

import argparse
from collections import Counter
import csv
import hashlib
import json
from pathlib import Path
import statistics

from voice_metrics import QUALITY_ALGORITHM, compute_audio_metrics


PROMPTS = Path(__file__).resolve().parent / "benchmarks" / "voice_prompts.tsv"
THRESHOLDS = {"low_energy_fraction": 0.95, "max_seconds": 60, "min_seconds": 0.1,
              "duration_ratio": 2.0, "clipping_fraction": 0.01}


def inspect_audio(path):
    if not path.is_file():
        return {"warnings": ["missing"]}
    metrics = compute_audio_metrics(path)
    warnings = []
    if metrics["reason"]:
        warnings.append(metrics["reason"])
    duration = metrics["duration_seconds"]
    if duration >= THRESHOLDS["max_seconds"]:
        warnings.append("long")
    if 0 < duration < THRESHOLDS["min_seconds"]:
        warnings.append("short")
    if (metrics["low_energy_fraction"] or 0) >= THRESHOLDS["low_energy_fraction"]:
        warnings.append("near_silent")
    if (metrics["clipping_fraction"] or 0) >= THRESHOLDS["clipping_fraction"]:
        warnings.append("clipped")
    return {"warnings": warnings, "seconds": duration,
            "low_energy_fraction": metrics["low_energy_fraction"],
            "clipping_fraction": metrics["clipping_fraction"]}


def evaluate(root, seeds, prompt_ids, baseline=None):
    rows, comparisons = [], []
    counts = Counter()
    for prompt_id in prompt_ids:
        durations = []
        for seed in seeds:
            relative = Path(str(seed)) / f"{prompt_id}.wav"
            row = {"id": prompt_id, "seed": seed, **inspect_audio(root / relative)}
            seconds = row.get("seconds", 0)
            if seconds:
                durations.append(seconds)
            if baseline is not None:
                ref = inspect_audio(baseline / relative)
                if ref["warnings"]:
                    row["warnings"].extend(f"baseline_{code}" for code in ref["warnings"])
                elif seconds:
                    ratio = seconds / ref["seconds"]
                    row["baseline_ratio"] = ratio
                    if max(ratio, 1 / ratio) >= THRESHOLDS["duration_ratio"]:
                        row["warnings"].append("baseline_duration")
            counts.update(row["warnings"])
            rows.append(row)
        if len(durations) == len(seeds):
            spread = max(durations) / min(durations)
            comparisons.append({"id": prompt_id, "max_min_ratio": spread})
            if spread >= THRESHOLDS["duration_ratio"]:
                counts["seed_duration"] += 1
    measured = [row["seconds"] for row in rows if row.get("seconds")]
    return {"review_required": bool(counts), "warnings": dict(counts),
            "expected": len(rows), "measured": len(measured),
            "median_seconds": statistics.median(measured) if measured else None,
            "max_seconds": max(measured, default=None),
            "seed_comparisons": comparisons, "samples": rows}


def main(argv=None):
    parser = argparse.ArgumentParser(description="检查本机已有的 24 kHz PCM WAV，向标准输出写 JSON。")
    parser.add_argument("root", type=Path, help="待测目录，内部按 种子/文本编号.wav 存放文件")
    parser.add_argument("--baseline", type=Path, help="配对比较的基座目录，结构同上")
    parser.add_argument("--seeds", nargs="+", type=int, default=[42, 17])
    args = parser.parse_args(argv)
    if len(set(args.seeds)) != len(args.seeds) or len(args.seeds) < 2:
        parser.error("请提供至少两个互不重复的随机种子。")
    raw = PROMPTS.read_bytes()
    prompts = csv.DictReader(raw.decode("utf-8").splitlines(), delimiter="\t")
    result = evaluate(args.root, args.seeds, [row["id"] for row in prompts], args.baseline)
    result.update(version=1, algorithm=QUALITY_ALGORITHM, thresholds=THRESHOLDS,
                  prompts_sha256=hashlib.sha256(raw).hexdigest(), seeds=args.seeds,
                  paired=args.baseline is not None)
    print(json.dumps(result, indent=2, allow_nan=False))
    return int(result["review_required"])


if __name__ == "__main__":
    raise SystemExit(main())
