#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
mkdir -p logs

MODE="${MODE:-reconnect}"
SWITCH_ADDR="${1:-EC:C4:0D:EF:B7:8C}"
BRIDGE_HOST="${BRIDGE_HOST:-0.0.0.0}"
BRIDGE_PORT="${BRIDGE_PORT:-18864}"
AGENT_CAPABILITY="DisplayYesNo"
IO_CAPABILITY="1"
AUTO_REGISTER_LR="0"
AUTO_RECONNECT_ON_DISCONNECT="0"

if [ "${EUID}" -ne 0 ]; then
  echo "Run this script with sudo."
  exit 1
fi

systemctl stop bluetooth || true
pkill -9 -x bluetoothd || true
pkill -9 -f agent_noinput.py || true
pkill -9 -f headless_macro_bridge.py || true
sleep 1

rfkill unblock bluetooth || true
nohup /usr/sbin/bluetoothd --compat --noplugin=input,hostname -n -d > logs/bluetoothd.log 2>&1 &
sleep 3

hciconfig hci0 up || true
hciconfig hci0 piscan || true
btmgmt --index 0 le off || true
btmgmt --index 0 sc off || true
btmgmt --index 0 ssp on || true
btmgmt --index 0 io-cap "$IO_CAPABILITY" || true
btmgmt --index 0 connectable on || true
btmgmt --index 0 bondable on || true
btmgmt --index 0 discov on || true
hciconfig hci0 name "Pro Controller" || true
hciconfig hci0 class 0x002508 || true

if [ "$MODE" = "reconnect" ]; then
  AGENT_CAPABILITY="NoInputNoOutput"
  IO_CAPABILITY="3"
  btmgmt --index 0 io-cap "$IO_CAPABILITY" || true
  # Check whether we have a stored Bluetooth link key for the Switch.
  # Without one (e.g. after an OS reinstall) the Switch will drop the
  # connection immediately.  Fall back to pairing mode automatically.
  LOCAL_MAC=$(hciconfig hci0 2>/dev/null | awk '/BD Address/{print $3}' | tr '[:lower:]' '[:upper:]' | head -1)
  LINK_KEY_INFO="/var/lib/bluetooth/${LOCAL_MAC}/${SWITCH_ADDR}/info"
  echo "Checking for link key: $LINK_KEY_INFO"
  if [ -n "$LOCAL_MAC" ] && [ -f "$LINK_KEY_INFO" ] && grep -q "^Key=" "$LINK_KEY_INFO" 2>/dev/null; then
    bluetoothctl trust "$SWITCH_ADDR" || true
    echo "Reconnect mode: stored link key found – connecting as controller."
  else
    echo "WARNING: No Bluetooth link key found for $SWITCH_ADDR"
    echo "Falling back to PAIRING mode – please open Change Grip/Order on Switch."
    MODE="pair"
    AUTO_REGISTER_LR="1"
    bluetoothctl remove "$SWITCH_ADDR" 2>/dev/null || true
  fi
else
  AGENT_CAPABILITY="DisplayYesNo"
  IO_CAPABILITY="1"
  btmgmt --index 0 io-cap "$IO_CAPABILITY" || true
  AUTO_REGISTER_LR="0"
  bluetoothctl remove "$SWITCH_ADDR" || true
  AUTO_RECONNECT_ON_DISCONNECT="1"
fi

nohup env AGENT_CAPABILITY="$AGENT_CAPABILITY" python3 agent_noinput.py > logs/agent.log 2>&1 &
sleep 1

BRIDGE_ARGS=(python3 scripts/headless_macro_bridge.py --bind-host "$BRIDGE_HOST" --port "$BRIDGE_PORT")
if [ "$MODE" = "reconnect" ]; then
  BRIDGE_ARGS+=(--reconnect-bt-addr "$SWITCH_ADDR")
fi

nohup env \
  PYTHONPATH="$PWD" \
  PATH="$PATH" \
  JOYCONTROL_AUTO_REGISTER_LR="$AUTO_REGISTER_LR" \
  AUTO_RECONNECT_ON_DISCONNECT="$AUTO_RECONNECT_ON_DISCONNECT" \
  PAIR_SWITCH_ADDR="$SWITCH_ADDR" \
  "${BRIDGE_ARGS[@]}" > logs/controller.log 2>&1 &
sleep 3

echo "=== macro bridge started ==="
echo "MODE=$MODE"
echo "SWITCH_ADDR=$SWITCH_ADDR"
echo "BRIDGE_HOST=$BRIDGE_HOST"
echo "BRIDGE_PORT=$BRIDGE_PORT"
ps -ef | grep -E "bluetoothd|agent_noinput.py|headless_macro_bridge.py" | grep -v grep || true
echo "=== controller.log ==="
tail -n 120 logs/controller.log || true
