import AppKit
import Darwin
import Foundation
import Network

@MainActor
final class PiBridgeManager: ObservableObject {
    static let shared = PiBridgeManager()

    @Published var host: String = UserDefaults.standard.string(forKey: "piBridgeHost") ?? "raspberrypi.local" {
        didSet { UserDefaults.standard.set(host, forKey: "piBridgeHost") }
    }
    @Published var portText: String = UserDefaults.standard.string(forKey: "piBridgePort") ?? "18864" {
        didSet { UserDefaults.standard.set(portText, forKey: "piBridgePort") }
    }
    @Published var statusMessage: String = "Pi bridge 未確認"
    @Published var connected: Bool = false
    @Published var requestInFlight: Bool = false
    @Published var macroLoopRunning: Bool = false
    @Published var diagnosticsLogText: String = ""
    @Published var currentLoopIteration: Int = 0
    @Published var lastHistoryFilePath: String = ""

    private var diagnosticsLines: [String] = []
    private var macroLoopTask: Task<Void, Never>?
    private var loopCompletionSound: NSSound?
    private let logFileURL: URL
    private let historyDirectoryURL: URL

    private init() {
        logFileURL = Self.defaultLogFileURL()
        historyDirectoryURL = Self.defaultHistoryDirectoryURL()
        loadExistingLog()
    }

    var canSend: Bool {
        validPort != nil && !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var validPort: UInt16? {
        UInt16(portText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func ping() {
        Task {
            await runWithBusyState("Pi bridge を確認中...") {
                let response = try await self.sendRequest(["command": "ping"])
                let connected = (response["connected"] as? Bool) ?? false
                self.connected = connected
                self.statusMessage = connected ? "Pi bridge 接続OK" : "Pi bridge は応答したがコントローラー未接続"
                self.appendDiagnostic("PING -> \(response)")
                self.writeHistory(kind: "ping", payload: [
                    "host": self.host,
                    "port": self.portText,
                    "response": self.sanitizedJSONObject(from: response)
                ])
            }
        }
    }

    func pressButtons(_ buttons: [ControllerButton], durationMs: Int = 100, waitMs: Int = 0, allowBeforeReady: Bool = false) {
        let normalizedButtons = buttons.compactMap(Self.bridgeButtonName(for:))
        guard !normalizedButtons.isEmpty else {
            statusMessage = "未対応のボタンです"
            appendDiagnostic("MANUAL BUTTON ERROR -> unsupported buttons \(buttons.map { $0.rawValue })")
            return
        }

        Task {
            await runWithBusyState("Pi に入力送信中...") {
                let response = try await self.sendRequest([
                    "command": "run_macro",
                    "name": "manual-button",
                    "allow_before_ready": allowBeforeReady,
                    "steps": [[
                        "buttons": normalizedButtons,
                        "duration_ms": max(0, durationMs),
                        "wait_ms": max(0, waitMs)
                    ]]
                ])
                self.connected = (response["connected"] as? Bool) ?? self.connected
                self.statusMessage = "Pi に入力送信完了"
                self.appendDiagnostic("MANUAL BUTTON -> \(response)")
            }
        }
    }

    func sendPairingRegistrationPulse(repeatCount: Int = 3) {
        let count = max(1, repeatCount)
        Task {
            await runWithBusyState("Pi に L+R を送信中...") {
                let steps = Array(repeating: [
                    "buttons": ["L", "R"],
                    "duration_ms": 140,
                    "wait_ms": 140
                ], count: count)
                let response = try await self.sendRequest([
                    "command": "run_macro",
                    "name": "pairing-lr",
                    "allow_before_ready": true,
                    "steps": steps
                ])
                self.connected = (response["connected"] as? Bool) ?? self.connected
                self.statusMessage = "Pi に L+R を送信しました"
                self.appendDiagnostic("PAIRING LR -> \(response)")
            }
        }
    }

    func moveStick(_ button: ControllerButton, direction: StickDirection, durationMs: Int = 100, waitMs: Int = 0) {
        guard let stickName = Self.bridgeStickName(for: button),
              let stickDirection = Self.bridgeStickDirection(for: direction)
        else {
            statusMessage = "未対応のスティック操作です"
            appendDiagnostic("MANUAL STICK ERROR -> button=\(button.rawValue) direction=\(direction.rawValue)")
            return
        }

        Task {
            await runWithBusyState("Pi にスティック入力送信中...") {
                let response = try await self.sendRequest([
                    "command": "run_macro",
                    "name": "manual-stick",
                    "steps": [[
                        "stick": stickName,
                        "direction": stickDirection,
                        "duration_ms": max(0, durationMs),
                        "wait_ms": max(0, waitMs)
                    ]]
                ])
                self.connected = (response["connected"] as? Bool) ?? self.connected
                self.statusMessage = "Pi にスティック入力送信完了"
                self.appendDiagnostic("MANUAL STICK -> \(response)")
            }
        }
    }

    func runMacro(filePath: String) {
        runMacroSequence(filePaths: [filePath], label: URL(fileURLWithPath: filePath).lastPathComponent)
    }

    func runMacroSequence(filePaths: [String], label: String? = nil) {
        Task {
            await runWithBusyState("Pi でマクロ実行中...") {
                var responses: [[String: Any]] = []
                for filePath in filePaths {
                    let response = try await self.sendMacroFile(filePath: filePath)
                    self.connected = (response["connected"] as? Bool) ?? self.connected
                    responses.append(response)
                    self.appendDiagnostic("RUN \(URL(fileURLWithPath: filePath).lastPathComponent) -> \(response)")
                }
                let steps = responses.compactMap { $0["steps_executed"] as? Int }.reduce(0, +)
                let runLabel = label ?? filePaths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: " -> ")
                self.statusMessage = "Pi でマクロ実行完了 (\(steps) ステップ)"
                self.writeHistory(kind: "run", payload: [
                    "label": runLabel,
                    "host": self.host,
                    "port": self.portText,
                    "files": filePaths.map { URL(fileURLWithPath: $0).lastPathComponent },
                    "steps_executed": steps,
                    "responses": self.sanitizedJSONArray(from: responses)
                ])
            }
        }
    }

    func startMacroLoop(filePath: String,
                        loopCount: Int? = nil,
                        maxDuration: TimeInterval? = nil,
                        preflightFilePath: String? = nil,
                        label: String? = nil) {
        stopMacroLoop()
        macroLoopTask = Task {
            macroLoopRunning = true
            currentLoopIteration = 0
            let startedAt = Date()
            let effectiveLoopCount: Int? = {
                guard let loopCount, loopCount > 0 else { return nil }
                return loopCount
            }()
            let effectiveMaxDuration: TimeInterval? = {
                guard let maxDuration, maxDuration > 0 else { return nil }
                return maxDuration
            }()
            let loopLabel = label ?? URL(fileURLWithPath: filePath).lastPathComponent
            statusMessage = "Pi ループ開始: \(loopLabel)"
            appendDiagnostic("LOOP START \(loopLabel)")
            if let preflightFilePath {
                do {
                    let preflightResponse = try await sendMacroFile(filePath: preflightFilePath)
                    connected = (preflightResponse["connected"] as? Bool) ?? connected
                    appendDiagnostic("LOOP PREFLIGHT \(URL(fileURLWithPath: preflightFilePath).lastPathComponent) -> \(preflightResponse)")
                } catch {
                    statusMessage = "Pi 前処理失敗: \(error.localizedDescription)"
                    appendDiagnostic("LOOP PREFLIGHT ERROR -> \(error.localizedDescription)")
                    writeHistory(kind: "loop-preflight-error", payload: [
                        "label": loopLabel,
                        "preflight_file": URL(fileURLWithPath: preflightFilePath).lastPathComponent,
                        "error": error.localizedDescription
                    ])
                    macroLoopRunning = false
                    return
                }
            }

            var stopReason = "stopped"
            var totalSteps = 0
            defer {
                macroLoopRunning = false
                writeHistory(kind: "loop", payload: [
                    "label": loopLabel,
                    "file": URL(fileURLWithPath: filePath).lastPathComponent,
                    "preflight_file": preflightFilePath.map { URL(fileURLWithPath: $0).lastPathComponent } as Any,
                    "iterations": currentLoopIteration,
                    "steps_executed": totalSteps,
                    "stop_reason": stopReason,
                    "host": host,
                    "port": portText,
                    "started_at": Self.isoTimestamp(startedAt),
                    "ended_at": Self.isoTimestamp(Date()),
                    "max_iterations": effectiveLoopCount as Any,
                    "max_duration_seconds": effectiveMaxDuration as Any
                ])
            }

            while !Task.isCancelled {
                if let effectiveLoopCount, currentLoopIteration >= effectiveLoopCount {
                    stopReason = "target-iterations-reached"
                    statusMessage = "Pi ループ完了 (\(currentLoopIteration)/\(effectiveLoopCount))"
                    break
                }
                if let effectiveMaxDuration, Date().timeIntervalSince(startedAt) >= effectiveMaxDuration {
                    stopReason = "max-duration-reached"
                    statusMessage = "Pi ループ停止: 時間上限に到達"
                    break
                }
                do {
                    let response = try await sendMacroFile(filePath: filePath)
                    connected = (response["connected"] as? Bool) ?? connected
                    let steps = (response["steps_executed"] as? Int) ?? 0
                    totalSteps += steps
                    currentLoopIteration += 1
                    statusMessage = "Pi ループ実行中 (\(currentLoopIteration) 周 / \(steps) ステップ)"
                    appendDiagnostic("LOOP TICK #\(currentLoopIteration) -> \(response)")
                } catch {
                    stopReason = "error"
                    statusMessage = "Pi ループ失敗: \(error.localizedDescription)"
                    appendDiagnostic("LOOP ERROR -> \(error.localizedDescription)")
                    break
                }
            }
            if Task.isCancelled {
                stopReason = "cancelled"
            }
            appendDiagnostic("LOOP STOP reason=\(stopReason)")
            playLoopCompletionSoundIfNeeded(
                stopReason: stopReason,
                hadFiniteLoopCount: effectiveLoopCount != nil,
                hadFiniteMaxDuration: effectiveMaxDuration != nil
            )
        }
    }

    func stopMacroLoop() {
        macroLoopTask?.cancel()
        macroLoopTask = nil
        macroLoopRunning = false
        statusMessage = "Pi ループ停止"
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
            statusMessage = "Pi log が空です"
            return false
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let success = pasteboard.setString(text, forType: .string)
        statusMessage = success ? "Pi log をコピーしました" : "Pi log のコピーに失敗しました"
        return success
    }

    @discardableResult
    func exportDiagnosticsLog() -> String? {
        let text = diagnosticsLogText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            statusMessage = "保存する Pi log がありません"
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: logFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: logFileURL, atomically: true, encoding: .utf8)
            statusMessage = "Pi log saved: \(logFileURL.lastPathComponent)"
            return logFileURL.path
        } catch {
            statusMessage = "Pi log 保存失敗: \(error.localizedDescription)"
            return nil
        }
    }

    private func sendMacroFile(filePath: String) async throws -> [String: Any] {
        let trimmed = filePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw PiBridgeError.invalidMacroPath
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: trimmed))
        guard var payload = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PiBridgeError.invalidMacroJson
        }
        payload["command"] = "run_macro"
        return try await sendRequest(payload)
    }

    private func playLoopCompletionSoundIfNeeded(
        stopReason: String,
        hadFiniteLoopCount: Bool,
        hadFiniteMaxDuration: Bool
    ) {
        guard hadFiniteLoopCount || hadFiniteMaxDuration else { return }
        guard stopReason == "target-iterations-reached" || stopReason == "max-duration-reached" else { return }

        let preferredNames = ["Hero", "Glass"]
        for name in preferredNames {
            if let sound = NSSound(named: NSSound.Name(name)) {
                sound.volume = 0.8
                loopCompletionSound = sound
                sound.play()
                appendDiagnostic("LOOP COMPLETE SOUND -> \(name)")
                return
            }
        }
        appendDiagnostic("LOOP COMPLETE SOUND skipped: no matching system sound")
    }

    private func sendRequest(_ payload: [String: Any]) async throws -> [String: Any] {
        do {
            return try await sendRequestDirect(payload)
        } catch {
            appendDiagnostic("DIRECT REQUEST FALLBACK -> \(error.localizedDescription)")
            let response = try await PiRemoteManager.shared.sendBridgePayloadForMacro(payload)
            appendDiagnostic("REMOTE FALLBACK -> \(response)")
            return response
        }
    }

    private func sendRequestDirect(_ payload: [String: Any]) async throws -> [String: Any] {
        let trimmedHost = self.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            throw PiBridgeError.invalidHost
        }
        if !PiHostResolver.isIPAddress(trimmedHost),
           trimmedHost != "localhost",
           !PiHostResolver.canResolve(trimmedHost) {
            throw PiBridgeError.offlineLocalHost(trimmedHost)
        }
        guard let port = validPort, let endpointPort = NWEndpoint.Port(rawValue: port) else {
            throw PiBridgeError.invalidPort
        }
        let data = try JSONSerialization.data(withJSONObject: payload, options: [])
        let resolved = Self.preferredEndpointHost(for: trimmedHost)
        if let note = resolved.resolutionNote {
            appendDiagnostic("HOST RESOLVED -> \(note)")
        }
        appendDiagnostic("CONNECT -> host=\(trimmedHost) resolved=\(resolved.endpointHost) port=\(port)")

        return try await withCheckedThrowingContinuation { continuation in
            let connection = NWConnection(host: NWEndpoint.Host(resolved.endpointHost), port: endpointPort, using: .tcp)
            let lock = NSLock()
            var finished = false
            var responseData = Data()
            var timeoutWork: DispatchWorkItem!
            timeoutWork = DispatchWorkItem {
                finish(.failure(PiBridgeError.connectionTimeout))
            }

            func finish(_ result: Result<[String: Any], Error>) {
                lock.lock()
                defer { lock.unlock() }
                guard !finished else { return }
                finished = true
                timeoutWork.cancel()
                connection.cancel()
                continuation.resume(with: result)
            }

            func receiveNextChunk() {
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { content, _, isComplete, error in
                    if let error {
                        finish(.failure(error))
                        return
                    }
                    if let content, !content.isEmpty {
                        responseData.append(content)
                    }
                    if isComplete {
                        do {
                            guard !responseData.isEmpty else {
                                throw PiBridgeError.emptyResponse
                            }
                            let object = try JSONSerialization.jsonObject(with: responseData, options: [])
                            guard let dict = object as? [String: Any] else {
                                throw PiBridgeError.invalidResponse
                            }
                            finish(.success(dict))
                        } catch {
                            finish(.failure(error))
                        }
                        return
                    }
                    receiveNextChunk()
                }
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    connection.send(content: data, contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { error in
                        if let error {
                            finish(.failure(error))
                            return
                        }
                        receiveNextChunk()
                    })
                case let .failed(error):
                    finish(.failure(error))
                default:
                    break
                }
            }

            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 8, execute: timeoutWork)
            connection.start(queue: .global(qos: .userInitiated))
        }
    }

    private func runWithBusyState(_ status: String, operation: @escaping () async throws -> Void) async {
        var waitedSteps = 0
        while requestInFlight && waitedSteps < 40 {
            try? await Task.sleep(nanoseconds: 125_000_000)
            waitedSteps += 1
        }
        guard !requestInFlight else {
            appendDiagnostic("BUSY SKIP -> \(status)")
            return
        }
        requestInFlight = true
        statusMessage = status
        defer { requestInFlight = false }
        do {
            try await operation()
        } catch {
            connected = false
            statusMessage = error.localizedDescription
            appendDiagnostic("ERROR -> \(error.localizedDescription)")
        }
    }

    private func appendDiagnostic(_ message: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let line = "[\(formatter.string(from: Date()))] \(message)"
        print("[PiBridge] \(line)")
        diagnosticsLines.append(line)
        if diagnosticsLines.count > 500 {
            diagnosticsLines.removeFirst(diagnosticsLines.count - 500)
        }
        diagnosticsLogText = diagnosticsLines.joined(separator: "\n")

        do {
            try FileManager.default.createDirectory(at: logFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = (line + "\n").data(using: .utf8) {
                if FileManager.default.fileExists(atPath: logFileURL.path) {
                    let handle = try FileHandle(forWritingTo: logFileURL)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: data)
                } else {
                    try data.write(to: logFileURL)
                }
            }
        } catch {
            // Intentionally swallow logging errors; UI state is still updated.
        }
    }

    private func loadExistingLog() {
        guard let data = try? Data(contentsOf: logFileURL),
              let text = String(data: data, encoding: .utf8),
              !text.isEmpty
        else {
            return
        }
        diagnosticsLines = text.split(separator: "\n").map(String.init)
        diagnosticsLogText = diagnosticsLines.joined(separator: "\n")
    }

    private static func defaultLogFileURL() -> URL {
        let sourceURL = URL(fileURLWithPath: #filePath)
        let repoRoot = sourceURL.deletingLastPathComponent().deletingLastPathComponent()
        return repoRoot.appendingPathComponent("logs/pi_bridge_client.log")
    }

    private static func defaultHistoryDirectoryURL() -> URL {
        let sourceURL = URL(fileURLWithPath: #filePath)
        let repoRoot = sourceURL.deletingLastPathComponent().deletingLastPathComponent()
        return repoRoot.appendingPathComponent("logs/pi_bridge_history")
    }

    private func writeHistory(kind: String, payload: [String: Any]) {
        do {
            try FileManager.default.createDirectory(at: historyDirectoryURL, withIntermediateDirectories: true)
            let timestamp = Self.historyFileTimestamp(Date())
            let safeKind = kind.replacingOccurrences(of: " ", with: "-")
            let url = historyDirectoryURL.appendingPathComponent("\(timestamp)_\(safeKind).json")
            let sanitized = sanitizedJSONObject(from: payload)
            let data = try JSONSerialization.data(withJSONObject: sanitized, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url)
            lastHistoryFilePath = url.path
            appendDiagnostic("HISTORY -> \(url.lastPathComponent)")
        } catch {
            appendDiagnostic("HISTORY ERROR -> \(error.localizedDescription)")
        }
    }

    private func sanitizedJSONObject(from dictionary: [String: Any]) -> [String: Any] {
        var result: [String: Any] = [:]
        for (key, value) in dictionary {
            if let sanitized = sanitizeJSONValue(value) {
                result[key] = sanitized
            }
        }
        return result
    }

    private func sanitizedJSONArray(from array: [[String: Any]]) -> [[String: Any]] {
        array.map { sanitizedJSONObject(from: $0) }
    }

    private func sanitizeJSONValue(_ value: Any) -> Any? {
        switch value {
        case let value as String:
            return value
        case let value as Int:
            return value
        case let value as Double:
            return value
        case let value as Bool:
            return value
        case let value as [String: Any]:
            return sanitizedJSONObject(from: value)
        case let value as [[String: Any]]:
            return sanitizedJSONArray(from: value)
        case let value as [Any]:
            return value.compactMap { sanitizeJSONValue($0) }
        case Optional<Any>.none:
            return nil
        default:
            return String(describing: value)
        }
    }

    private static func historyFileTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyyMMdd_HHmmss_SSS"
        return formatter.string(from: date)
    }

    private static func isoTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private static func bridgeButtonName(for button: ControllerButton) -> String? {
        switch button {
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .l: return "L"
        case .r: return "R"
        case .zl: return "ZL"
        case .zr: return "ZR"
        case .minus: return "MINUS"
        case .plus: return "PLUS"
        case .home: return "HOME"
        case .capture: return "CAPTURE"
        case .up: return "DPAD_UP"
        case .down: return "DPAD_DOWN"
        case .left: return "DPAD_LEFT"
        case .right: return "DPAD_RIGHT"
        case .leftStick: return "L_STICK"
        case .rightStick: return "R_STICK"
        case .sr, .sl: return nil
        }
    }

    private static func bridgeStickName(for button: ControllerButton) -> String? {
        switch button {
        case .leftStick: return "LEFT"
        case .rightStick: return "RIGHT"
        default: return nil
        }
    }

    private static func bridgeStickDirection(for direction: StickDirection) -> String? {
        switch direction {
        case .top: return "up"
        case .right: return "right"
        case .bottom: return "down"
        case .left: return "left"
        case .topRight: return "up_right"
        case .bottomRight: return "down_right"
        case .bottomLeft: return "down_left"
        case .topLeft: return "up_left"
        case .center: return "center"
        }
    }

    private static func preferredEndpointHost(for host: String) -> PiResolvedHost {
        PiHostResolver.resolveEndpointHost(for: host)
    }
}

enum PiBridgeError: LocalizedError {
    case invalidHost
    case invalidPort
    case invalidMacroPath
    case invalidMacroJson
    case connectionTimeout
    case invalidResponse
    case emptyResponse
    case offlineLocalHost(String)

    var errorDescription: String? {
        switch self {
        case .invalidHost:
            return "Pi host が空です。"
        case .invalidPort:
            return "Pi port が不正です。"
        case .invalidMacroPath:
            return "JSON macro path が空です。"
        case .invalidMacroJson:
            return "JSON macro の内容を読めません。"
        case .connectionTimeout:
            return "Pi bridge への接続がタイムアウトしました。"
        case .invalidResponse:
            return "Pi bridge の応答形式が不正です。"
        case .emptyResponse:
            return "Pi bridge から応答がありません。"
        case let .offlineLocalHost(host):
            return "\(host) を名前解決できません。この Mac を Pi と同じネットワークに接続してから再試行してください。"
        }
    }
}
