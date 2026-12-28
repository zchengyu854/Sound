#!/usr/bin/env python3
"""tools/ablate_depth.py -- where the 53 ms per-frame depth cost actually goes.

Splits one frame into: initial prefill, the N-1 advance steps, the logits matmul,
and the sampler. Synchronized timings, medians over frames.

run: HF_HUB_OFFLINE=1 .venv/bin/python tools/ablate_depth.py --frames 20
"""
import argparse
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--frames", type=int, default=20)
    args = parser.parse_args()

    import mlx.core as mx
    import mlx.nn as nn
    from mlx_audio.lm.sample_utils import make_sampler

    from voice_app import Breeze

    engine = Breeze()
    engine.load()
    try:
        model = engine.model
        fd = engine.engine
        d = model.depth_decoder
        m = d.model
        nbooks = int(model.num_codebooks)
        dbooks = int(m.num_codebooks)
        hidden_size = int(m.backbone_hidden_size)
        vocab = int(m.vocab_size)
        print(f"num_codebooks={nbooks} depth_codebooks={dbooks} hidden={hidden_size} "
              f"vocab={vocab} heads={d.codebooks_head.weight.shape[0]} "
              f"head_dtype={d.codebooks_head.weight.dtype} "
              f"head_bytes={d.codebooks_head.weight.nbytes/2**20:.1f} MiB "
              f"total_per_head={(d.codebooks_head.weight.nbytes/d.codebooks_head.weight.shape[0])/2**20:.1f} MiB", flush=True)

        hidden = mx.zeros((1, hidden_size), dtype=d.codebooks_head.weight.dtype)
        first = mx.array([5], dtype=mx.int32)

        def timed(fn, n):
            fn()  # warm
            mx.synchronize()
            out = []
            for _ in range(n):
                mx.synchronize()
                t = time.perf_counter()
                r = fn()
                if isinstance(r, mx.array):
                    mx.eval(r)
                mx.synchronize()
                out.append((time.perf_counter() - t) * 1000)
            return statistics.median(out), out

        t_initial, _ = timed(lambda: fd.initial(first, hidden), args.frames)
        print(f"initial (prefill 1 pos)        median {t_initial:7.2f} ms", flush=True)

        x, caches = fd.initial(first, hidden)
        tok = mx.array([7], dtype=mx.int32)
        steps = []
        for head in range(dbooks - 1):
            t, _ = timed(lambda h=head: fd.advance(tok, h + 1, caches, 1), 8)
            steps.append(t)
        print(f"advance x{dbooks-1:<3d} per-step     median {statistics.median(steps):7.2f} ms "
              f"total {sum(steps):7.2f} ms", flush=True)

        t_logits, _ = timed(lambda: fd.logits(x, 0), args.frames)
        print(f"logits (norm+head matmul)      median {t_logits:7.2f} ms", flush=True)

        sample = make_sampler(temp=0.9, top_p=1.0, top_k=50)

        def do_sample():
            scores = fd.logits(x, 0)
            scores = scores[..., :vocab]
            return sample(nn.log_softmax(scores, axis=-1))

        t_sample, _ = timed(do_sample, args.frames)
        print(f"logits+log_softmax+sample      median {t_sample:7.2f} ms", flush=True)

        # full frame through the installed (possibly compiled) path
        t_frame, _ = timed(lambda: fd.generate_frame(
            5, hidden, unconditional_hidden=None, cfg_scale=1.0,
            temperature=0.9, top_p=1.0, top_k=50), args.frames)
        print(f"generate_frame (mode={fd.mode:8s}) median {t_frame:7.2f} ms", flush=True)

        # codec on one frame's worth of codes
        codec = model.audio_tokenizer
        stride = getattr(codec, "decode_upsample_rate", None) or codec.decoder.decode_upsample_rate
        print(f"stride={stride} -> {stride/model.sample_rate*1000:.1f} ms audio/frame", flush=True)
        codes = mx.zeros((1, nbooks, 1), dtype=mx.int32)
        codec.decoder.reset_streaming_state()
        t_codec, tc = timed(lambda: codec.decoder.streaming_step(codes), args.frames)
        print(f"codec.streaming_step           median {t_codec:7.2f} ms "
              f"(samples={tc and codec.decoder.streaming_step(codes).shape[-1]})", flush=True)

        frame_audio_ms = stride / model.sample_rate * 1000
        print(f"\nper-frame budget: depth {t_frame:.1f} + codec {t_codec:.1f} ms "
              f"vs {frame_audio_ms:.1f} ms audio -> depth RTF {t_frame/frame_audio_ms:.2f} "
              f"codec RTF {t_codec/frame_audio_ms:.2f}")
    finally:
        engine.close()


if __name__ == "__main__":
    main()