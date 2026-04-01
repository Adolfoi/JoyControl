//
//  BluetoothManager.swift
//  joycontrol-macos
//
//  Created by Joey Jacobs on 2/15/21.
//
import BluetoothDarwin
import BluetoothHCI
import CBluetoothDarwin
import Foundation
import AppKit
import IOBluetooth
import os.log
import SwiftUI

struct SwitchAddressCandidate: Identifiable, Hashable {
    let address: String
    let displayName: String
    let vendorHint: String
    let classHint: String
    let likelySwitch: Bool
    let nameResolved: Bool
    let seenInCurrentScan: Bool
    let isPaired: Bool
    let isConnected: Bool
    let recentAccessDate: Date?
    let score: Int

    var id: String { address }

    var summary: String {
        var flags: [String] = []
        if seenInCurrentScan { flags.append("scanned-now") }
        flags.append(vendorHint)
        flags.append(classHint)
        if likelySwitch { flags.append("likely-switch") }
        if !nameResolved { flags.append("name-unresolved") }
        if isConnected { flags.append("connected") }
        if isPaired { flags.append("paired") }
        if flags.isEmpty { flags.append("known") }
        return "\(displayName) [\(address)] (\(flags.joined(separator: ", ")))"
    }
}

class NintendoSwitchBluetoothManager: NSObject, IOBluetoothL2CAPChannelDelegate, ObservableObject, IOBluetoothHostControllerDelegate, IOBluetoothDeviceInquiryDelegate, ControllerProtocolDelgate {
    private static let deviceName = Controller.proController.name
    private static let controlPsm = BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDControl)
    private static let interruptPsm = BluetoothL2CAPPSM(kBluetoothL2CAPPSMHIDInterrupt)
    static let shared = NintendoSwitchBluetoothManager()
    private static let hostController = IOBluetoothHostController()
    private static let hostControllerDefault = HostController.default!
    private var controlChannel: IOBluetoothL2CAPChannel?
    private var interruptChannel: IOBluetoothL2CAPChannel?
    private var controlChannelOutgoing: IOBluetoothL2CAPChannel?
    private var interruptChannelOutgoing: IOBluetoothL2CAPChannel?
    private var serviceRecord: IOBluetoothSDPServiceRecord?
    private var hostAddress: BluetoothAddress?
    private let logger = Logger()
    private var controllerProtocol: ControllerProtocol?
    private var nintendoSwitch: IOBluetoothDevice?
    private var deviceInquiry: IOBluetoothDeviceInquiry?
    private var discoveredDevicesByAddress: [String: IOBluetoothDevice] = [:]
    private var pendingNameRequests: Set<String> = []
    private var macroLoopWorkItem: DispatchWorkItem?
    @objc @Published var deviceAddress: String = ""
    private var connected: Bool = false
    @objc @Published var readyForInput: Bool = false
    @objc @Published var macroLoopRunning: Bool = false
    @objc @Published var pairingStatusMessage: String = "Pairing is off."
    @Published var addressCandidates: [SwitchAddressCandidate] = []
    @objc @Published var discoveryRunning: Bool = false
    @objc @Published var diagnosticsLogText: String = ""
    @objc @Published var lastConnectStage: String = "Not connected."
    /// True while pairing mode is active and the app is waiting for the Switch to connect.
    @objc @Published var waitingForIncomingConnection: Bool = false
    /// True when the Mac's Bluetooth is actually discoverable (both inquiry+page scan ON).
    @objc @Published var isDiscoverable: Bool = false
    /// True when the last WriteScanEnable / SetDiscoverable attempt succeeded.
    @objc @Published var scanEnableSucceeded: Bool = false
    private var diagnosticsLines: [String] = []
    private var hostControllerConfigured = false
    private var pairingRequestedEnabled = false
    /// Timer that polls the real discoverable state every 1.5 s while pairing mode is ON.
    private var discoverabilityPollTimer: Timer?
    /// Original computer name before we changed it to "Pro Controller".
    private var originalComputerName: String? = nil
    /// Retained IOBluetoothUserNotification for incoming HID Control channel opens (PSM 0x0011).
    /// MUST be kept alive or the registration is silently cancelled.
    private var hidControlNotification: IOBluetoothUserNotification?
    /// Retained IOBluetoothUserNotification for incoming HID Interrupt channel opens (PSM 0x0013).
    /// MUST be kept alive or the registration is silently cancelled.
    private var hidInterruptNotification: IOBluetoothUserNotification?
    /// Retained IOBluetoothUserNotification for Switch device ACL connection events.
    /// When the Switch's ACL link comes up (after pairing dialog) we immediately open
    /// outgoing L2CAP channels TO the Switch before macOS's HID driver can claim them.
    private var switchDeviceConnectNotification: IOBluetoothUserNotification?

    // ── Computer name helpers ──────────────────────────────────────────────────

    /// Return the current macOS computer name via scutil.
    private func currentComputerName() -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/scutil")
        task.arguments = ["--get", "ComputerName"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run(); task.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (out?.isEmpty == false) ? out : nil
        } catch { return nil }
    }

    /// Set the macOS computer name via scutil (no sudo required).
    /// The Bluetooth adapter reflects this name immediately.
    @discardableResult
    private func setComputerName(_ name: String) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/scutil")
        task.arguments = ["--set", "ComputerName", name]
        task.standardOutput = Pipe(); task.standardError = Pipe()
        do {
            try task.run(); task.waitUntilExit()
            return task.terminationStatus == 0
        } catch { return false }
    }

    /// Rename Mac to "Pro Controller" for pairing. Saves and restores original name.
    private func adoptProControllerName() {
        let current = currentComputerName()
        if current == Self.deviceName {
            appendDiagnostic("Computer name is already '\(Self.deviceName)'.")
            return
        }
        originalComputerName = current
        let ok = setComputerName(Self.deviceName)
        if ok {
            appendDiagnostic("✅ Computer name changed to '\(Self.deviceName)' (was '\(current ?? "unknown")') — Switch will see the correct name.")
        } else {
            appendDiagnostic("⚠️ Could not change computer name to '\(Self.deviceName)'. Switch may see a different name.")
        }
    }

    /// Restore the original computer name after pairing completes.
    private func restoreOriginalName() {
        guard let original = originalComputerName else { return }
        originalComputerName = nil
        let ok = setComputerName(original)
        appendDiagnostic(ok
            ? "✅ Computer name restored to '\(original)'."
            : "⚠️ Failed to restore computer name to '\(original)'. Restore manually in System Settings > General > About.")
    }

    // ── IOBluetooth Preference helpers (dlsym – public symbols) ─────────────

    /// IOBluetoothPreferenceGetDiscoverableState() → 0=off, 1=on
    /// NOTE: Returns nil (not 0) when the symbol is not found.
    private func prefGetDiscoverable() -> Int32? {
        guard let hdl = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth",
                               RTLD_NOW | RTLD_NOLOAD),
              let sym = dlsym(hdl, "IOBluetoothPreferenceGetDiscoverableState") else { return nil }
        defer { dlclose(hdl) }
        typealias F = @convention(c) () -> Int32
        return unsafeBitCast(sym, to: F.self)()
    }

    /// IOBluetoothPreferenceSetDiscoverableState(Int32)
    @discardableResult
    private func prefSetDiscoverable(_ value: Int32) -> Bool {
        guard let hdl = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth",
                               RTLD_NOW | RTLD_NOLOAD),
              let sym = dlsym(hdl, "IOBluetoothPreferenceSetDiscoverableState") else { return false }
        defer { dlclose(hdl) }
        typealias F = @convention(c) (Int32) -> Void
        unsafeBitCast(sym, to: F.self)(value)
        return true
    }

    /// Query discoverable state using ALL available methods.
    /// Returns true if ANY method reports discoverable=ON.
    /// Also logs which method produced which result.
    private func queryDiscoverableStateAllMethods(tag: String) -> Bool {
        var results: [String] = []

        // Method 1: IOBluetoothPreference API (dlsym)
        let pref = prefGetDiscoverable()
        results.append("pref=\(pref.map { String($0) } ?? "nil")")

        // Method 2: HCI ReadScanEnable
        let hci = Self.hostController.readScanEnableState()
        let hciVal = Int(hci.value) & 0xFF
        results.append("hci=\(hci.result == kIOReturnSuccess ? String(hciVal) : "err")")

        // Method 3: system_profiler SPBluetoothDataType (synchronous, ~1s)
        var spDiscoverable: Bool? = nil
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        task.arguments = ["SPBluetoothDataType"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            if output.contains("Discoverable: On") {
                spDiscoverable = true
            } else if output.contains("Discoverable: Off") {
                spDiscoverable = false
            }
        } catch {
            // system_profiler not available
        }
        results.append("sp=\(spDiscoverable.map { $0 ? "On" : "Off" } ?? "nil")")

        let nowDiscoverable = (pref ?? 0) != 0
            || (hci.result == kIOReturnSuccess && hciVal >= 2)
            || (spDiscoverable == true)

        appendDiagnostic("[\(tag)] discoverable check: \(results.joined(separator: ", ")) → \(nowDiscoverable ? "ON" : "OFF")")
        return nowDiscoverable
    }

    /// Read back the real discoverable state via preference API.
    func refreshDiscoverableState() {
        let nowDiscoverable = queryDiscoverableStateAllMethods(tag: "refresh")
        DispatchQueue.main.async { self.isDiscoverable = nowDiscoverable }
    }

    /// Start polling the discoverable state every 2 s.
    private func startDiscoverabilityPolling() {
        stopDiscoverabilityPolling()
        appendDiagnostic("🔄 Starting discoverable-state poll every 2 s (waiting for System Settings toggle).")
        discoverabilityPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Run system_profiler on background thread to avoid blocking UI
            DispatchQueue.global(qos: .utility).async {
                let nowDiscoverable = self.queryDiscoverableStateAllMethods(tag: "poll")
                let wasDiscoverable = self.isDiscoverable
                DispatchQueue.main.async { self.isDiscoverable = nowDiscoverable }
                if nowDiscoverable && !wasDiscoverable {
                    self.appendDiagnostic("🟢 Discoverable became ON. Switch で「持ち方/順番の変更」を開いてください。")
                    DispatchQueue.main.async {
                        self.pairingStatusMessage = "✅ Mac が検出可能になりました。Switch で「コントローラー › 持ち方/順番の変更」を開いてください。"
                        self.scanEnableSucceeded = true
                    }
                } else if !nowDiscoverable && wasDiscoverable {
                    self.appendDiagnostic("🔴 Discoverable became OFF。System Settings で再度ONにしてください。")
                    DispatchQueue.main.async {
                        self.pairingStatusMessage = "⚠️ Bluetooth の検出可能設定がOFFになりました。System Settings で再度ONにしてください。"
                        self.scanEnableSucceeded = false
                    }
                }
            }
        }
        RunLoop.main.add(discoverabilityPollTimer!, forMode: .common)
    }

    private func stopDiscoverabilityPolling() {
        discoverabilityPollTimer?.invalidate()
        discoverabilityPollTimer = nil
    }

    /// Open System Settings › Bluetooth so user can toggle manually.
    func openBluetoothSystemSettings() {
        let urls: [String] = [
            "x-apple.systempreferences:com.apple.BluetoothSettings",   // macOS 13+
            "x-apple.systempreferences:com.apple.preferences.Bluetooth" // older
        ]
        for raw in urls {
            if let url = URL(string: raw), NSWorkspace.shared.open(url) { return }
        }
    }

    /// Returns true if Bluetooth is currently discoverable (either via Preference API or HCI readback).
    var isScanEnabled: Bool {
        // Prefer Preference API readback (more reliable on macOS 13+).
        if let val = prefGetDiscoverable() {
            return val != 0
        }
        return Self.hostController.isScanEnable()
    }

    private func appendDiagnostic(_ message: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let line = "[\(formatter.string(from: Date()))] \(message)"
        diagnosticsLines.append(line)
        if diagnosticsLines.count > 500 {
            diagnosticsLines.removeFirst(diagnosticsLines.count - 500)
        }
        let merged = diagnosticsLines.joined(separator: "\n")
        DispatchQueue.main.async {
            self.diagnosticsLogText = merged
        }
        // print() ensures the line always appears in Xcode's debug console
        // regardless of os.log level filters.
        print("[joycontrol] \(line)")
        logger.info("\(line, privacy: .public)")
    }

    func clearDiagnosticsLog() {
        diagnosticsLines.removeAll()
        diagnosticsLogText = ""
        appendDiagnostic("Diagnostics log cleared.")
    }

    @discardableResult
    func copyDiagnosticsLogToPasteboard() -> Bool {
        let text = diagnosticsLogText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            pairingStatusMessage = "No debug log to copy yet."
            return false
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let success = pasteboard.setString(text, forType: .string)
        pairingStatusMessage = success ? "Debug log copied to clipboard." : "Failed to copy debug log."
        return success
    }

    private func formatIOReturn(_ value: IOReturn) -> String {
        let signed = Int32(value)
        let raw = UInt32(bitPattern: signed)
        let messagePointer = mach_error_string(kern_return_t(signed))
        let message = messagePointer.map { String(cString: $0) } ?? "unknown error"
        return "\(signed) (0x\(String(raw, radix: 16, uppercase: true))) \(message)"
    }

    private func callScanEnableWrite(selectorName: String, value: UInt8) -> IOReturn? {
        let selector = NSSelectorFromString(selectorName)
        guard Self.hostController.responds(to: selector) else {
            return nil
        }
        typealias Function = @convention(c) (AnyObject, Selector, UInt8) -> IOReturn
        let implementation = Self.hostController.method(for: selector)
        let function = unsafeBitCast(implementation, to: Function.self)
        return function(Self.hostController, selector, value)
    }

    private func callScanEnableRead(selectorName: String) -> (result: IOReturn, value: Int8)? {
        let selector = NSSelectorFromString(selectorName)
        guard Self.hostController.responds(to: selector) else {
            return nil
        }
        typealias Function = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<CChar>) -> IOReturn
        let implementation = Self.hostController.method(for: selector)
        let function = unsafeBitCast(implementation, to: Function.self)
        var readValue: CChar = 0
        let result = function(Self.hostController, selector, &readValue)
        return (result: result, value: Int8(readValue))
    }

    private func setConnectStage(_ message: String) {
        DispatchQueue.main.async {
            self.lastConnectStage = message
        }
    }

    override private init() {
        super.init()
        Self.hostController.delegate = self
        if Self.hostController.powerState == kBluetoothHCIPowerStateON {
            onBluetoothPoweredOn()
        } else {
            pairingStatusMessage = "Bluetooth is OFF on Mac. Turn it ON in System Settings."
        }
    }

    @discardableResult
    func setScanEnabled(enabled: Bool) -> Bool {
        appendDiagnostic("🔍 setScanEnabled(\(enabled ? "ON" : "OFF")) called")
        let scanModeValue: Byte = enabled
            ? Byte(kInquiryScanEnabledPageScanEnabled.rawValue)
            : Byte(kNoScansEnabled.rawValue)
        var verified = false

        // ── Attempt 0 (PRIMARY): IOBluetooth Preference API ─────────────────
        // IOBluetoothPreferenceSetDiscoverableState is a public C function that
        // talks to the bluetoothd daemon directly, bypassing HCI permission
        // checks that block raw HCI commands on macOS 13+.
        let prefSet = prefSetDiscoverable(enabled ? 1 : 0)
        appendDiagnostic("Preference API setDiscoverable(\(enabled ? 1 : 0)) -> \(prefSet ? "ok" : "sym not found")")
        if prefSet {
            // Small delay for daemon to apply the change.
            Thread.sleep(forTimeInterval: 0.15)
            let readback = prefGetDiscoverable() ?? -1
            appendDiagnostic("Preference API getDiscoverable -> \(readback)")
            verified = enabled ? (readback == 1) : (readback == 0)
            if verified {
                DispatchQueue.main.async { self.isDiscoverable = enabled }
            }
        }

        // ── Attempt 1: direct IOBluetooth HCI WriteScanEnable ────────────────
        let directResult = Self.hostController.bluetoothHCIWriteScanEnable(scanModeValue)
        let directReadback = Self.hostController.readScanEnableState()
        appendDiagnostic("HCI WriteScanEnable -> \(formatIOReturn(directResult)); readback=\(formatIOReturn(directReadback.result)) value=\(directReadback.value)")
        if !verified {
            verified = isScanReadbackExpected(readResult: directReadback.result, readValue: directReadback.value, enabled: enabled)
            if verified { DispatchQueue.main.async { self.isDiscoverable = enabled } }
        }

        // ── Attempt 2: Broadcom BFC path ─────────────────────────────────────
        if !verified {
            if let broadcomWriteResult = callScanEnableWrite(selectorName: "BluetoothHCIBroadcomBFCWriteScanEnable:", value: scanModeValue),
               let broadcomRead = callScanEnableRead(selectorName: "BluetoothHCIBroadcomBFCReadScanEnable:")
            {
                appendDiagnostic("Broadcom BFC write -> \(formatIOReturn(broadcomWriteResult)); readback=\(formatIOReturn(broadcomRead.result)) value=\(broadcomRead.value)")
                // Only trust readback value – "successful" return code alone is not enough on macOS 15
                if isScanReadbackExpected(readResult: broadcomRead.result, readValue: broadcomRead.value, enabled: enabled) {
                    verified = true
                    DispatchQueue.main.async { self.isDiscoverable = enabled }
                }
            }
        }

        // ── Attempt 3: BluetoothDarwin HostController fallback ───────────────
        if !verified && directResult != kIOReturnSuccess {
            do {
                try Self.hostControllerDefault.writeScanEnable(
                    scanEnable: enabled ? .inquiryAndPageScan : .noScans
                )
                let fallbackReadback = Self.hostController.readScanEnableState()
                appendDiagnostic("BluetoothDarwin fallback -> readback=\(formatIOReturn(fallbackReadback.result)) value=\(fallbackReadback.value)")
                if isScanReadbackExpected(readResult: fallbackReadback.result, readValue: fallbackReadback.value, enabled: enabled) {
                    verified = true
                    DispatchQueue.main.async { self.isDiscoverable = enabled }
                }
            } catch {
                appendDiagnostic("BluetoothDarwin fallback failed: \(String(describing: error))")
            }
        }

        // ── Summary ───────────────────────────────────────────────────────────
        appendDiagnostic("setScanEnabled(\(enabled)) final verified=\(verified)")
        pairingRequestedEnabled = enabled

        if enabled {
            // Rename Mac to "Pro Controller" so the Switch recognises it correctly.
            // scutil --set ComputerName works without sudo and the BT adapter
            // reflects the new name immediately.
            DispatchQueue.global(qos: .userInitiated).async { self.adoptProControllerName() }
            // macOS 15 silently ignores all programmatic WriteScanEnable.
            // Start polling so we detect the state change when the user
            // manually enables "Discoverable" in System Settings > Bluetooth.
            startDiscoverabilityPolling()
            if !readyForInput {
                connectNintendoSwitch(deviceAddress)
            }
        } else {
            stopDiscoverabilityPolling()
            switchDeviceConnectNotification?.unregister()
            switchDeviceConnectNotification = nil
            DispatchQueue.global(qos: .userInitiated).async { self.restoreOriginalName() }
        }

        DispatchQueue.main.async {
            self.scanEnableSucceeded = verified
            self.waitingForIncomingConnection = enabled
            if enabled {
                if verified {
                    self.pairingStatusMessage =
                        "✅ Mac が検出可能になりました。Switch で「コントローラー › 持ち方/順番の変更」を開いてください。"
                } else {
                    // macOS 15 では HCI/Preference API がブロックされるため手動設定が必要。
                    self.pairingStatusMessage =
                        "⚠️ macOS がプログラムからの検出可能化をブロックしています。\n" +
                        "「Bluetooth 設定を開く」→「このMacを検出可能にする」をONにしてください。\n" +
                        "ONにすると自動で検知されます。"
                }
            } else {
                self.waitingForIncomingConnection = false
                self.isDiscoverable = false
                self.pairingStatusMessage = "ペアリングモード OFF。"
            }
        }
        return true
    }

    private func isScanReadbackExpected(readResult: IOReturn, readValue: Int8, enabled: Bool) -> Bool {
        guard readResult == kIOReturnSuccess else {
            return false
        }
        let normalized = Int(readValue) & 0xFF
        if enabled {
            // Prefer inquiry+page scan (0x03), but accept page scan only (0x02) if macOS downgrades inquiry bit.
            return normalized == 0x03 || normalized == 0x02
        }
        return normalized == 0x00
    }

    @discardableResult
    func detectNintendoSwitchAddress() -> String? {
        appendDiagnostic("Auto-detect requested.")
        refreshAddressCandidates()
        guard let bestCandidate = recommendedSwitchCandidate() else {
            _ = startDeviceDiscovery()
            appendDiagnostic("Auto-detect found no candidates. Triggered scan.")
            return nil
        }
        appendDiagnostic("Auto-detect selected \(bestCandidate.displayName) [\(bestCandidate.address)]")
        return setSelectedCandidateAddress(bestCandidate.address)
    }

    @discardableResult
    func selectRecommendedSwitchCandidate() -> String? {
        refreshAddressCandidates()
        guard let candidate = recommendedSwitchCandidate() else {
            pairingStatusMessage = "今回のScanでSwitch候補が見つかっていません。Change Grip/Orderを開いたまま再Scanしてください。"
            appendDiagnostic("No recommended Switch candidate available.")
            return nil
        }
        appendDiagnostic("Recommended candidate selected \(candidate.displayName) [\(candidate.address)] score=\(candidate.score)")
        return setSelectedCandidateAddress(candidate.address)
    }

    @discardableResult
    func setSelectedCandidateAddress(_ address: String) -> String? {
        let normalized = normalizeAddress(address)
        guard let candidate = addressCandidates.first(where: { $0.address == normalized }) else {
            pairingStatusMessage = "Selected address is not in current candidates."
            return nil
        }
        let suspiciousNonSwitch = isLikelyNonSwitchCandidate(candidate)
        if suspiciousNonSwitch {
            appendDiagnostic("Allowing manual selection for suspicious candidate: \(candidate.summary)")
        }
        guard applyTargetDeviceAddress(normalized) else {
            pairingStatusMessage = "Failed to prepare selected device."
            appendDiagnostic("Failed to apply selected device \(normalized)")
            return nil
        }
        deviceAddress = normalized
        pairingStatusMessage = suspiciousNonSwitch
            ? "Selected address: \(candidate.displayName) [\(normalized)] (warning: name/class does not look like Switch)"
            : "Selected address: \(candidate.displayName) [\(normalized)]"
        appendDiagnostic("Selected candidate \(candidate.displayName) [\(normalized)]")
        return normalized
    }

    func refreshAddressCandidates(updateStatusMessage: Bool = true) {
        let recentDevices = (IOBluetoothDevice.recentDevices(0) as? [IOBluetoothDevice]) ?? []
        let pairedDevices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let discoveredDevices = Array(discoveredDevicesByAddress.values)
        let allDevices = recentDevices + pairedDevices + discoveredDevices

        guard !allDevices.isEmpty else {
            addressCandidates = []
            if updateStatusMessage {
                pairingStatusMessage = "No Bluetooth devices found on this Mac yet."
            }
            return
        }

        var devicesByAddress: [String: IOBluetoothDevice] = [:]
        for device in allDevices {
            let address = normalizeAddress(device.addressString)
            guard !address.isEmpty else {
                continue
            }
            devicesByAddress[address] = device
        }

        let candidates = devicesByAddress.values.map { device -> SwitchAddressCandidate in
            let address = normalizeAddress(device.addressString)
            let displayName = device.nameOrAddress ?? "Unknown device"
            let nameResolved = isNameResolved(displayName: displayName, address: address)
            let vendorHint = vendorHintForAddress(address)
            let classHint = classHintForDevice(device)
            let likelySwitch = isLikelySwitchDevice(device, displayName: displayName)
            let seenInCurrentScan = discoveredDevicesByAddress[address] != nil
            let score = scoreForAddressCandidate(
                device,
                address: address,
                displayName: displayName,
                vendorHint: vendorHint,
                classHint: classHint,
                likelySwitch: likelySwitch,
                nameResolved: nameResolved,
                seenInCurrentScan: seenInCurrentScan
            )
            return SwitchAddressCandidate(
                address: address,
                displayName: displayName,
                vendorHint: vendorHint,
                classHint: classHint,
                likelySwitch: likelySwitch,
                nameResolved: nameResolved,
                seenInCurrentScan: seenInCurrentScan,
                isPaired: device.isPaired(),
                isConnected: device.isConnected(),
                recentAccessDate: device.recentAccessDate(),
                score: score
            )
        }
        .sorted { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            let leftRecent = lhs.recentAccessDate ?? .distantPast
            let rightRecent = rhs.recentAccessDate ?? .distantPast
            return leftRecent > rightRecent
        }

        addressCandidates = candidates
        guard updateStatusMessage else {
            return
        }
        if let first = candidates.first {
            pairingStatusMessage = "Found \(candidates.count) candidates. Top: \(first.displayName) [\(first.address)]"
        } else if discoveryRunning {
            pairingStatusMessage = "Scanning nearby Bluetooth devices..."
        } else {
            pairingStatusMessage = "Could not detect a usable Switch address."
        }
    }

    func resolveDeviceNames(limit: Int = 12) {
        if discoveryRunning {
            pairingStatusMessage = "Scan中は名前解決を保留します。Scan完了後に実行してください。"
            appendDiagnostic("Skipped resolveDeviceNames: inquiry is still running.")
            return
        }
        guard !addressCandidates.isEmpty else {
            pairingStatusMessage = "No candidates to resolve. Run Scan Nearby first."
            return
        }

        var requested = 0
        var requestFailures = 0
        for candidate in addressCandidates {
            if requested >= max(1, limit) {
                break
            }
            guard !candidate.nameResolved else {
                continue
            }
            let address = candidate.address
            guard !pendingNameRequests.contains(address) else {
                continue
            }
            guard let device = IOBluetoothDevice(addressString: address) else {
                continue
            }
            let result = device.remoteNameRequest(self)
            if result == kIOReturnSuccess {
                pendingNameRequests.insert(address)
                discoveredDevicesByAddress[address] = device
                requested += 1
            } else {
                requestFailures += 1
                appendDiagnostic("remoteNameRequest failed for \(address): \(formatIOReturn(result))")
            }
        }

        if requested > 0 {
            pairingStatusMessage = "Resolving device names (\(requested) request(s))..."
            appendDiagnostic("Requested remote names for \(requested) candidate(s).")
        } else if requestFailures > 0 {
            pairingStatusMessage = "Device name resolution failed (\(requestFailures))."
        } else {
            pairingStatusMessage = "All visible candidates already have names (or name request unavailable)."
        }
    }

    @discardableResult
    func startDeviceDiscovery(durationInSeconds: Int = 20) -> Bool {
        guard Self.hostController.powerState == kBluetoothHCIPowerStateON else {
            pairingStatusMessage = "Bluetooth is OFF on Mac. Turn it ON in System Settings."
            appendDiagnostic("Scan aborted: Bluetooth power is OFF.")
            return false
        }

        if !hostControllerConfigured {
            appendDiagnostic("Host controller not configured. Re-running host setup before scan.")
            configureHostControllerForNintendoSwitch()
            guard hostControllerConfigured else {
                pairingStatusMessage = "Cannot start scan because host setup failed. Copy Debug Log."
                appendDiagnostic("Scan aborted: host setup is incomplete.")
                return false
            }
        }

        // Best-effort: try to enable page-scan before inquiry.
        // IOBluetoothDeviceInquiry (active scanning) works regardless of
        // WriteScanEnable state, so we never block the scan on its result.
        if !pairingRequestedEnabled {
            appendDiagnostic("Enabling Allow Pairing automatically before scan (best-effort).")
            setScanEnabled(enabled: true)
        }

        if let deviceInquiry {
            deviceInquiry.stop()
            self.deviceInquiry = nil
        }
        discoveredDevicesByAddress.removeAll()

        guard let inquiry = IOBluetoothDeviceInquiry(delegate: self) else {
            pairingStatusMessage = "Failed to start Bluetooth inquiry."
            return false
        }

        // updateNewDeviceNames を false にすると inquiry 応答が早くなる。
        // 名前解決は後から resolveDeviceNames() で行う。
        inquiry.updateNewDeviceNames = false
        let clampedDuration = max(8, min(60, durationInSeconds))
        inquiry.inquiryLength = UInt8(clampedDuration)
        let startResult = inquiry.start()
        guard startResult == kIOReturnSuccess else {
            pairingStatusMessage = "Bluetooth inquiry 開始失敗: \(formatIOReturn(startResult))"
            appendDiagnostic("Scan start failed: \(formatIOReturn(startResult))")
            return false
        }

        deviceInquiry = inquiry
        discoveryRunning = true
        pairingStatusMessage = "スキャン中 (\(clampedDuration)秒)。Switch を「持ち方/順番の変更」にしてください。"
        appendDiagnostic("Scan started for \(clampedDuration) second(s). updateNewDeviceNames=false.")
        return true
    }

    func stopDeviceDiscovery() {
        guard let deviceInquiry else {
            discoveryRunning = false
            return
        }
        deviceInquiry.stop()
        self.deviceInquiry = nil
        discoveryRunning = false
        appendDiagnostic("Scan stopped by user.")
    }

    private func scoreForAddressCandidate(
        _ device: IOBluetoothDevice,
        address: String,
        displayName: String,
        vendorHint: String,
        classHint: String,
        likelySwitch: Bool,
        nameResolved: Bool,
        seenInCurrentScan: Bool
    ) -> Int {
        var score = 0
        let name = displayName.lowercased()
        if name.contains("nintendo") {
            score += 80
        }
        if name.contains("switch") {
            score += 80
        }
        if name.contains("joy-con") {
            score += 40
        }
        if likelySwitch {
            score += 80
        }
        if vendorHint == "vendor:nintendo-oui" {
            score += 120
        }
        if seenInCurrentScan {
            score += 70
        }
        if nameResolved {
            score += 20
        }
        let majorClass = Int((UInt32(device.classOfDevice) & 0x00001F00) >> 8)
        let minorClass = Int((UInt32(device.classOfDevice) & 0x000000FC) >> 2)
        if majorClass == 0x05 {
            let peripheralMinor = minorClass & 0x0F
            if peripheralMinor == 0x01 || peripheralMinor == 0x02 || peripheralMinor == 0x03 {
                score += 30
            }
        } else if classHint == "class:audio-video" || classHint == "class:computer" || classHint == "class:phone" {
            score -= 20
        } else if classHint == "class:unclassified" && seenInCurrentScan && !nameResolved {
            // Switch sometimes appears as unresolved/classless during inquiry.
            score += 40
        }
        if device.isPaired() {
            score += seenInCurrentScan ? 15 : 0
        }
        if device.isConnected() {
            // A device already connected to this Mac is usually not the Switch target.
            score -= 70
        }
        if !device.isPaired(), seenInCurrentScan {
            score += 25
        }
        if address.hasPrefix("00:00:00") {
            score -= 50
        }
        if isLikelyNonSwitchDevice(displayName: displayName, classHint: classHint) {
            score -= 220
        }
        return score
    }

    private func vendorHintForAddress(_ address: String) -> String {
        let prefix = String(address.prefix(8))
        let nintendoOuiPrefixes: Set<String> = [
            "7C:BB:8A",
            "98:B6:E9",
            "B8:AE:6E",
            "CC:FB:65",
            "40:F4:07",
            "E8:4E:06",
            "DC:68:EB",
            "A4:C0:E1",
            "BC:FF:4D",
            "6C:56:97"
        ]
        if nintendoOuiPrefixes.contains(prefix) {
            return "vendor:nintendo-oui"
        }
        return "vendor:unknown"
    }

    private func isNameResolved(displayName: String, address: String) -> Bool {
        let normalizedDisplay = normalizeAddress(displayName)
        if normalizedDisplay == address {
            return false
        }
        if displayName.replacingOccurrences(of: "-", with: ":").uppercased() == address {
            return false
        }
        return true
    }

    private func isLikelySwitchDevice(_ device: IOBluetoothDevice, displayName: String) -> Bool {
        let lowerName = displayName.lowercased()
        if lowerName.contains("nintendo") || lowerName.contains("switch") || lowerName.contains("joy-con") {
            return true
        }

        let majorClass = Int((UInt32(device.classOfDevice) & 0x00001F00) >> 8)
        let minorClass = Int((UInt32(device.classOfDevice) & 0x000000FC) >> 2)
        if majorClass == 0x05 {
            let peripheralMinor = minorClass & 0x0F
            if peripheralMinor == 0x01 || peripheralMinor == 0x02 || peripheralMinor == 0x03 {
                return true
            }
        }
        return false
    }

    private func classHintForDevice(_ device: IOBluetoothDevice) -> String {
        let majorClass = Int((UInt32(device.classOfDevice) & 0x00001F00) >> 8)
        let minorClass = Int((UInt32(device.classOfDevice) & 0x000000FC) >> 2)

        switch majorClass {
        case 0x00:
            return "class:misc"
        case 0x01:
            return "class:computer"
        case 0x02:
            return "class:phone"
        case 0x03:
            return "class:lan"
        case 0x04:
            return "class:audio-video"
        case 0x05:
            let peripheralMinor = minorClass & 0x0F
            switch peripheralMinor {
            case 0x01:
                return "class:peripheral-joystick"
            case 0x02:
                return "class:peripheral-gamepad"
            case 0x03:
                return "class:peripheral-remote"
            default:
                return "class:peripheral"
            }
        case 0x06:
            return "class:imaging"
        case 0x07:
            return "class:wearable"
        case 0x08:
            return "class:toy"
        case 0x09:
            return "class:health"
        case 0x1F:
            return "class:unclassified"
        default:
            return "class:unknown"
        }
    }

    private func normalizeAddress(_ rawAddress: String) -> String {
        rawAddress.replacingOccurrences(of: "-", with: ":").uppercased()
    }

    private func resolveHostAddressViaIOBluetooth() -> BluetoothAddress? {
        guard let rawAddress = IOBluetoothHostController.default()?.addressAsString() else {
            appendDiagnostic("IOBluetoothHostController.default address is unavailable.")
            return nil
        }
        let normalized = normalizeAddress(rawAddress)
        guard let parsed = BluetoothAddress(rawValue: normalized) else {
            appendDiagnostic("Failed to parse local host address from IOBluetooth: \(rawAddress)")
            return nil
        }
        appendDiagnostic("Resolved local host address via IOBluetooth: \(parsed.rawValue)")
        return parsed
    }

    private func isLikelyNonSwitchDevice(displayName: String, classHint: String) -> Bool {
        let lowerName = displayName.lowercased()
        let bannedNameKeywords = [
            "tv", "テレビ", "bravia", "regza", "aquos", "fire tv", "apple tv",
            "iphone", "ipad", "watch", "airpods", "beats", "macbook", "imac"
        ]
        if bannedNameKeywords.contains(where: { lowerName.contains($0) }) {
            return true
        }
        let nonControllerClasses: Set<String> = [
            "class:audio-video",
            "class:phone",
            "class:computer",
            "class:wearable"
        ]
        return nonControllerClasses.contains(classHint)
    }

    private func isLikelyNonSwitchCandidate(_ candidate: SwitchAddressCandidate) -> Bool {
        isLikelyNonSwitchDevice(displayName: candidate.displayName, classHint: candidate.classHint)
    }

    private func recommendedSwitchCandidate() -> SwitchAddressCandidate? {
        guard !addressCandidates.isEmpty else {
            return nil
        }

        let currentScanCandidates = addressCandidates.filter { $0.seenInCurrentScan }
        guard !currentScanCandidates.isEmpty else {
            // Do not auto-select old paired devices if this scan did not discover anything new.
            return nil
        }

        let strictCandidates = currentScanCandidates.filter { candidate in
            let lowerName = candidate.displayName.lowercased()
            return !isLikelyNonSwitchCandidate(candidate) && (
                candidate.vendorHint == "vendor:nintendo-oui"
                || candidate.likelySwitch
                || lowerName.contains("nintendo")
                || lowerName.contains("switch")
                || lowerName.contains("joy-con")
            )
        }
        if let strictBest = strictCandidates.max(by: { $0.score < $1.score }) {
            return strictBest
        }

        let unresolvedCandidates = currentScanCandidates.filter { candidate in
            !isLikelyNonSwitchCandidate(candidate) && !candidate.nameResolved && !candidate.isConnected
        }
        if let unresolvedBest = unresolvedCandidates.max(by: { $0.score < $1.score }) {
            return unresolvedBest
        }

        return nil
    }

    @discardableResult
    private func applyTargetDeviceAddress(_ normalizedAddress: String) -> Bool {
        guard let targetDevice = IOBluetoothDevice(addressString: normalizedAddress) else {
            pairingStatusMessage = "Invalid address format. Example: AA:BB:CC:DD:EE:FF"
            return false
        }

        let currentAddress = nintendoSwitch.map { normalizeAddress($0.addressString) } ?? ""
        if currentAddress != normalizedAddress {
            // Reset transport state when target device changes.
            controllerProtocol = nil
            readyForInput = false
            controlChannel = nil
            interruptChannel = nil
            controlChannelOutgoing = nil
            interruptChannelOutgoing = nil
            nintendoSwitch = targetDevice
        }
        return true
    }

    func controllerProtocolConnectionLost() {
        stopQuickActionLoop()
        stopDiscoverabilityPolling()
        restoreOriginalName()
        interruptChannel = nil
        controlChannel = nil
        controllerProtocol = nil
        nintendoSwitch = nil
        interruptChannelOutgoing = nil
        controlChannelOutgoing = nil
        readyForInput = false
        waitingForIncomingConnection = false
        DispatchQueue.main.async {
            self.pairingStatusMessage = "Switch との接続が切れました。再ペアリングするには「ペアリング許可」をONにしてください。"
            self.setConnectStage("Disconnected")
        }
    }

    private func configureHostControllerForNintendoSwitch() {
        hostControllerConfigured = false
        hostAddress = nil

        // Attempt 1: BluetoothDarwin writeLocalName
        var localNameSet = false
        do {
            try Self.hostControllerDefault.writeLocalName(Self.deviceName)
            appendDiagnostic("Host local name set via HostControllerDefault.")
            localNameSet = true
        } catch {
            appendDiagnostic("Host local name write via HostControllerDefault failed: \(String(describing: error))")
        }

        // Attempt 2: IOBluetoothHostController HCI WriteLocalName via undocumented selector
        if !localNameSet {
            let selectorName = "bluetoothHCIWriteLocalName:"
            let selector = NSSelectorFromString(selectorName)
            if Self.hostController.responds(to: selector) {
                // The method takes a C string (UnsafePointer<CChar>)
                typealias WriteLocalNameFn = @convention(c) (AnyObject, Selector, UnsafePointer<CChar>) -> IOReturn
                let impl = Self.hostController.method(for: selector)
                let fn = unsafeBitCast(impl, to: WriteLocalNameFn.self)
                let nameBytes = Self.deviceName.utf8CString
                let result = nameBytes.withUnsafeBufferPointer { ptr -> IOReturn in
                    fn(Self.hostController, selector, ptr.baseAddress!)
                }
                appendDiagnostic("HCI WriteLocalName (selector) -> \(formatIOReturn(result))")
                localNameSet = result == kIOReturnSuccess
            } else {
                appendDiagnostic("bluetoothHCIWriteLocalName: selector not found on host controller")
            }
        }
        if !localNameSet {
            appendDiagnostic("⚠️ Could not set local BT name to 'Pro Controller'. EIR name was set successfully so Switch should still see the correct name in inquiry response.")
        }

        do {
            hostAddress = try Self.hostControllerDefault.readDeviceAddress()
            if let hostAddress {
                appendDiagnostic("Host address via HostControllerDefault: \(hostAddress.rawValue)")
            }
        } catch {
            logger.error("Host device address read failed: \(String(describing: error))")
            appendDiagnostic("Host controller setup failed before HCI writes: \(String(describing: error))")
            hostAddress = resolveHostAddressViaIOBluetooth()
        }

        if hostAddress == nil {
            hostAddress = resolveHostAddressViaIOBluetooth()
        }

        let controller = Self.hostController
        let classNum = 0x000508
        controller.delegate = self
        let writeClassResult = controller.bluetoothHCIWriteClass(ofDevice: BluetoothClassOfDevice(classNum))
        let writeAuthResult = controller.bluetoothHCIWriteAuthenticationEnable(Byte(kAuthenticationDisabled.rawValue))
        let writeSimplePairingModeResult = controller.bluetoothHCIWriteSimplePairingMode(Byte(kBluetoothHCISimplePairingModeEnabled.rawValue))
        let writeSimplePairingDebugResult = controller.bluetoothHCIWriteSimplePairingDebugMode(Byte(kBluetoothHCISimplePairingDebugModeEnabled.rawValue))
        let writeInquiryResponseResult = controller.setExtendedInquiryResponse(deviceName: Self.deviceName)
        appendDiagnostic("Host setup writeClass -> \(formatIOReturn(writeClassResult))")
        appendDiagnostic("Host setup writeAuthEnable -> \(formatIOReturn(writeAuthResult))")
        appendDiagnostic("Host setup writeSimplePairingMode -> \(formatIOReturn(writeSimplePairingModeResult))")
        appendDiagnostic("Host setup writeSimplePairingDebugMode -> \(formatIOReturn(writeSimplePairingDebugResult))")
        appendDiagnostic("Host setup writeExtendedInquiryResponse -> \(formatIOReturn(writeInquiryResponseResult))")
        let hostSetupFailures = [
            writeClassResult,
            writeAuthResult,
            writeSimplePairingModeResult,
            writeSimplePairingDebugResult,
            writeInquiryResponseResult
        ].filter { $0 != kIOReturnSuccess }
        if !hostSetupFailures.isEmpty {
            DispatchQueue.main.async {
                self.pairingStatusMessage = "Bluetooth host setup had \(hostSetupFailures.count) warning(s). Copy Debug Log."
            }
        }
        // ── SDP Service Record ────────────────────────────────────────────
        // Publish the HID service record so the Switch can discover us.
        // A missing or unpublishable record means OUTGOING connections still work,
        // but the Switch cannot initiate the first pairing from Change Grip/Order.
        if let sdpPath = Bundle.main.path(forResource: "NintendoSwitchControllerSDP", ofType: "plist") {
            if let record = addSdpRecordFromPlist(sdpPath) {
                serviceRecord = record
                appendDiagnostic("SDP service record published successfully.")
            } else {
                appendDiagnostic("⚠️ SDP record could not be published (Bluetooth daemon may be restricted). " +
                                 "Incoming pairing from Switch may not work. Try: System Settings › Bluetooth › " +
                                 "turn OFF then ON.")
                DispatchQueue.main.async {
                    self.pairingStatusMessage =
                        "⚠️ SDP 登録失敗。着信ペアリングが動作しない可能性があります。" +
                        "Bluetooth を OFF→ON してアプリを再起動してください。"
                }
            }
        } else {
            logger.error("NintendoSwitchControllerSDP.plist not found in app bundle.")
            appendDiagnostic("❌ NintendoSwitchControllerSDP.plist がバンドルに見つかりません。ビルドを確認してください。")
        }

        // ── HID Channel Notifications ────────────────────────────────────
        // Register BEFORE setting hostControllerConfigured so we never miss
        // an incoming channel open even when SDP failed.
        // Store the returned IOBluetoothUserNotification objects; if they are
        // not retained the registration is silently cancelled immediately and
        // newL2CAPChannelOpened will never fire.
        let hidNotifications = registerHIDChannelsOpen(target: self, selector: #selector(newL2CAPChannelOpened))
        hidControlNotification = hidNotifications.control
        hidInterruptNotification = hidNotifications.interrupt
        appendDiagnostic("Registered incoming HID L2CAP channel notifications (control: \(hidNotifications.control != nil ? "✅" : "❌"), interrupt: \(hidNotifications.interrupt != nil ? "✅" : "❌")).")

        if hostAddress == nil {
            appendDiagnostic("⚠️ Host Bluetooth address unavailable – input initialisation may fail on first connect.")
        }

        hostControllerConfigured = true
        appendDiagnostic("Host controller configuration completed (SDP published: \(serviceRecord != nil)).")
    }

    private func onBluetoothPoweredOn() {
        appendDiagnostic("Bluetooth power ON detected.")
        configureHostControllerForNintendoSwitch()
        refreshDiscoverableState()
    }

    private func onBluetoothPoweredOff() {
        appendDiagnostic("Bluetooth power OFF detected.")
        stopDeviceDiscovery()
        addressCandidates = []
        hostControllerConfigured = false
        pairingStatusMessage = "Bluetooth is OFF on Mac. Turn it ON in System Settings."
    }

    /// Prepares the app to receive an incoming HID connection from the Switch.
    ///
    /// The Switch (HID Host) in "Change Grip/Order" mode scans for HID devices
    /// and then INITIATES the connection TO the Mac.  The Mac must be passive:
    /// discoverable, SDP published, and L2CAP channel notifications registered.
    ///
    /// Do NOT call openConnection() here — the Switch is NOT in page scan mode
    /// during "Change Grip/Order" so any outgoing page from Mac will time out.
    func connectNintendoSwitch(_ address: String) {
        appendDiagnostic("🔌 connectNintendoSwitch (passive-wait) inputAddress=\(address)")
        setConnectStage("Preparing passive wait")

        // Optionally record the expected Switch address for diagnostics.
        let normalizedAddress = normalizeAddress(address)
        if !normalizedAddress.isEmpty {
            if applyTargetDeviceAddress(normalizedAddress) {
                deviceAddress = normalizedAddress
                appendDiagnostic("Target address set: \(normalizedAddress)")
            } else {
                appendDiagnostic("⚠️ Could not resolve target address \(normalizedAddress) – will accept any incoming connection.")
            }
        }

        if readyForInput {
            pairingStatusMessage = "Already connected and ready for input."
            appendDiagnostic("Connect skipped: already readyForInput=true")
            setConnectStage("Already connected")
            return
        }

        // Ensure host is configured (SDP published, notifications registered).
        if !hostControllerConfigured {
            appendDiagnostic("Host not yet configured – running setup now.")
            configureHostControllerForNintendoSwitch()
        }

        // Confirm notifications are alive.
        let ctrlOK = hidControlNotification != nil
        let intrOK = hidInterruptNotification != nil
        appendDiagnostic("L2CAP channel-open notifications: control=\(ctrlOK ? "✅" : "❌")  interrupt=\(intrOK ? "✅" : "❌")")

        if !ctrlOK || !intrOK {
            appendDiagnostic("❌ Channel notifications could not be registered. Bluetooth may be off or restricted.")
            pairingStatusMessage = "⚠️ チャンネル通知の登録に失敗。Bluetoothを再起動してください。"
            setConnectStage("Notification registration failed")
            return
        }

        // ── Register for ACL connect notification on the Switch device ───────
        // Strategy: macOS's IOHIDFamily driver intercepts INCOMING HID L2CAP
        // channels before user-space gets them, so we cannot rely on
        // newL2CAPChannelOpened for incoming Switch→Mac connections.
        //
        // Instead, we watch for the Switch's ACL link to come up (which happens
        // when the Switch pages the Mac during the "Change Grip/Order" pairing
        // dialog). The moment the ACL link is established we race to open
        // OUTGOING L2CAP channels FROM Mac TO Switch (PSM 17 and 19).
        // The Switch in "Change Grip/Order" accepts these as a HID Host would.
        // Because WE open the channels (not the Switch), macOS's HID driver has
        // no chance to intercept.
        // register(forConnectNotifications:) is a class method — fires for ANY
        // device connection. We filter for the Switch's address in the callback.
        switchDeviceConnectNotification?.unregister()
        switchDeviceConnectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(onSwitchDeviceConnected(_:device:))
        )
        let targetAddr = nintendoSwitch.map { normalizeAddress($0.addressString ?? "") } ?? "any"
        appendDiagnostic("Registered ACL connect notification (will filter for \(targetAddr)).")

        pairingStatusMessage = "⏳ Switch からの接続を待っています。「持ち方/順番の変更」を開いてダイアログが出たら「接続」を押してください。"
        appendDiagnostic("✅ Waiting for Switch ACL link. When pairing dialog appears, click 接続.")
        setConnectStage("Waiting for Switch ACL")
        waitingForIncomingConnection = true
    }

    /// Fired when the Switch's Bluetooth device establishes an ACL link to this Mac
    /// (e.g. after the user clicks 接続 in the system pairing dialog).
    /// We immediately open outgoing HID L2CAP channels TO the Switch so that
    /// macOS's IOHIDFamily driver cannot intercept them.
    @objc private func onSwitchDeviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let addr = normalizeAddress(device.addressString ?? "")
        // Filter: only act on the Switch we're targeting (if address is known).
        if let expected = nintendoSwitch.map({ normalizeAddress($0.addressString ?? "") }),
           !expected.isEmpty, addr != expected {
            appendDiagnostic("ACL connect from \(addr) — not our Switch (\(expected)), ignoring.")
            return
        }
        appendDiagnostic("🔗 Switch ACL link up (\(addr)). Opening outgoing HID L2CAP channels immediately…")
        DispatchQueue.main.async {
            self.pairingStatusMessage = "🔗 ACL確立。HIDチャンネルを開いています…"
            self.setConnectStage("ACL up – opening L2CAP outgoing")
        }
        // Run on a background thread so we don't block the notification callback.
        DispatchQueue.global(qos: .userInteractive).async {
            self.openOutgoingHIDChannels(to: device)
        }
    }

    /// Opens outgoing L2CAP HID channels FROM this Mac TO the Switch.
    /// Called immediately after the ACL link is established.
    private func openOutgoingHIDChannels(to device: IOBluetoothDevice) {
        // Control channel – PSM 0x0011
        var controlCh: IOBluetoothL2CAPChannel?
        let ctrlResult = device.openL2CAPChannelSync(&controlCh, withPSM: Self.controlPsm, delegate: self)
        appendDiagnostic("openL2CAPChannelSync PSM 0x0011 → Switch: \(formatIOReturn(ctrlResult))")

        // Interrupt channel – PSM 0x0013
        var interruptCh: IOBluetoothL2CAPChannel?
        let intrResult = device.openL2CAPChannelSync(&interruptCh, withPSM: Self.interruptPsm, delegate: self)
        appendDiagnostic("openL2CAPChannelSync PSM 0x0013 → Switch: \(formatIOReturn(intrResult))")

        if ctrlResult != kIOReturnSuccess && intrResult != kIOReturnSuccess {
            appendDiagnostic("❌ Both outgoing HID channel opens failed. Switch may have exited pairing mode.")
            DispatchQueue.main.async {
                self.pairingStatusMessage = "❌ HIDチャンネルを開けませんでした。Switch を「持ち方/順番の変更」に戻して再試行してください。"
                self.setConnectStage("Outgoing L2CAP failed")
            }
        }
        // l2capChannelOpenComplete will fire for any channel that succeeds and
        // handle the rest (storing channels, initialising ControllerProtocol, etc.)
    }

    // REMOVED: attemptConnectionTransport / openConnection() approach.
    //
    // Analysis: The Nintendo Switch in "Change Grip/Order" mode is a Bluetooth
    // HID HOST doing an INQUIRY scan to find HID DEVICES.  It is NOT in page
    // scan mode, so any Mac→Switch openConnection() will always time out with
    // kIOReturnTimeout.
    //
    // Correct flow:
    //   1. Mac is discoverable (inquiry+page scan ON when System Settings is open)
    //   2. Switch inquires → finds "Pro Controller" (Mac) via SDP advertisement
    //   3. Switch PAGES Mac (Switch initiates the ACL link)
    //   4. Switch opens PSM 0x0011 then 0x0013 TO Mac
    //   5. newL2CAPChannelOpened fires → l2capChannelOpenComplete completes setup
    //
    // The Mac is purely passive.  No outgoing connection attempt is needed or
    // correct.  Calling openConnection() from Mac to Switch will always fail.

    func disconnectNintendoSwitch() {
        logger.debug(#function)
        appendDiagnostic("Disconnect requested.")
        setConnectStage("Disconnecting")
        switchDeviceConnectNotification?.unregister()
        switchDeviceConnectNotification = nil
        stopQuickActionLoop()
        let localInterruptChannel = interruptChannel
        let localControlChannel = controlChannel
        let localInterruptOutgoing = interruptChannelOutgoing
        let localControlOutgoing = controlChannelOutgoing
        let localSwitch = nintendoSwitch

        interruptChannel = nil
        controlChannel = nil
        interruptChannelOutgoing = nil
        controlChannelOutgoing = nil
        controllerProtocol = nil
        readyForInput = false
        pairingStatusMessage = "Disconnected."
        setConnectStage("Disconnected")

        DispatchQueue.main.async {
            _ = localInterruptChannel?.close()
            _ = localControlChannel?.close()
            _ = localInterruptOutgoing?.close()
            _ = localControlOutgoing?.close()
            _ = localSwitch?.closeConnection()
        }
        appendDiagnostic("Disconnect completed.")
    }

    @objc
    func newL2CAPChannelOpened(notification _: IOBluetoothUserNotification, channel: IOBluetoothL2CAPChannel) {
        let remote = channel.device?.nameOrAddress ?? normalizeAddress(channel.device?.addressString ?? "")
        let psmName: String
        switch channel.psm {
        case NintendoSwitchBluetoothManager.controlPsm:   psmName = "HID Control (0x0011)"
        case NintendoSwitchBluetoothManager.interruptPsm: psmName = "HID Interrupt (0x0013)"
        default: psmName = "unknown (0x\(String(channel.psm, radix: 16, uppercase: true)))"
        }
        appendDiagnostic("🔔 newL2CAPChannelOpened psm=\(psmName) remote=\(remote)")

        // Only handle HID channels – ignore anything else.
        guard channel.psm == NintendoSwitchBluetoothManager.controlPsm ||
              channel.psm == NintendoSwitchBluetoothManager.interruptPsm else {
            appendDiagnostic("   Ignoring non-HID PSM \(channel.psm).")
            return
        }

        // Register ourselves as the delegate so l2capChannelOpenComplete fires.
        channel.setDelegate(self)

        DispatchQueue.main.async {
            self.pairingStatusMessage = "⏳ Switch が PSM \(psmName) を開きました。接続中…"
            self.setConnectStage("HID channel opening: \(psmName)")
        }
    }

    func l2capChannelData(_ l2capChannel: IOBluetoothL2CAPChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        if l2capChannel.psm == Self.interruptPsm {
            let data: Bytes = dataPointer.readAsArray(dataLength)

            controllerProtocol?.reportReceived(data)
        } else {
            fatalError("Received data from non-interrupt channel.")
        }
    }

    func l2capChannelOpenComplete(_ l2capChannel: IOBluetoothL2CAPChannel!, status error: IOReturn) {
        guard error == kIOReturnSuccess else {
            appendDiagnostic("❌ l2capChannelOpenComplete failed psm=\(l2capChannel.psm) error=\(formatIOReturn(error))")
            return
        }

        switch l2capChannel.psm {
        case NintendoSwitchBluetoothManager.controlPsm:
            appendDiagnostic("✅ Control PSM channel connected (psm=\(l2capChannel.psm)).")
            controlChannel = l2capChannel

        case NintendoSwitchBluetoothManager.interruptPsm:
            appendDiagnostic("✅ Interrupt PSM channel connected (psm=\(l2capChannel.psm)).")
            interruptChannel = l2capChannel
            let resolvedHostAddress = hostAddress ?? resolveHostAddressViaIOBluetooth()
            hostAddress = resolvedHostAddress
            guard let resolvedHostAddress else {
                logger.error("hostAddress is nil, cannot create ControllerProtocol.")
                pairingStatusMessage = "Bluetooth host address is unavailable. Restart app and Bluetooth."
                appendDiagnostic("ControllerProtocol init failed: hostAddress is nil.")
                return
            }
            controllerProtocol = ControllerProtocol(spiFlash: FlashMemory.factoryDefault, hostAddress: resolvedHostAddress, delegate: self, transport: l2capChannel)
            nintendoSwitch = l2capChannel.device
            deviceAddress = normalizeAddress(l2capChannel.device.addressString)
            DispatchQueue.global(qos: .background).async {
                self.controllerProtocol!.readyToAcceptInput.wait()
                self.stopDiscoverabilityPolling()
                self.restoreOriginalName()
                DispatchQueue.main.async {
                    self.readyForInput = true
                    self.waitingForIncomingConnection = false
                    self.pairingStatusMessage = "✅ Switch と接続しました。コントローラー操作が可能です。"
                    self.appendDiagnostic("Controller is ready for input.")
                    self.setConnectStage("Ready for input")
                }
            }

        default:
            return
        }
    }

    func l2capChannelClosed(_ l2capChannel: IOBluetoothL2CAPChannel!) {
        appendDiagnostic("🔴 L2CAP channel closed. psm=\(l2capChannel.psm)")
        let wasInterruptChannel = (l2capChannel == interruptChannel)
        if l2capChannel == controlChannel {
            controlChannel = nil
        }
        if l2capChannel == interruptChannel {
            interruptChannel = nil
        }
        if l2capChannel == controlChannelOutgoing {
            controlChannelOutgoing = nil
        }
        if l2capChannel == interruptChannelOutgoing {
            interruptChannelOutgoing = nil
        }
        if wasInterruptChannel {
            if controllerProtocol == nil {
                controllerProtocolConnectionLost()
            } else {
                controllerProtocol!.connectionLost()
            }
        }
    }

    func bluetoothHCIEventNotificationMessage(_ controller: IOBluetoothHostController, in _: IOBluetoothHCIEventNotificationMessageRef) {
        let isConnected = controller.powerState == kBluetoothHCIPowerStateON
        if isConnected != connected {
            logger.debug("Detected powerState change: \(self.connected) -> \(isConnected)")
            connected = isConnected
            if connected {
                onBluetoothPoweredOn()
            } else {
                onBluetoothPoweredOff()
            }
        }
    }

    func deviceInquiryStarted(_ sender: IOBluetoothDeviceInquiry) {
        guard sender == deviceInquiry else {
            return
        }
        DispatchQueue.main.async {
            self.discoveryRunning = true
            self.pairingStatusMessage = "Scanning nearby Bluetooth devices..."
        }
        appendDiagnostic("Inquiry callback: started.")
    }

    func deviceInquiryDeviceFound(_ sender: IOBluetoothDeviceInquiry, device: IOBluetoothDevice) {
        guard sender == deviceInquiry else {
            return
        }
        let address = normalizeAddress(device.addressString)
        guard !address.isEmpty else {
            return
        }
        discoveredDevicesByAddress[address] = device
        refreshAddressCandidates(updateStatusMessage: false)
        appendDiagnostic("Inquiry found device \(address) name=\(device.nameOrAddress ?? "Unknown")")
    }

    func deviceInquiryComplete(_ sender: IOBluetoothDeviceInquiry, error: IOReturn, aborted: Bool) {
        guard sender == deviceInquiry else {
            return
        }

        deviceInquiry = nil
        discoveryRunning = false
        refreshAddressCandidates(updateStatusMessage: false)
        let completedWithWarning = (error != kIOReturnSuccess && !aborted)
        let currentScanCount = addressCandidates.filter(\.seenInCurrentScan).count
        appendDiagnostic("Current scan discovered \(currentScanCount) nearby device(s).")
        if completedWithWarning {
            appendDiagnostic("Inquiry complete with warning \(formatIOReturn(error)); candidates=\(addressCandidates.count)")
        }

        guard !addressCandidates.isEmpty else {
            pairingStatusMessage = completedWithWarning
                ? "Scan ended with warning and no candidates. Retry scan in Change Grip/Order."
                : "Scan finished. No candidates found. Keep Switch on Change Grip/Order and scan again."
            return
        }

        if currentScanCount == 0 {
            pairingStatusMessage = "今回のScanで新規デバイスが0件でした。SwitchをMac近くでChange Grip/Order開き直し後、再Scanしてください。"
            appendDiagnostic("No devices discovered in current scan window.")
            appendDiagnostic("Skipping ranked snapshot because it only contains stale known devices, not this scan's discoveries.")
            appendDiagnostic("Inquiry completed. candidates=\(addressCandidates.count)")
            return
        }

        if let bestNintendoCandidate = recommendedSwitchCandidate() {
            pairingStatusMessage = "Scan完了。推奨候補: \(bestNintendoCandidate.displayName) [\(bestNintendoCandidate.address)]。『推奨候補を選択』を押してください。"
            appendDiagnostic("Recommended after scan: \(bestNintendoCandidate.summary) score=\(bestNintendoCandidate.score)")
        } else {
            pairingStatusMessage = completedWithWarning
                ? "Scan完了(警告あり)。Switch候補なし。TV/スマホは無視して、Change Grip/Order画面でSwitch側の初回接続を待ってください。"
                : "Scan完了。Switch候補なし。TV/スマホは無視して、Change Grip/Order画面でSwitch側の初回接続を待ってください。"
            appendDiagnostic("No recommended candidate from current scan.")
        }

        resolveDeviceNames(limit: 10)
        logTopCandidates(limit: 12, reason: "scan-complete")
        appendDiagnostic("Inquiry completed. candidates=\(addressCandidates.count)")
    }

    func remoteNameRequestComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard let device else {
            return
        }
        let address = normalizeAddress(device.addressString)
        DispatchQueue.main.async {
            self.pendingNameRequests.remove(address)
            self.discoveredDevicesByAddress[address] = device
            self.refreshAddressCandidates(updateStatusMessage: false)

            guard status == kIOReturnSuccess else {
                self.appendDiagnostic("remoteNameRequestComplete failed for \(address): \(self.formatIOReturn(status))")
                return
            }
            let resolvedName = device.name ?? device.nameOrAddress
            self.pairingStatusMessage = "Resolved name for \(address): \(resolvedName ?? "Unknown")."
            self.appendDiagnostic("Resolved device name for \(address): \(resolvedName ?? "Unknown")")
        }
    }

    @discardableResult
    func exportDiagnosticsLog() -> String? {
        let text = diagnosticsLogText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            pairingStatusMessage = "No debug log to export yet."
            return nil
        }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let timestamp = formatter.string(from: Date())

        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        let candidateDirs = [
            cwd.appendingPathComponent("logs", isDirectory: true),
            cwd.appendingPathComponent("../../logs", isDirectory: true).standardized,
            URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true).appendingPathComponent("joycontrol-macos-logs", isDirectory: true)
        ]

        for directory in candidateDirs {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let fileURL = directory.appendingPathComponent("debuglog_\(timestamp).log")
                try text.write(to: fileURL, atomically: true, encoding: .utf8)
                let exported = fileURL.path
                pairingStatusMessage = "Saved debug log: \(exported)"
                appendDiagnostic("Saved diagnostics to \(exported)")
                return exported
            } catch {
                appendDiagnostic("Failed to export diagnostics to \(directory.path): \(error.localizedDescription)")
            }
        }

        pairingStatusMessage = "Failed to export debug log. Use Copy Debug Log instead."
        return nil
    }

    private func logTopCandidates(limit: Int, reason: String) {
        let trimmed = addressCandidates.prefix(max(1, limit))
        guard !trimmed.isEmpty else {
            appendDiagnostic("Candidate snapshot (\(reason)): none")
            return
        }
        appendDiagnostic("Candidate snapshot (\(reason)) top=\(trimmed.count)")
        for (idx, candidate) in trimmed.enumerated() {
            appendDiagnostic("#\(idx + 1) \(candidate.summary) score=\(candidate.score)")
        }
    }

    func controlStickPushed(_ button: ControllerButton, _ direction: StickDirection, durationInMs: Double = 100) {
        switch button {
        case .leftStick:
            controllerProtocol?.controllerState.leftStickState.setPosition(direction, durationInMs: durationInMs)

        case .rightStick:
            controllerProtocol?.controllerState.rightStickState.setPosition(direction, durationInMs: durationInMs)

        default:
            fatalError("Only \(ControllerButton.leftStick) and \(ControllerButton.rightStick) are supported.")
        }
    }

    func controllerButtonPushed(buttons: [ControllerButton], durationInMs: Double = 100) {
        guard controllerProtocol != nil else {
            logger.error("controllerProtocol not initialized")
            return
        }
        logger.debug(#function)
        logger.debug("\(String(describing: buttons))")
        buttonPush(controllerProtocol!.controllerState.buttonState, controllerProtocol!, buttons, sec: durationInMs / 1_000)
    }

    func performQuickAction(quickAction: ControllerQuickAction) {
        logger.info("Performing Quick Action: \(quickAction.name)...")
        DispatchQueue.global(qos: .background).async { [self] in
            performQuickActionSynchronously(quickAction: quickAction)
        }
    }

    func startQuickActionLoop(quickAction: ControllerQuickAction) {
        stopQuickActionLoop()
        logger.info("Starting Quick Action Loop: \(quickAction.name)...")

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            DispatchQueue.main.async {
                self.macroLoopRunning = true
            }
            while !(self.macroLoopWorkItem?.isCancelled ?? true) {
                self.performQuickActionSynchronously(quickAction: quickAction)
            }
            DispatchQueue.main.async {
                self.macroLoopRunning = false
            }
        }

        macroLoopWorkItem = workItem
        DispatchQueue.global(qos: .background).async(execute: workItem)
    }

    func stopQuickActionLoop() {
        macroLoopWorkItem?.cancel()
        macroLoopWorkItem = nil
        DispatchQueue.main.async {
            self.macroLoopRunning = false
        }
    }

    private func performQuickActionSynchronously(quickAction: ControllerQuickAction) {
        for step in quickAction.steps {
            if macroLoopWorkItem?.isCancelled == true {
                return
            }

            let durationInMs = max(0, step.durationInMs)
            if !step.buttons.isEmpty {
                pushButtonsSynchronously(buttons: step.buttons, durationInMs: durationInMs)
            } else if let stickAndDirection = step.stickAndDirection {
                controlStickPushed(stickAndDirection.0, stickAndDirection.1, durationInMs: Double(durationInMs))
            } else if durationInMs > 0 {
                Thread.sleep(forTimeInterval: Double(durationInMs) / 1_000)
            }
        }
    }

    private func pushButtonsSynchronously(buttons: [ControllerButton], durationInMs: Int) {
        guard let controllerProtocol else {
            logger.error("controllerProtocol not initialized")
            return
        }

        do {
            try buttonPress(controllerProtocol.controllerState.buttonState, controllerProtocol, buttons)
            Thread.sleep(forTimeInterval: Double(durationInMs) / 1_000)
            try buttonRelease(controllerProtocol.controllerState.buttonState, controllerProtocol, buttons)
        } catch {
            logger.error("Failed to execute button step: \(String(describing: error))")
        }
    }

    deinit {
        stopQuickActionLoop()
        stopDeviceDiscovery()
        logger.debug("Removing service record")
        serviceRecord?.remove()
    }
}
