#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLONED_SOURCE_DIR="${1:-$ROOT_DIR/.spm}"
TARGET_FILE="$CLONED_SOURCE_DIR/checkouts/Bluetooth/Sources/Bluetooth/Extensions/DataConvertible.swift"
DARWIN_PACKAGE_SWIFT="$CLONED_SOURCE_DIR/checkouts/BluetoothDarwin/Package.swift"
DARWIN_PACKAGE_SWIFT_53="$CLONED_SOURCE_DIR/checkouts/BluetoothDarwin/Package@swift-5.3.swift"
PATTERN='subscript(range: Range<Int>) -> Slice<Self> { get }'
REPLACEMENT='subscript(range: Range<Int>) -> SubSequence { get }'

if [[ -f "$TARGET_FILE" ]] && grep -Fq "$PATTERN" "$TARGET_FILE"; then
  perl -0pi -e 's/subscript\(range: Range<Int>\) -> Slice<Self> \{ get \}/subscript(range: Range<Int>) -> SubSequence { get }/g' "$TARGET_FILE"
  echo "Patched Swift 6 compatibility in: $TARGET_FILE"
elif [[ -f "$TARGET_FILE" ]]; then
  echo "No DataConvertible patch needed: $TARGET_FILE"
else
  echo "DataConvertible patch target not present (newer Bluetooth layout): $TARGET_FILE"
fi

if [[ -f "$DARWIN_PACKAGE_SWIFT" ]] && ! grep -Fq "platforms: [.macOS(.v10_15)]," "$DARWIN_PACKAGE_SWIFT"; then
  perl -0pi -e 's/let package = Package\(\n    name: "BluetoothDarwin",/let package = Package(\n    name: "BluetoothDarwin",\n    platforms: [.macOS(.v10_15)],/g' "$DARWIN_PACKAGE_SWIFT"
  echo "Patched BluetoothDarwin platform requirement to macOS 10.15: $DARWIN_PACKAGE_SWIFT"
else
  echo "No platform patch needed: $DARWIN_PACKAGE_SWIFT"
fi

if [[ -f "$DARWIN_PACKAGE_SWIFT_53" ]] && ! grep -Fq "platforms: [.macOS(.v10_15)]," "$DARWIN_PACKAGE_SWIFT_53"; then
  chmod u+w "$DARWIN_PACKAGE_SWIFT_53"
  perl -0pi -e 's/let package = Package\(\n    name: "BluetoothDarwin",/let package = Package(\n    name: "BluetoothDarwin",\n    platforms: [.macOS(.v10_15)],/g' "$DARWIN_PACKAGE_SWIFT_53"
  echo "Patched BluetoothDarwin swift-5.3 manifest platform to macOS 10.15: $DARWIN_PACKAGE_SWIFT_53"
else
  echo "No platform patch needed: $DARWIN_PACKAGE_SWIFT_53"
fi
