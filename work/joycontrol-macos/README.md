# Experimental macOS Port of https://github.com/mart1nro/joycontrol

Adapting joycontrol's usage of bluez to macOS IOBluetooth with support from https://github.com/PureSwift/BluetoothDarwin for lower-level API access.

## Getting Started

1. Open `joycontrol-macos.xcodeproj` in Xcode and Run the `joycontrol-macos` target.
2. In the app, turn `Allow Pairing` ON.
3. If macOS does not become discoverable automatically, open Bluetooth settings from the app and enable discoverability manually.
4. On Switch, open `Controllers` -> `Change Grip/Order`.
5. Wait for the Switch to discover the Mac as `Pro Controller`.
6. If you need to inspect nearby Bluetooth devices, use `Switch を検索`, then select a candidate. Manual selection is allowed even if the name looks suspicious.
7. Once the top status changes to connected, use the controller UI or JSON macro runner.

For the full Xcode-oriented setup and troubleshooting flow, see `README_MAC_SETUP.md`.

## Build Note (Xcode 26 / Swift 6)

This workspace is pinned to local package copies under `vendor/` so Xcode GUI uses the same patched dependency sources:

- `vendor/Bluetooth`
- `vendor/BluetoothDarwin`

## Troubleshooting

If the Switch stops attempting to connect in the ```Change Grip/Order``` screen, try:
* Resetting the bluetooth service in macOS:
```
sudo launchctl stop com.apple.bluetoothd && launchctl start com.apple.bluetoothd
```
* OR: Putting the Switch to sleep and waking it up again
* If `Allow Pairing` fails, run:
```
./scripts/capture_pairing_logs.sh
```
  The diagnostics file is saved to `../../logs/pairing_*.log`.
* In-app, use `Diagnostics -> Save File` to save detailed app logs under `logs/debuglog_*.log`.

## Macro (FRLG02)

FRLG02向けJSONマクロの使い方は`README_MACRO.md`を参照してください。

## TODO/Known Issues

- [x] __UPDATE:__ This appears to only happen on the Change Grip/Order screen. Once the initial connection is made there, exit the menu and then click ```Connect``` in the UI. ~~Bluetooth controller appears to initiate a disconnect after everything is running smoothly. It's still unclear why the following happens (log captured with Packet Logger from Xcode Tools):~~

```
Feb 09 15:30:38.153
Note
0x0000
Attempt to close L2CAP Channel 0x0042 for connection handle 0x0020 from process "Unknown (0) (IOBluetoothDeviceUserClient::closeConnectionWL())"
```

- [ ] Extract joycontrol-specific logic into a Swift package
- [X] __UPDATE:__ Made this permanent. Won't be supporting L & R JoyCons ~~Only Pro Controller is emulated at the moment~~
- [X] __UPDATE:__ This doesn't appear to cause any significant issues at present. ~~Input Report frequency is limited at the moment~~
- [X] Add control stick support to UI
