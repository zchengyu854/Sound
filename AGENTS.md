# Repository Guidelines

## Verification

Run the unified check script before finishing changes (covers `py_compile`, all `unittest` suites + repo invariants, `node --check`, all `tests/*.cjs`, and `mac_app` `swift test`):

```sh
./scripts/check.sh
```

- Native Mac app bundle: `cd mac_app && ./build_app.sh` (builds `mac_app/dist/BreezeVoice.app`; copy to `/Applications/BreezeVoice.app` if installed there).
- Follow workspace TDD rules in `../AGENTS.md` (Red → Green → Refactor, extract pure UI logic for unit testing, and propagate TDD requirements to subagents and `/swarm` workers).

## External & Hardware Constraints

- **Single GPU process**: Stop any running app before running local inference/benchmark/profiler CLIs (`breezetts2_mac_fast.py`, `benchmark_voice.py`, `tools/*.py`) to avoid two competing MLX GPU processes.
- **Isolated Python environments**: Keep `.venv` (`mlx==0.32.2` / `mlx-audio==0.5.1`) untouched; optional vocal separation (`separate_vocals.py`) runs in `.venv-separator` with `requirements-separator.txt`.
- **Cross-branch compatibility**: `training_exchange.py` and `breeze_training.py` are shared with the `ubuntu` branch (which owns `training_web/` and CUDA training workers). Keep wire/package formats compatible.
- **Single inference thread**: Keep model execution on the single inference thread and release task ownership only after execution exits.
- **macOS audio & Bluetooth recovery**: Bluetooth call-mode format changes can stop `AVAudioEngine` immediately after startup. Keep recovery on the serial audio queue, check both call intent and engine state, cancel pending recovery on hang-up, keep `VADProcessor` adaptive checks ahead of Apple Speech/Whisper/barge-in, and replay only accepted onset frames. Automated tests simulate interruptions without opening the mic; verify real headset behavior separately (two equally loud speakers cannot be distinguished).
- **Secrets & local data**: `.env.example` is documentation only — export `LLM_BASE_URL`, `LLM_MODEL`, and `LLM_API_KEY` explicitly. Never commit credentials, private audio (`data/`), or chat history. Keep temporary verification outputs in ignored `web-test-artifacts/`. Preserve UUID/path validation, migration backups, and diagnostic redaction.

## Product Taste

- Preserve Chinese user-facing wording and actionable error messages.
- Reuse existing helpers; avoid new dependencies or abstractions for small changes.
- Automated tests do not establish voice timbre similarity; real listening checks still apply when evaluating audio quality.
