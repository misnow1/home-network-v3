#!/usr/bin/env bash
python3 - "$1" \
  "$2" <<'PY'
print("hello")
PY
