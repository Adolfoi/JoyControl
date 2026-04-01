#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

sudo apt update
sudo apt install -y $(tr '\n' ' ' < apt-packages.txt)
python3 -m pip install --break-system-packages -r requirements.txt
python3 -m pip install --break-system-packages --no-deps -e .

echo "Pi bridge dependencies installed."
echo "Next: sudo MODE=pair ./run_macro_bridge_stack.sh <SWITCH_BT_ADDR>"
