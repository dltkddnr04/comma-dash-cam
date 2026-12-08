#!/bin/sh
set -eu

WORKER_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
OUTPUT_DIR=${1:-"$WORKER_DIR/../../.build/rlog-worker"}
OUTPUT_DIR=$(mkdir -p "$OUTPUT_DIR" && CDPATH= cd -- "$OUTPUT_DIR" && pwd)
VENV_DIR="$OUTPUT_DIR/.venv"
PYINSTALLER_CONFIG_DIR="$OUTPUT_DIR/.pyinstaller-config"

PYTHON_BIN=${PYTHON_BIN:-python3.12}
if ! command -v "$PYTHON_BIN" >/dev/null 2>&1; then
  echo "Python 3.12 is required on the build machine. It is bundled into the output worker." >&2
  exit 1
fi

"$PYTHON_BIN" -m venv "$VENV_DIR"
"$VENV_DIR/bin/python" -m pip install --disable-pip-version-check -r "$WORKER_DIR/requirements-lock.txt"

PYINSTALLER_CONFIG_DIR="$PYINSTALLER_CONFIG_DIR" "$VENV_DIR/bin/python" -m PyInstaller \
  --clean \
  --noconfirm \
  --onefile \
  --name comma-rlog-worker \
  --target-architecture arm64 \
  --collect-all capnp \
  --collect-all zstandard \
  --add-data "$WORKER_DIR/resources/schema:resources/schema" \
  --add-data "$WORKER_DIR/resources/licenses:resources/licenses" \
  --distpath "$OUTPUT_DIR" \
  --workpath "$OUTPUT_DIR/.work" \
  --specpath "$OUTPUT_DIR/.spec" \
  "$WORKER_DIR/rlog_worker.py"

echo "$OUTPUT_DIR/comma-rlog-worker"
