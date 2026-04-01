#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/../../.." && pwd)"
LOG_DIR="$ROOT_DIR/logs"
mkdir -p "$LOG_DIR"

OUT_FILE="$LOG_DIR/pairing_$(date +%Y%m%d_%H%M%S).log"

{
  echo "=== pairing diagnostics start $(date) ==="
  echo "repo_root: $ROOT_DIR"
  echo
  echo "[sw_vers]"
  sw_vers || true
  echo
  echo "[Bluetooth controller power state]"
  defaults read /Library/Preferences/com.apple.Bluetooth ControllerPowerState 2>/dev/null || true
  echo
  echo "[system_profiler SPBluetoothDataType (first 120 lines)]"
  /usr/sbin/system_profiler SPBluetoothDataType 2>/dev/null | sed -n '1,120p' || true
  echo
  echo "[recent bluetooth logs (last 10m, tail 400)]"
  /usr/bin/log show \
    --last 10m \
    --style compact \
    --predicate '(process == "bluetoothd") OR (process == "joycontrol-macos") OR (subsystem CONTAINS[c] "bluetooth")' \
    2>/dev/null | tail -n 400 || true
  echo
  echo "=== pairing diagnostics end $(date) ==="
} > "$OUT_FILE"

echo "Saved diagnostics: $OUT_FILE"
