# README_MAC_SETUP

## Goal

Build and run the experimental macOS Nintendo Switch controller emulator directly from Xcode, using only the Mac's built-in Bluetooth.

## Current Status

- `xcodebuild` succeeds on this workspace.
- The app now starts passive pairing automatically when `Allow Pairing` is turned on.
- Manual candidate selection is now allowed even when the discovered name/class does not look like a Switch.
- JSON macro loading works from the workspace `samples/` directory when launched from Xcode.
- The macOS app now includes a `Pi Bridge` panel for `Mac -> Raspberry Pi 4 -> Switch` macro execution.
- The macOS app now also includes `Pi Remote`, so Raspberry Pi startup and log retrieval can be done from the app without opening Terminal.

## Xcode Run Steps

1. Open `joycontrol-macos.xcodeproj`.
2. Select the `joycontrol-macos` scheme.
3. Press Run in Xcode.
4. In the app, turn `Allow Pairing` ON.
5. If the app still shows `検出不可`, press `Bluetooth 設定を開く` and enable Bluetooth discoverability manually.
6. On Nintendo Switch, open `Controllers` -> `Change Grip/Order`.
7. Wait for the Switch to find the Mac as `Pro Controller`.
8. If needed, use `Switch を検索` to inspect nearby devices and choose the scanned candidate manually.
9. When the app status changes to connected, use the on-screen controller or run a JSON macro.

## Important Pairing Notes

- For initial pairing, the app is now designed to start waiting as soon as `Allow Pairing` is turned on.
- The `接続` button is mainly a helper for known-address or retry flows.
- `L + R` is not required on a physical controller for this app. The important screen is `Change Grip/Order`.
- Keeping the Switch close to the Mac helps. Detached from dock is fine.

## If Switch Does Not Appear

1. Leave the Switch on `Change Grip/Order` for the whole scan window.
2. Keep `Allow Pairing` ON in the app.
3. Press `Switch を検索`.
4. If a suspicious device appears only during that scan, you can now select it manually even if it looks like a TV or unresolved device.
5. Open the diagnostics panel and copy or save the debug log.

## If Discoverability Does Not Turn On

macOS 15 can block programmatic discoverability changes even when low-level HCI calls return success. In that case:

1. Press `Bluetooth 設定を開く`.
2. Enable discoverability manually in System Settings.
3. Return to the app and wait for the discoverable badge to turn green.

## Diagnostics

- In-app:
  - `Diagnostics` -> `コピー`
  - `Diagnostics` -> `保存`
  - `Diagnostics` -> `クリア`
  - `Diagnostics` -> `Piコピー`
  - `Diagnostics` -> `Pi保存`
- Shell:
  - `./scripts/capture_pairing_logs.sh`
- Saved logs:
  - `logs/setup.log`
  - `logs/build.log`
  - `logs/run.log`
  - `logs/pi_remote_client.log`
  - `logs/pi_bridge_client.log`

## Macro Usage

1. Connect the Switch first.
2. Leave the default JSON path as-is or choose a file manually.
3. Use `FRLG読込` or `ロード`.
4. Use `Macで実行` for local Bluetooth execution or `ループ開始` for repeated local execution.

## Pi Bridge Usage

1. Launch the macOS app from Xcode.
2. In `Pi Remote`, enter:
   - `host`
   - `user`
   - `SSH / sudo パスワード`
   - `Switch BT Addr`
3. For first pairing, press `PiとSwitchを接続`.
4. For already-paired reconnection, press `既存ペアで接続`.
5. Press `状態確認`.
5. In `Pi Bridge`, use:
   - `疎通確認`
   - `FRLG開始`
   - `FRLGループ`
   - `Piで実行`
   - `Piループ開始`
6. Use `Pi停止` to stop the Raspberry Pi bridge stack.

## Detailed Program Run Steps

### 1. Switch side

1. Turn on the Switch.
2. Make sure the Switch is already paired to the Raspberry Pi controller stack.
3. Open the game and stand in the location where the macro should start.
4. Keep the game state fixed before starting a loop.

### 2. Xcode side

1. Open `joycontrol-macos.xcodeproj`.
2. Select the `joycontrol-macos` scheme.
3. Press `Run`.
4. Wait for the app window to appear.

### 3. App side: Pi Remote

1. In `Pi Remote`, enter:
   - `host`: usually `raspberrypi.local`
   - `user`: usually `pi`
   - `SSH / sudo パスワード`
   - `Switch BT Addr`: usually `EC:C4:0D:EF:B7:8C`
2. Initial pairing flow:
   - Press `PiとSwitchを接続`
   - On Switch, open `Controllers -> Change Grip/Order`
   - Wait until pairing completes
3. Reconnect flow after the first successful pairing:
   - Press `既存ペアで接続`
4. Wait until the status changes to `Pi bridge 稼働中` or `Pi ペアリング待機中`.
5. Press `状態確認` if you want to re-check the service.
6. Press `Piログ取得` if you want to fetch recent Raspberry Pi logs into the app.

### 4. App side: Pi Bridge one-shot

1. In `Pi Bridge`, confirm:
   - `host`: usually auto-filled from `Pi Remote`
   - `port`: usually `18864`
2. Press `疎通確認`.
3. For FRLG one-shot, press `FRLG開始`.
4. This now does, automatically:
   - `frlg02_startup_sync.json`
   - then `frlg02_sweet_scent_shinyhunt.json`

### 5. App side: Pi Bridge loop

1. In `Pi Bridge`, set:
   - `周回数 (0=無制限)`
   - `分 (0=無効)`
2. Press `FRLGループ`.
3. This now does:
   - startup sync once
   - then the main FRLG macro in a loop
4. The loop stops when:
   - the target loop count is reached, or
   - the time limit is reached, or
   - you press `Pi停止`, or
   - the bridge returns an error

### 6. App side: arbitrary JSON macro on Pi

1. In `JSONマクロ`, choose any JSON file.
2. Press `ロード`.
3. Press `Piで実行` for one-shot.
4. Press `Piループ開始` for repeated execution with the same loop limits.

### 7. Logs and history

1. Live append log:
   - `logs/pi_remote_client.log`
2. Live append log:
   - `logs/pi_bridge_client.log`
3. Timestamped history files:
   - `logs/pi_bridge_history/`
4. The app also shows the latest history filename in the `Pi Bridge` section.
5. Diagnostics panel buttons:
   - `PiRemoteコピー`
   - `PiRemote保存`
   - `Piコピー`
   - `Pi保存`

See `../../README_MACRO.md` for the FRLG sample macros.
