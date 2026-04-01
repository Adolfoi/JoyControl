// swift-tools-version:5.1
import PackageDescription

let package = Package(
    name: "BluetoothDarwin",
    platforms: [.macOS(.v10_15)],
    products: [
        .library(
            name: "BluetoothDarwin",
            targets: ["BluetoothDarwin"]
        )
    ],
    dependencies: [
        .package(path: "../Bluetooth")
    ],
    targets: [
        .target(
            name: "BluetoothDarwin",
            dependencies: [
                "Bluetooth",
                "CBluetoothDarwin"
            ]
        ),
        .target(
            name: "CBluetoothDarwin"
        ),
        .testTarget(
            name: "BluetoothDarwinTests",
            dependencies: [
                "BluetoothDarwin"
            ]
        )
    ]
)
