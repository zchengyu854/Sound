#!/usr/bin/env python3
"""tools/dequant_ab.py -- 4bit depth decoder vs lossless bf16 dequant.

4-bit values are exactly representable in bf16, so dequantizing the depth
decoder's quantized layers is numerically lossless; only the runtime path
changes (one big bf16 GEMV vs a dequant kernel + tiny matmul per step).

Measures install-frame time in both layouts and compares the tokens produced
for the same input.

run: HF_HUB_OFFLINE=1 .venv/bin/python tools/dequant_ab.py
"""
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))


def dequantize_module(m):
    import mlx.core as mx
    import mlx.nn as nn
    if not isinstance(m, nn.QuantizedLinear):
        return m
    w = mx.dequantize(m.weight, m.scales, m.get("biases"),
                      group_size=m.group_size, bits=m.bits, mode=m.mode)
    out = nn.Linear(w.shape[1], w.shape[0], bias="bias" in m)
    out.weight = w
    if "bias" in m:
        out.bias = m.bias
    return out


def walk_replace(mod):
    """Depth-first replacement of QuantizedLinear children, handling lists/dicts."""
    import mlx.core as mx
    import mlx.nn as nn
    n = 0
    for name, child in list(mod.children().items()):
        if isinstance(child, nn.QuantizedLinear):
            setattr(mod, name, dequantize_module(child))
            n += 1
        elif isinstance(child, (list, tuple)):
            for i, c in enumerate(child):
                if isinstance(c, nn.QuantizedLinear):
                    child[i] = dequantize_module(c)
                    n += 1
                elif isinstance(c, nn.Module):
                    n += walk_replace(c)
        elif isinstance(child, dict):
            for k, c in list(child.items()):
                if isinstance(c, nn.QuantizedLinear):
                    child[k] = dequantize_module(c)
                    n += 1
                elif isinstance(c, nn.Module):
                    n += walk_replace(c)
        elif isinstance(child, nn.Module):
            n += walk_replace(child)
    return n


def count_q(mod):
    import mlx.nn as nn
    n = 0
    for _, m in mod.named_modules():
        if isinstance(m, nn.QuantizedLinear):
            n += 1
    return n


def timed(fn, n=15):
    fn()
    import mlx.core as mx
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
    return statistics.median(out)


def main():
    import mlx.core as mx
    from voice_app import Breeze

    engine = Breeze()
    engine.load()
    try:
        model = engine.model
        fd = engine.engine
        d = model.depth_decoder.model
        hidden = mx.zeros((1, d.backbone_hidden_size), dtype=mx.bfloat16)
        kwargs = dict(unconditional_hidden=None, cfg_scale=1.0,
                      temperature=0.9, top_p=1.0, top_k=50)

        base = timed(lambda: fd.generate_frame(5, hidden, **kwargs))
        n_q = count_q(d)
        modes = {}
        for _, mm in d.named_modules():
            if isinstance(mm, __import__("mlx.nn", fromlist=["x"]).QuantizedLinear):
                modes[mm.mode] = modes.get(mm.mode, 0) + 1
        print(f"quant modes in depth: {modes}", flush=True)
        print(f"cached 4bit      : {base:6.2f} ms/frame  (quantized linears in depth: {n_q})", flush=True)

        tokens_before = fd.generate_frame(5, hidden, **kwargs)

        replaced = walk_replace(d)
        print(f"replaced {replaced} quantized linears", flush=True)
        mx.eval(d.parameters())
        print(f"after dequant    : quantized linears now {count_q(d)}", flush=True)

        tok = timed(lambda: fd.generate_frame(5, hidden, **kwargs))
        tokens_after = fd.generate_frame(5, hidden, **kwargs)
        gain = (1 - tok / base) * 100
        print(f"bf16 dequantized : {tok:6.2f} ms/frame  ({gain:+.1f}% vs 4bit)", flush=True)
        print(f"tokens identical: {tokens_before == tokens_after}  "
              f"({tokens_before[:6]}... vs {tokens_after[:6]}...)", flush=True)

        frame_audio = 80.0
        print(f"\nper-frame audio budget {frame_audio:.0f} ms, depth RTF "
              f"{base/frame_audio:.2f} -> {tok/frame_audio:.2f}")
    finally:
        engine.close()


if __name__ == "__main__":
    main()