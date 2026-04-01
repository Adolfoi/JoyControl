#!/usr/bin/env bash
set -euo pipefail

echo "Restarting bluetoothd..."
sudo launchctl stop com.apple.bluetoothd || true
sudo launchctl start com.apple.bluetoothd

echo "Done. On Nintendo Switch, put it to sleep and wake it, then reopen Controllers > Change Grip/Order."
