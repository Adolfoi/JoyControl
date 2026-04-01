# Raspberry Pi Bridge

## English

This folder contains the Raspberry Pi side of **JoyControl**, prepared in a way that is easier to publish and reuse on GitHub.

It includes the bridge scripts, the `joycontrol` package used by this project, install helpers, and basic setup instructions.

### What This Folder Does

The Raspberry Pi acts as the Bluetooth bridge between the macOS app and the Nintendo Switch.

It is responsible for:

- starting the Bluetooth stack
- exposing itself as a Pro Controller
- accepting macro requests
- forwarding button and stick input to the Switch
- handling pair and reconnect flows

### Included Files

- `agent_noinput.py`
  - BlueZ agent used during pairing and reconnect flows
- `run_macro_bridge_stack.sh`
  - Main startup script for Bluetooth, the agent, and the macro bridge
- `scripts/headless_macro_bridge.py`
  - TCP bridge that runs joycontrol and receives macro requests
- `scripts/macro_bridge_client.py`
  - Small client for sending requests to the local bridge
- `joycontrol/`
  - The bundled Python package used by this project
- `setup.py`
  - Package install definition
- `requirements.txt`
  - Python packages installed with `pip`
- `apt-packages.txt`
  - System packages installed with `apt`
- `install.sh`
  - Convenience script for setting up the Pi environment
- `UPSTREAM_README.md`
  - Upstream joycontrol README kept for reference

### Prerequisites

- Raspberry Pi OS
- Python 3
- working Bluetooth adapter on `hci0`
- `sudo` access

### Installation

Copy this folder to the Raspberry Pi, then run:

```bash
cd ~/PokeMacro-Pi
./install.sh
```

If you prefer the manual steps:

```bash
sudo apt update
sudo apt install -y $(tr '\n' ' ' < apt-packages.txt)
python3 -m pip install --break-system-packages -r requirements.txt
python3 -m pip install --break-system-packages --no-deps -e .
```

### Startup

#### Pairing Mode

Use this when pairing with the Switch for the first time or after removing old controller data:

```bash
cd ~/PokeMacro-Pi
sudo MODE=pair ./run_macro_bridge_stack.sh <SWITCH_BT_ADDR>
```

Then open `Controllers` -> `Change Grip/Order` on the Switch.

#### Reconnect Mode

Use this after the Switch and Pi already trust each other:

```bash
cd ~/PokeMacro-Pi
sudo MODE=reconnect ./run_macro_bridge_stack.sh <SWITCH_BT_ADDR>
```

### Logs

Runtime logs are written to `logs/`:

- `logs/bluetoothd.log`
- `logs/agent.log`
- `logs/controller.log`
- `logs/reconnect_handoff.log`

### Notes

- `run_macro_bridge_stack.sh` restarts Bluetooth services on the Pi
- if reconnect mode does not find a valid link key, it automatically falls back to pairing mode
- the macOS app can manage these flows automatically, but the scripts here can also be run manually

### Publishing Notes

This folder is intended as a clean backup of the Pi-side runtime code used by this project. It is suitable for inclusion in a public GitHub repository.

### License

The bundled `joycontrol` code follows the upstream project license. See [`LICENSE`](./LICENSE).

---

## 日本語

このフォルダには、**JoyControl** の Raspberry Pi 側コードを、GitHub で公開しやすく再利用しやすい形でまとめています。

bridge スクリプト、`joycontrol` パッケージ本体、インストール補助ファイル、基本セットアップ手順が含まれています。

### このフォルダの役割

Raspberry Pi は、macOS アプリと Nintendo Switch の間に入る Bluetooth bridge として動作します。

主な役割:

- Bluetooth スタックを起動する
- Pro Controller として振る舞う
- マクロ要求を受け取る
- ボタンやスティック入力を Switch に転送する
- pair / reconnect フローを処理する

### 含まれているファイル

- `agent_noinput.py`
  - pair / reconnect 時に使う BlueZ agent
- `run_macro_bridge_stack.sh`
  - Bluetooth、agent、macro bridge をまとめて起動するメインスクリプト
- `scripts/headless_macro_bridge.py`
  - joycontrol を動かしながらマクロ要求を受け取る TCP bridge
- `scripts/macro_bridge_client.py`
  - ローカル bridge へ要求を送る小さなクライアント
- `joycontrol/`
  - このプロジェクトで使う Python パッケージ本体
- `setup.py`
  - パッケージのインストール定義
- `requirements.txt`
  - `pip` で入れる Python パッケージ
- `apt-packages.txt`
  - `apt` で入れる OS パッケージ
- `install.sh`
  - Pi セットアップをまとめた補助スクリプト
- `UPSTREAM_README.md`
  - upstream joycontrol の README

### 前提条件

- Raspberry Pi OS
- Python 3
- `hci0` として使える Bluetooth アダプタ
- `sudo` 権限

### インストール方法

このフォルダを Raspberry Pi にコピーして、次を実行します。

```bash
cd ~/PokeMacro-Pi
./install.sh
```

手動で入れる場合:

```bash
sudo apt update
sudo apt install -y $(tr '\n' ' ' < apt-packages.txt)
python3 -m pip install --break-system-packages -r requirements.txt
python3 -m pip install --break-system-packages --no-deps -e .
```

### 起動方法

#### Pairing Mode

初回ペアリング時や、古いコントローラー情報を消してやり直す場合に使います。

```bash
cd ~/PokeMacro-Pi
sudo MODE=pair ./run_macro_bridge_stack.sh <SWITCH_BT_ADDR>
```

その後、Switch 側で `Controllers` -> `Change Grip/Order` を開きます。

#### Reconnect Mode

Switch と Pi がすでに信頼関係を持っている場合に使います。

```bash
cd ~/PokeMacro-Pi
sudo MODE=reconnect ./run_macro_bridge_stack.sh <SWITCH_BT_ADDR>
```

### ログ

実行ログは `logs/` に出力されます。

- `logs/bluetoothd.log`
- `logs/agent.log`
- `logs/controller.log`
- `logs/reconnect_handoff.log`

### 補足

- `run_macro_bridge_stack.sh` は Pi の Bluetooth サービスを再起動します
- reconnect で有効な link key が見つからない場合は、自動で pairing mode にフォールバックします
- これらのフローは macOS アプリ側から自動実行もできますが、ここにあるスクリプト単体でも手動起動できます

### 公開向けメモ

このフォルダは、このプロジェクトで使っている Pi 側 runtime コードを、公開しやすい形でまとめたバックアップです。GitHub リポジトリへそのまま含める前提で使えます。

### ライセンス

同梱している `joycontrol` コードのライセンスは upstream に従います。詳細は [`LICENSE`](./LICENSE) を参照してください。
