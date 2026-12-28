# 离线声音稳定性检查

[固定文本](../benchmarks/voice_prompts.tsv)分短句、日常、疑问、安慰、开心、低声、数字、中英混合、多音字和长句，每类 10 条。对每个待测版本使用相同参考音频、推理配置和随机种子，逐条重置种子，在本地保留模型版本和参数记录。检查器仅读取已有文件，不生成音频、不联网。

将 24 kHz 无压缩 PCM WAV 放在各版本目录下，如 `candidate/42/short-01.wav` 和 `base/42/short-01.wav`。默认种子 42、17，每个版本共 200 个文件。可省略 `--baseline` 单独检查，或用 `--seeds 42 17 23` 指定至少两个不同种子。

```sh
mkdir -p web-test-artifacts/eval
.venv/bin/python evaluate_voice.py web-test-artifacts/eval/candidate \
  --baseline web-test-artifacts/eval/base > web-test-artifacts/eval/report.json
```

退出码 0 表示未触发下列提示，1 表示需复核，2 表示参数错误。报告含文本集 SHA-256、算法、阈值与逐条结果，不输出文件路径、原文或录音。只检查清单内文件，文件名与文本的对应关系由生成方保证。

- 缺失、无效、空文件、全静音均单列。时长统计含可解码的静音文件，排除缺失、损坏和空文件。
- 复用 [voice_metrics.py](../voice_metrics.py) 的 20 毫秒完整窗口。低于 −40 dBFS 的窗口占比 ≥95% 提示近静音，幅度 ≥0.999 的样本占比 ≥1% 提示削波。
- 时长低于 0.1 秒或达到 60 秒提示异常。相同文本全部种子可计时时，最长与最短之比 ≥2 提示 `seed_duration`，按文本计数。其余提示按文件计数。
- 同文本同种子与基座相比，时长达到两倍或缩至一半时提示 `baseline_duration`。基座单文件有异常则记录 `baseline_*` 并跳过该配对。

这些是初筛阈值。60 秒音频无法直接证明生成触顶。仍需核对推理日志并盲听音色、漏字、重复、停顿和情绪，尤其要复听所有预警样本。不要将单次通过作为发布依据。
