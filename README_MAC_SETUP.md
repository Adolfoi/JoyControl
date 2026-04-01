# README_MAC_SETUP

## 1. 実行環境確認

```bash
sw_vers
uname -m
xcodebuild -version
xcode-select -p
python3 --version
swift --version
git --version
```

本検証ログ: `logs/setup.log`

- macOS 15.7.4
- Apple Silicon (`arm64`)
- Xcode 26.3

## 2. リポジトリ

```bash
mkdir -p work
cd work
git clone https://github.com/joeyj/joycontrol-macos.git
git clone https://github.com/mart1nro/joycontrol.git
```

## 3. Xcodeからそのまま使える構成

`work/joycontrol-macos` 側で、依存をローカル固定しています。

- `vendor/BluetoothDarwin`
- `vendor/Bluetooth`

`joycontrol-macos.xcodeproj` はこのローカルパッケージを参照するため、
Xcode GUIビルドでも Swift 6 互換パッチ済みの依存が使われます。

## 4. ビルド確認（CLI）

```bash
cd work/joycontrol-macos
xcodebuild \
  -project joycontrol-macos.xcodeproj \
  -scheme joycontrol-macos \
  -configuration Debug \
  -derivedDataPath .deriveddata_gui_like2 \
  -skipPackagePluginValidation \
  -skipMacroValidation \
  build
```

成功確認済み（`** BUILD SUCCEEDED **`）。
成果物例:

- `work/joycontrol-macos/.deriveddata_gui_like2/Build/Products/Debug/joycontrol-macos.app`

## 5. Xcode GUI実行手順

1. `work/joycontrol-macos/joycontrol-macos.xcodeproj` を開く
2. Scheme `joycontrol-macos` を選択
3. Destination を `My Mac` にする
4. `Run`（⌘R）

## 6. 初回ペアリング手順

1. Xcodeから `joycontrol-macos` を `Run`（⌘R）
2. MacのBluetoothをONにする（System Settings）
3. Switchで `Controllers -> Change Grip/Order` を開く
4. アプリの `Pairing Assistant` で `1) Allow Pairing` をON
5. `2) Switchを検索 (12秒)` を実行
6. `候補表示` はまず `Switch候補のみ` のまま使う
7. `推奨候補を選択` を押す（または候補を手動選択して `選択したデバイスを使う`）
8. `4) Connect to Switch` を押す
9. `Switch Connected` と `Ready for input` が表示されたら接続成功
10. 失敗時は `Diagnostics` の `Copy` か `Save File` でログ取得

補足:

- Switch画面の「L+Rを押す」表示はこのアプリでは必須ではありません。
- `Allow Pairing` で以前発生していた `assert(request != 0)` クラッシュは、現在はクラッシュせずエラーメッセージ表示に変更済みです。
- 失敗時はトグル状態が自動で実状態へ戻ります。
- 候補行には `scanned-now`, `vendor:*`, `class:*`, `likely-switch`, `name-unresolved` が表示されます。
- `name-unresolved` + `scanned-now` の候補は、Switchがアドレス表示のまま見つかるケースで有力です。
- 総当たり接続は実装していません。接続先は常にユーザーが選んだ1件だけです。
- `Connect` は既存接続がある場合に強制切断せず、L2CAPチャンネルをそのまま開く挙動にしています（クラッシュ回避）。
- `Connect` は内部で最大3回の自動リトライを行い、失敗理由を `Debug Log` に記録します。

## 6.1 接続成功の判定（確かめ方）

以下が揃えば、Switchとの接続が成立しています。

1. 画面上部の状態が `Switch Connected`
2. `lastConnectStage` が `Ready for input`
3. Diagnosticsに `Control PSM channel connected.`, `Interrupt PSM channel connected.`, `Controller is ready for input.` が出る

## 7. 接続失敗時

```bash
cd work/joycontrol-macos
./scripts/recover_bluetooth.sh
```

手動実行:

```bash
sudo launchctl stop com.apple.bluetoothd && sudo launchctl start com.apple.bluetoothd
```

Switchはスリープ→復帰して `Change Grip/Order` を開き直す。

`InvalidRequestHandle` が表示される場合:

1. 既存の `joycontrol-macos` プロセスをすべて終了（XcodeのStop含む）
2. `Change Grip/Order` を先に開いてから `Allow Pairing` をON
3. 改善しない場合は `./scripts/recover_bluetooth.sh` 実行
4. それでも失敗する場合は `./scripts/capture_pairing_logs.sh` 実行

追加診断ログ取得:

```bash
cd work/joycontrol-macos
./scripts/capture_pairing_logs.sh
```

出力先: `logs/pairing_YYYYMMDD_HHMMSS.log`

ライブラリ経路の再確認（2026-03-29）:

- `xcodebuild -list` / `xcodebuild build` の `Resolved source packages` が
  - `vendor/BluetoothDarwin @ local`
  - `vendor/Bluetooth @ local`
  になっていれば、ローカルパッチ済み依存が使われています。
- アプリ内 `Diagnostics` に以下が出ること:
  - `Host setup writeClass -> ...`
  - `Host setup writeAuthEnable -> ...`
  - `Host setup writeSimplePairingMode -> ...`
  - `Host setup writeSimplePairingDebugMode -> ...`
  - `Host setup writeExtendedInquiryResponse -> ...`
  - `Scan mode changed via ... readback=... value=...`

上記のどれかが `kIOReturnSuccess` 以外なら、依存リンク不整合ではなく、実行時のBluetooth設定処理失敗が主因です。

## 8. 失敗ポイントの切り分け

- `build failure`: `logs/build.log` を確認
- `app launch failure`: XcodeのRunログ + `logs/run.log`
- `pairing discovery failure`: `Allow Pairing` 直後にSwitch側で反応なし
- `initial connect failure`: `Change Grip/Order` では見えるが `Connect` で失敗
- `post-pair disconnect`: 接続直後に切断
- `input send failure`: 接続済みだがボタン入力が効かない

`Allow Pairing`で `readback ... value=0` が出る場合:

1. Allow PairingをOFF→ON
2. それでも `value=0` のままなら `./scripts/recover_bluetooth.sh`
3. 再起動後、Diagnosticsで `Scan mode direct/fallback write ... value=2 or 3` を確認
