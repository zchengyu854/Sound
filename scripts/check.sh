#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

PYTHON_BIN="${PYTHON_BIN:-$REPO_ROOT/.venv/bin/python}"
if [[ ! -x "$PYTHON_BIN" ]]; then
  PYTHON_BIN="$(command -v python3)"
fi

SKIP_SWIFT=0
for arg in "$@"; do
  case "$arg" in
    --skip-swift) SKIP_SWIFT=1 ;;
    *)
      echo "Unknown option: $arg" >&2
      echo "Usage: $0 [--skip-swift]" >&2
      exit 2
      ;;
  esac
done

echo "==> 1/5 Python syntax check (py_compile)"
PY_FILES=()
while IFS= read -r f; do
  PY_FILES+=("$f")
done < <(find "$REPO_ROOT" -maxdepth 2 \
  \( -path "$REPO_ROOT/.venv" -o -path "$REPO_ROOT/.venv-separator" -o -path "$REPO_ROOT/data" -o -path "$REPO_ROOT/web-test-artifacts" -o -path "$REPO_ROOT/mac_app" \) -prune \
  -o -type f -name "*.py" -print | sort)
"$PYTHON_BIN" -m py_compile "${PY_FILES[@]}"

echo "==> 2/5 Python unit & invariant tests (unittest)"
"$PYTHON_BIN" -m unittest discover -s tests -v

echo "==> 3/5 Frontend JS syntax check (node --check)"
while IFS= read -r js; do
  node --check "$js"
done < <(find "$REPO_ROOT/web" "$REPO_ROOT/realtime_web" -type f -name "*.js" | sort)

echo "==> 4/5 Frontend Node UI tests (tests/*.cjs)"
for test_file in "$REPO_ROOT"/tests/*.cjs; do
  [[ -f "$test_file" ]] || continue
  echo "--- running $(basename "$test_file")"
  node "$test_file"
done

if [[ "$SKIP_SWIFT" -eq 0 && -f "$REPO_ROOT/mac_app/Package.swift" ]] && command -v swift >/dev/null 2>&1; then
  echo "==> 5/5 Native macOS Swift tests (swift test)"
  (cd "$REPO_ROOT/mac_app" && swift test)
else
  echo "==> 5/5 Skipping Swift tests"
fi

echo "All checks passed."
