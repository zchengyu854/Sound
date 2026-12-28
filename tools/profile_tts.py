#!/usr/bin/env python3
"""tools/profile_tts.py -- one-shot per-stage profile of Breeze synthesis.

Loads the app engine exactly like benchmark_voice.py, wraps StageProfiler
around one warm short-text generation, and prints seconds/calls per stage:
prompt, backbone_prefill, backbone_decode, depth, codec.

run:
  HF_HUB_OFFLINE=1 .venv/bin/python tools/profile_tts.py
  HF_HUB_OFFLINE=1 .venv/bin/python tools/profile_tts.py --text <s> --runs 2
"""
import argparse
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))


def main():
    parser = argparse.ArgumentParser(description="Breeze 阶段剖面")
    parser.add_argument("--text", default="你好，好久不见。", help="合成文本")
    parser.add_argument("--runs", type=int, default=2, help="计时轮次（首轮预热不计）")
    args = parser.parse_args()

    from breezetts2_mac_fast import StageProfiler, pcm_chunks, synthesis_args
    from voice_app import Breeze

    engine = Breeze()
    engine.load()
    try:
        import mlx.core as mx

        sample_rate = engine.sample_rate
        prof = StageProfiler(engine.model, True)
        rows = []
        for i in range(args.runs + 1):
            sargs = synthesis_args(text=args.text, model=engine.model)
            warm = i > 0
            if warm:
                prof.install()
            mx.synchronize()
            t0 = time.perf_counter()
            first_ms = None
            audio_s = 0.0
            n_chunks = 0
            for pcm, tokens, final in pcm_chunks(engine.model, sargs):
                if first_ms is None:
                    first_ms = (time.perf_counter() - t0) * 1000
                audio_s += len(pcm) / sample_rate
                n_chunks += 1
            mx.synchronize()
            wall = (time.perf_counter() - t0)
            if warm:
                prof.close()
                rows.append((wall, first_ms, audio_s, n_chunks,
                             {k: dict(v) for k, v in prof.stats.items()}))
            print(f"run{i}{'(warm)' if warm else '(warmup)'}: wall={wall*1000:.0f}ms "
                  f"first={first_ms and f'{first_ms:.0f}ms'} audio={audio_s:.2f}s "
                  f"chunks={n_chunks} rtf={wall/max(audio_s,1e-9):.3f}", flush=True)
        print()
        wall, first_ms, audio_s, n_chunks, stats = rows[-1]
        total_stage = sum(v["seconds"] for v in stats.values())
        wall_stage = max(total_stage, 1e-9)
        print(f"last warm run stages (profiled {total_stage:.3f}s of {wall:.3f}s wall):")
        print(f"{'stage':20s} {'calls':>7s} {'seconds':>8s} {'ms/call':>9s} {'%stage':>7s}")
        for k, v in sorted(stats.items(), key=lambda kv: -kv[1]["seconds"]):
            print(f"{k:20s} {v['calls']:>7d} {v['seconds']:>8.3f} "
                  f"{v['seconds']/v['calls']*1000:>9.1f} {v['seconds']/wall_stage*100:>6.1f}%")
        gap = wall - total_stage
        print(f"{'(unprofiled host)':20s} {'':>7s} {gap:>8.3f} {'':>9s} "
              f"{gap/wall*100:>6.1f}%  <- sampling loops, python glue, np copies")
    finally:
        engine.close()


if __name__ == "__main__":
    main()
