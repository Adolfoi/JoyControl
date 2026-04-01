//
//  Common.swift
//  joycontrol-macos
//
//  Created by Joey Jacobs on 1/28/21.
//
import Bluetooth
import Foundation
import IOBluetooth
import os.log

typealias Byte = UInt8
typealias Bytes = [Byte]

enum Controller: Byte {
    case
        proController = 0x03
    var name: String {
        switch self {
        case .proController:
            return "Pro Controller"
        }
    }
}

enum ArgumentError: Error {
    case invalid(_ message: String)
}

enum ApplicationError: Error {
    case general(_ message: String)
}

enum SubCommand: Byte {
    case none = 0,
         requestDeviceInfo = 0x02,
         setInputReportMode = 0x03,
         triggerButtonsElapsedTime = 0x04,
         setHCIState = 0x06,
         setShipmentState = 0x08,
         spiFlashRead = 0x10,
         setNfcIrMcuConfig = 0x21,
         setNfcIrMcuState = 0x22,
         setPlayerLights = 0x30,
         enable6axisSensor = 0x40,
         enableVibration = 0x48
}

enum OutputReportID: Byte {
    case subCommand = 0x01,
         rumbleOnly = 0x10,
         requestIrNfcMcu = 0x11
}

enum InputReportId: Byte {
    case none = 0x00,
         standard = 0x21,
         imu = 0x30,
         setNfcData = 0x31
}

enum ControllerButton: String {
    // swiftlint:disable identifier_name
    case y,
         x,
         b,
         a,
         r,
         zr,
         minus,
         plus,
         rightStick,
         leftStick,
         home,
         capture,
         down,
         up,
         right,
         left,
         l,
         zl,
         sr,
         sl
    // swiftlint:enable identifier_name
}

/// Publishes a Bluetooth SDP service record from a plist file.
/// Returns nil (and logs) instead of crashing when the record cannot be published.
func addSdpRecordFromPlist(_ path: String) -> IOBluetoothSDPServiceRecord? {
    let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "joycontrol", category: "SDP")
    guard let serviceDictionary = NSMutableDictionary(contentsOfFile: path) else {
        log.error("SDP plist could not be read")
        return nil
    }
    guard let serviceRecord = IOBluetoothSDPServiceRecord.publishedServiceRecord(
        with: serviceDictionary as [NSObject: AnyObject]
    ) else {
        log.error("publishedServiceRecord returned nil – check entitlements / sandbox")
        return nil
    }
    return serviceRecord
}

@discardableResult
func registerL2CAPChannelOpenNotifications(
    psm: BluetoothL2CAPPSM,
    target: AnyObject,
    selector: Selector,
    direction: IOBluetoothUserNotificationChannelDirection = kIOBluetoothUserNotificationChannelDirectionIncoming
) -> IOBluetoothUserNotification? {
    // NOTE: The returned IOBluetoothUserNotification MUST be retained by the
    // caller. If it is released the registration is silently cancelled and
    // the selector will never fire.
    return IOBluetoothL2CAPChannel
        .register(
            forChannelOpenNotifications: target,
            selector: selector,
            withPSM: psm,
            direction: direction
        )
}

/// Registers for incoming HID Control (PSM 0x0011) and Interrupt (PSM 0x0013)
/// channel-open notifications. Returns both notification objects which the
/// caller MUST retain for as long as the registration should remain active.
func registerHIDChannelsOpen(
    target: AnyObject,
    selector: Selector
) -> (control: IOBluetoothUserNotification?, interrupt: IOBluetoothUserNotification?) {
    let control = registerL2CAPChannelOpenNotifications(
        psm: BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDControl),
        target: target,
        selector: selector
    )
    let interrupt = registerL2CAPChannelOpenNotifications(
        psm: BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDInterrupt),
        target: target,
        selector: selector
    )
    return (control, interrupt)
}

enum Utils {
    static func getBit(_ value: Byte, _ bit: Byte) -> Bool {
        (value >> bit & 1) != 0
    }

    static func flipBit(_ value: Byte, _ bit: Byte) -> Byte {
        value ^ (1 << bit)
    }
}

extension IOBluetoothDevice {
    func openL2CAPChannelSyncResult(_ psm: BluetoothL2CAPPSM, _ channel: AutoreleasingUnsafeMutablePointer<IOBluetoothL2CAPChannel?>!, delegate: AnyObject!) -> IOReturn {
        openL2CAPChannelSync(channel, withPSM: psm, delegate: delegate)
    }
}

extension IOBluetoothHostController {
    @discardableResult
    func setExtendedInquiryResponse(deviceName: String, modelId: String = "", fecRequired: Bool = false) -> IOReturn {
        let data = HCIWriteExtendedInquiryResponseData(deviceName: deviceName, modelId: modelId, fecRequired: fecRequired)!.getTuple()

        var response = BluetoothHCIExtendedInquiryResponse(data: data)
        return bluetoothHCIWriteExtendedInquiryResponse(Byte(kBluetoothHCIFECNotRequired.rawValue), in: &response)
    }

    func isScanEnable() -> Bool {
        var readScanEnable: Int8 = 0
        let result = bluetoothHCIReadScanEnable(&readScanEnable)
        guard result == kIOReturnSuccess else {
            return false
        }
        return readScanEnable > 0
    }

    func readScanEnableState() -> (result: IOReturn, value: Int8) {
        var readScanEnable: Int8 = 0
        let result = bluetoothHCIReadScanEnable(&readScanEnable)
        return (result: result, value: readScanEnable)
    }
}

extension UnsafeMutableRawPointer {
    func readAsArray<T>(_ dataLength: Int) -> [T] {
        let opaquePointer = OpaquePointer(self)
        let unsafePointer = UnsafeMutablePointer<T>(opaquePointer)
        return Array(UnsafeBufferPointer<T>(start: unsafePointer, count: dataLength))
    }
}
