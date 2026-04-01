# Raspberry Pi Macro Bridge

## English

This document describes the Raspberry Pi bridge flow used by JoyControl.

The Raspberry Pi presents itself to the Nintendo Switch as a Pro Controller and receives JSON macro requests from the macOS side.

### Included Components

- `work/joycontrol/scripts/headless_macro_bridge.py`
  - persistent bridge that runs joycontrol and accepts macro requests
- `work/joycontrol/scripts/macro_bridge_client.py`
  - helper client that sends JSON payloads to the bridge
- `work/joycontrol/run_macro_bridge_stack.sh`
  - startup script for Bluetooth, the pairing agent, and the bridge
- `scripts/send_pi_macro.py`
  - helper tool for sending macros from the Mac to the Pi

### Default Port

- `18864/tcp`

### Usage

#### 1. Start the bridge on the Pi

Reconnect mode:

```bash
cd ~/joycontrol
sudo MODE=reconnect ./run_macro_bridge_stack.sh <SWITCH_BT_ADDR>
```

Pair mode:

```bash
cd ~/joycontrol
sudo MODE=pair ./run_macro_bridge_stack.sh <SWITCH_BT_ADDR>
```

#### 2. Test bridge reachability from the Mac

```bash
python3 scripts/send_pi_macro.py --ping
```

#### 3. Send a macro from the Mac

```bash
python3 scripts/send_pi_macro.py --file samples/mash_a.json
```

FRLG example:

```bash
python3 scripts/send_pi_macro.py --file samples/frlg02_sweet_scent_shinyhunt.json
```

### Macro Format

Existing JSON macros from the macOS side can be reused directly.

Supported fields include:

- `button`
- `buttons`
- `duration_ms`
- `wait_ms`
- `repeat`

Simple stick input is also supported:

```json
{ "stick": "LEFT", "direction": "UP", "duration_ms": 120, "wait_ms": 80 }
```

---

## 日本語

このドキュメントは、JoyControl で使っている Raspberry Pi bridge の流れを説明するものです。

Raspberry Pi は Nintendo Switch に対して Pro Controller として振る舞い、macOS 側から送られる JSON マクロ要求を受け取ります。

### 含まれているもの

- `work/joycontrol/scripts/headless_macro_bridge.py`
  - joycontrol を動かしながらマクロ要求を受ける常駐 bridge
- `work/joycontrol/scripts/macro_bridge_client.py`
  - bridge に JSON を送る補助クライアント
- `work/joycontrol/run_macro_bridge_stack.sh`
  - Bluetooth、pairing agent、bridge をまとめて起動するスクリプト
- `scripts/send_pi_macro.py`
  - Mac から Pi へマクロを送る補助ツール

### 既定ポート

- `18864/tcp`

### 使い方

#### 1. Pi 側で bridge を起動する

再接続:

```bash
cd ~/joycontrol
sudo MODE=reconnect ./run_macro_bridge_stack.sh <SWITCH_BT_ADDR>
```

ペアリング:

```bash
cd ~/joycontrol
sudo MODE=pair ./run_macro_bridge_stack.sh <SWITCH_BT_ADDR>
```

#### 2. Mac から到達確認する

```bash
python3 scripts/send_pi_macro.py --ping
```

#### 3. Mac からマクロを送る

```bash
python3 scripts/send_pi_macro.py --file samples/mash_a.json
```

FRLG 例:

```bash
python3 scripts/send_pi_macro.py --file samples/frlg02_sweet_scent_shinyhunt.json
```

### マクロ形式

macOS 側で使っている既存 JSON マクロをそのまま再利用できます。

主に使うフィールド:

- `button`
- `buttons`
- `duration_ms`
- `wait_ms`
- `repeat`

簡易スティック入力にも対応しています。

```json
{ "stick": "LEFT", "direction": "UP", "duration_ms": 120, "wait_ms": 80 }
```
