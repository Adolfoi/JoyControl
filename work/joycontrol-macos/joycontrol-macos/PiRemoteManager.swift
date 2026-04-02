import AppKit
import Foundation
import Security

enum PiBridgeStartMode: String {
    case pairing
    case reconnect
}

@MainActor
final class PiRemoteManager: ObservableObject {
    static let shared = PiRemoteManager()

    @Published var host: String = UserDefaults.standard.string(forKey: "piRemoteHost") ?? "raspberrypi.local" {
        didSet { UserDefaults.standard.set(host, forKey: "piRemoteHost") }
    }
    @Published var user: String = UserDefaults.standard.string(forKey: "piRemoteUser") ?? "pi" {
        didSet { UserDefaults.standard.set(user, forKey: "piRemoteUser") }
    }
    @Published var switchAddress: String = UserDefaults.standard.string(forKey: "piRemoteSwitchAddress") ?? "EC:C4:0D:EF:B7:8C" {
        didSet { UserDefaults.standard.set(switchAddress, forKey: "piRemoteSwitchAddress") }
    }
    @Published var password: String {
        didSet { Self.passwordStore.save(password, account: passwordAccount) }
    }
    @Published var statusMessage: String = "Pi remote 未確認"
    @Published var bridgeRunning: Bool = false
    @Published var requestInFlight: Bool = false
    @Published var diagnosticsLogText: String = ""
    @Published var lastCommandSummary: String = ""
    @Published var currentMode: PiBridgeStartMode = .reconnect
    @Published var awaitingRegistration: Bool = false
    @Published var waitingForSwitch: Bool = false
    @Published var controllerConnected: Bool = false
    private static let passwordStore = KeychainPasswordStore(service: "joycontrol-macos.pi-remote")
    private let logFileURL: URL
    private var diagnosticsLines: [String] = []
    private var hasAttemptedKeychainLoad = false
    private var pairingRejectedStreak = 0
    private var lastPairingRecoveryAt: Date?
    private var pairingRecoveryTask: Task<Void, Never>?

    private init() {
        password = ""
        logFileURL = Self.defaultLogFileURL()
        loadExistingLog()
    }

    var canConnect: Bool {
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            !user.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var passwordAccount: String {
        "\(user.trimmingCharacters(in: .whitespacesAndNewlines))@\(host.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    func refreshStatus() async -> Bool {
        await runWithBusyState("Pi の状態を確認中...") {
            let output = try await self.runRemoteCommand(self.statusCommand(), timeout: 30)
            self.handleStatusOutput(output)
            self.appendDiagnostic("STATUS -> \(self.summarize(output))")
        }
        return bridgeRunning
    }

    func verifySSHConnection() async -> Bool {
        guard validateNetworkPrerequisites() else { return false }
        if requestInFlight {
            appendDiagnostic("SSH CHECK skipped: request already in flight")
            return false
        }
        var success = false
        await runWithBusyState("Pi への SSH 接続を確認中...") {
            let output = try await self.runRemoteCommand("python3 -c \"import getpass, socket; print('SSH_OK', getpass.getuser(), socket.gethostname())\"", timeout: 20)
            self.appendDiagnostic("SSH CHECK -> \(self.summarize(output))")
            self.maybeCanonicalizeHost(from: output)
            self.statusMessage = "Pi への SSH 接続確認済み"
            self.lastCommandSummary = "ssh ok"
            success = true
        }
        return success
    }

    func startBridgeStack(mode: PiBridgeStartMode, deployScripts: Bool = true) async -> Bool {
        guard validateNetworkPrerequisites() else { return false }
        if requestInFlight {
            appendDiagnostic("START skipped: request already in flight")
            return bridgeRunning
        }
        if mode == .pairing && bridgeRunning && (waitingForSwitch || awaitingRegistration || controllerConnected) {
            currentMode = .pairing
            appendDiagnostic("START skipped: pairing stack already active")
            return true
        }
        if mode == .reconnect && bridgeRunning && controllerConnected {
            currentMode = .reconnect
            appendDiagnostic("START skipped: reconnect stack already active")
            return true
        }

        currentMode = mode
        controllerConnected = false
        awaitingRegistration = false
        if mode == .pairing {
            statusMessage = "Pi ペアリング待機を起動しています..."
            waitingForSwitch = true
        } else {
            statusMessage = "Pi 再接続を開始しています..."
            waitingForSwitch = false
        }

        let sshReady = await verifySSHConnection()
        guard sshReady else { return false }

        if deployScripts {
            // Always sync bridge scripts so backend fixes reach the Pi without asking
            // the user to manually reinstall anything.
            await runWithBusyState("Pi にブリッジスクリプトを同期中...") {
                try await self.deployBridgeScripts()
            }
        }

        let modeLabel = mode == .pairing ? "Pi ペアリング待機を起動中..." : "Pi 再接続 bridge を起動中..."
        await runWithBusyState(modeLabel) {
            let modeValue = mode == .pairing ? "pair" : "reconnect"
            let command = """
            sh -lc 'cd ~/joycontrol && sudo -S -p "__CODEX_SUDO__" MODE=\(modeValue) ./run_macro_bridge_stack.sh \(self.switchAddress.escapedForSingleQuotes)'
            """
            let output = try await self.runRemoteCommand(command, timeout: 120)
            self.appendDiagnostic("START -> \(self.summarize(output))")
            self.lastCommandSummary = mode == .pairing ? "bridge start pairing" : "bridge start reconnect"
            _ = await self.refreshStatus()
        }
        return bridgeRunning
    }

    private func deployBridgeScripts() async throws {
        appendDiagnostic("DEPLOY: syncing bridge scripts to Pi...")

        try await deployRemoteFile(
            remotePath: "~/joycontrol/agent_noinput.py",
            contents: Self.agentNoinputScript,
            executable: true
        )
        try await deployRemoteFile(
            remotePath: "~/joycontrol/run_macro_bridge_stack.sh",
            contents: Self.runMacroBridgeStackScript,
            executable: true
        )
        try await deployRemoteFile(
            remotePath: "~/joycontrol/scripts/headless_macro_bridge.py",
            contents: Self.headlessMacroBridgeScript,
            executable: true
        )
        try await deployRemoteFile(
            remotePath: "~/joycontrol/scripts/macro_bridge_client.py",
            contents: Self.macroBridgeClientScript,
            executable: true
        )
        try await deployRemoteRepoFile(
            localPath: "/Users/adolfoi/Documents/VeryImportant/AppDevelopment/macOSApp/PokeMacro/work/joycontrol/joycontrol/server.py",
            remotePath: "~/joycontrol/joycontrol/server.py"
        )
        try await deployRemoteRepoFile(
            localPath: "/Users/adolfoi/Documents/VeryImportant/AppDevelopment/macOSApp/PokeMacro/work/joycontrol/joycontrol/protocol.py",
            remotePath: "~/joycontrol/joycontrol/protocol.py"
        )
        _ = try await runRemoteCommand("python3 -c \"from pathlib import Path; Path('~/joycontrol/logs').expanduser().mkdir(parents=True, exist_ok=True); print('DEPLOY_LOGS_OK')\"", timeout: 10)

        appendDiagnostic("DEPLOY: bridge scripts deployed successfully")
    }

    private func deployRemoteRepoFile(localPath: String, remotePath: String, executable: Bool = false) async throws {
        let localURL = URL(fileURLWithPath: localPath)
        guard FileManager.default.fileExists(atPath: localURL.path) else {
            appendDiagnostic("DEPLOY FILE SKIP -> \(remotePath) :: local file missing at \(localPath)")
            return
        }

        appendDiagnostic("DEPLOY FILE START -> \(remotePath)")

        let mkdirCommand = """
        python3 -c "from pathlib import Path; p = Path('\(remotePath)').expanduser(); p.parent.mkdir(parents=True, exist_ok=True); print('DEPLOY_DIR_OK', p.parent)"
        """
        _ = try await runRemoteCommandWithTimeoutRetry(
            mkdirCommand,
            initialTimeout: 20,
            retryTimeout: 40,
            label: "mkdir \(remotePath)"
        )

        let uploadOutput = try await uploadFileWithTimeoutRetry(
            localURL: localURL,
            remotePath: remotePath,
            initialTimeout: 60,
            retryTimeout: 120,
            label: "upload \(remotePath)"
        )

        let chmodCommand = executable
            ? "python3 -c \"from pathlib import Path; p = Path('\(remotePath)').expanduser(); p.chmod(0o755); print('DEPLOY_OK', p)\""
            : "python3 -c \"from pathlib import Path; p = Path('\(remotePath)').expanduser(); print('DEPLOY_OK', p)\""
        let chmodOutput = try await runRemoteCommandWithTimeoutRetry(
            chmodCommand,
            initialTimeout: 20,
            retryTimeout: 40,
            label: "chmod \(remotePath)"
        )

        let combinedOutput = [uploadOutput, chmodOutput]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        appendDiagnostic("DEPLOY FILE -> \(remotePath) :: \(summarize(combinedOutput))")
    }

    private func deployRemoteFile(remotePath: String, contents: String, executable: Bool) async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("pokemacro_deploy_\(UUID().uuidString)")
        try contents.write(to: tempURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        appendDiagnostic("DEPLOY FILE START -> \(remotePath)")

        let mkdirCommand = """
        python3 -c "from pathlib import Path; p = Path('\(remotePath)').expanduser(); p.parent.mkdir(parents=True, exist_ok=True); print('DEPLOY_DIR_OK', p.parent)"
        """
        _ = try await runRemoteCommandWithTimeoutRetry(
            mkdirCommand,
            initialTimeout: 20,
            retryTimeout: 40,
            label: "mkdir \(remotePath)"
        )

        let uploadOutput = try await uploadFileWithTimeoutRetry(
            localURL: tempURL,
            remotePath: remotePath,
            initialTimeout: 60,
            retryTimeout: 120,
            label: "upload \(remotePath)"
        )

        let chmodCommand = executable
            ? "python3 -c \"from pathlib import Path; p = Path('\(remotePath)').expanduser(); p.chmod(0o755); print('DEPLOY_OK', p)\""
            : "python3 -c \"from pathlib import Path; p = Path('\(remotePath)').expanduser(); print('DEPLOY_OK', p)\""
        let chmodOutput = try await runRemoteCommandWithTimeoutRetry(
            chmodCommand,
            initialTimeout: 20,
            retryTimeout: 40,
            label: "chmod \(remotePath)"
        )
        let combinedOutput = [uploadOutput, chmodOutput]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
        appendDiagnostic("DEPLOY FILE -> \(remotePath) :: \(summarize(combinedOutput))")
    }

    private func runRemoteCommandWithTimeoutRetry(
        _ command: String,
        initialTimeout: Int,
        retryTimeout: Int,
        label: String? = nil
    ) async throws -> String {
        do {
            return try await runRemoteCommand(command, timeout: initialTimeout)
        } catch let error as PiRemoteError {
            if case let .commandFailed(code, _) = error, code == 124 {
                let descriptor = label ?? commandPreview(command)
                appendDiagnostic("REMOTE timeout (\(initialTimeout)s) [\(descriptor)] -> retrying (\(retryTimeout)s)")
                return try await runRemoteCommand(command, timeout: retryTimeout)
            }
            throw error
        }
    }

    private func uploadFileWithTimeoutRetry(
        localURL: URL,
        remotePath: String,
        initialTimeout: Int,
        retryTimeout: Int,
        label: String? = nil
    ) async throws -> String {
        do {
            return try await uploadFile(localURL: localURL, remotePath: remotePath, timeout: initialTimeout)
        } catch let error as PiRemoteError {
            if case let .commandFailed(code, _) = error, code == 124 {
                let descriptor = label ?? "scp \(remotePath)"
                appendDiagnostic("SCP timeout (\(initialTimeout)s) [\(descriptor)] -> retrying (\(retryTimeout)s)")
                return try await uploadFile(localURL: localURL, remotePath: remotePath, timeout: retryTimeout)
            }
            throw error
        }
    }

    private func uploadFile(localURL: URL, remotePath: String, timeout: Int) async throws -> String {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        loadSavedPasswordFromKeychainIfNeeded()
        let password = self.password
        guard !host.isEmpty else { throw PiRemoteError.invalidHost }
        guard !user.isEmpty else { throw PiRemoteError.invalidUser }
        let resolvedHost = PiHostResolver.resolveEndpointHost(for: host)
        if let note = resolvedHost.resolutionNote {
            appendDiagnostic("HOST RESOLVED -> \(note)")
        }
        appendDiagnostic("SCP CMD (\(timeout)s) -> scp \(localURL.lastPathComponent) -> \(user)@\(resolvedHost.endpointHost):\(remotePath)")

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let outputPipe = Pipe()
                let errorPipe = Pipe()
                let scriptContent = Self.expectScpScript(
                    timeout: timeout,
                    password: password,
                    user: user,
                    host: resolvedHost.endpointHost,
                    localPath: localURL.path,
                    remotePath: remotePath
                )
                let tmpScript = FileManager.default.temporaryDirectory
                    .appendingPathComponent("pokemacro_scp_\(UUID().uuidString).exp")

                do {
                    try scriptContent.write(to: tmpScript, atomically: true, encoding: .utf8)
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                process.executableURL = URL(fileURLWithPath: "/usr/bin/expect")
                process.arguments = [tmpScript.path]
                process.standardOutput = outputPipe
                process.standardError = errorPipe

                do {
                    try process.run()
                } catch {
                    try? FileManager.default.removeItem(at: tmpScript)
                    continuation.resume(throwing: error)
                    return
                }

                process.waitUntilExit()
                try? FileManager.default.removeItem(at: tmpScript)
                let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
                let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: outputData, encoding: .utf8) ?? ""
                let errorOutput = String(data: errorData, encoding: .utf8) ?? ""
                let combined = [output, errorOutput]
                    .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .joined(separator: "\n")

                if process.terminationStatus == 0 {
                    Task { @MainActor in
                        self.appendDiagnostic("SCP OK -> \(self.summarize(combined))")
                    }
                    continuation.resume(returning: combined)
                } else {
                    Task { @MainActor in
                        self.appendDiagnostic("SCP ERR (\(process.terminationStatus)) -> \(self.summarize(combined))")
                    }
                    continuation.resume(throwing: PiRemoteError.commandFailed(code: Int(process.terminationStatus), output: combined))
                }
            }
        }
    }

    // MARK: - Embedded Pi Scripts

    nonisolated private static var agentNoinputScript: String {
        """
        #!/usr/bin/env python3
        import dbus
        import dbus.service
        import dbus.mainloop.glib
        import os
        from gi.repository import GLib

        AGENT_PATH = "/joycontrol/agent"
        AGENT_CAPABILITY = os.environ.get("AGENT_CAPABILITY", "DisplayYesNo")

        class Agent(dbus.service.Object):
            @dbus.service.method("org.bluez.Agent1", in_signature="", out_signature="")
            def Release(self):
                print("Agent.Release", flush=True)

            @dbus.service.method("org.bluez.Agent1", in_signature="o", out_signature="s")
            def RequestPinCode(self, device):
                print(f"Agent.RequestPinCode device={device}", flush=True)
                return "0000"

            @dbus.service.method("org.bluez.Agent1", in_signature="o", out_signature="u")
            def RequestPasskey(self, device):
                print(f"Agent.RequestPasskey device={device}", flush=True)
                return dbus.UInt32(0)

            @dbus.service.method("org.bluez.Agent1", in_signature="ouq", out_signature="")
            def DisplayPasskey(self, device, passkey, entered):
                print(f"Agent.DisplayPasskey device={device} passkey={passkey} entered={entered}", flush=True)

            @dbus.service.method("org.bluez.Agent1", in_signature="os", out_signature="")
            def DisplayPinCode(self, device, pincode):
                print(f"Agent.DisplayPinCode device={device} pincode={pincode}", flush=True)

            @dbus.service.method("org.bluez.Agent1", in_signature="ou", out_signature="")
            def RequestConfirmation(self, device, passkey):
                print(f"Agent.RequestConfirmation device={device} passkey={passkey} -> accept", flush=True)
                return

            @dbus.service.method("org.bluez.Agent1", in_signature="o", out_signature="")
            def RequestAuthorization(self, device):
                print(f"Agent.RequestAuthorization device={device} -> accept", flush=True)
                return

            @dbus.service.method("org.bluez.Agent1", in_signature="os", out_signature="")
            def AuthorizeService(self, device, uuid):
                print(f"Agent.AuthorizeService device={device} uuid={uuid} -> accept", flush=True)
                return

            @dbus.service.method("org.bluez.Agent1", in_signature="", out_signature="")
            def Cancel(self):
                print("Agent.Cancel", flush=True)

        def main():
            dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
            bus = dbus.SystemBus()
            Agent(bus, AGENT_PATH)
            mgr = dbus.Interface(bus.get_object("org.bluez", "/org/bluez"), "org.bluez.AgentManager1")
            mgr.RegisterAgent(AGENT_PATH, AGENT_CAPABILITY)
            mgr.RequestDefaultAgent(AGENT_PATH)
            print(f"Agent ready ({AGENT_CAPABILITY})", flush=True)
            GLib.MainLoop().run()

        if __name__ == "__main__":
            main()
        """
    }

    nonisolated private static var runMacroBridgeStackScript: String {
        """
        #!/usr/bin/env bash
        set -euo pipefail

        cd "$(dirname "$0")"
        mkdir -p logs

        MODE="${MODE:-reconnect}"
        SWITCH_ADDR="${1:-EC:C4:0D:EF:B7:8C}"
        BRIDGE_HOST="${BRIDGE_HOST:-0.0.0.0}"
        BRIDGE_PORT="${BRIDGE_PORT:-18864}"
        AGENT_CAPABILITY="DisplayYesNo"
        IO_CAPABILITY="1"
        AUTO_REGISTER_LR="0"
        AUTO_RECONNECT_ON_DISCONNECT="0"

        if [ "${EUID}" -ne 0 ]; then
          echo "Run this script with sudo."
          exit 1
        fi

        systemctl stop bluetooth || true
        pkill -9 -x bluetoothd || true
        pkill -9 -f agent_noinput.py || true
        pkill -9 -f headless_macro_bridge.py || true
        sleep 1

        rfkill unblock bluetooth || true
        nohup /usr/sbin/bluetoothd --compat --noplugin=input,hostname -n -d > logs/bluetoothd.log 2>&1 &
        sleep 3

        hciconfig hci0 up || true
        hciconfig hci0 piscan || true
        btmgmt --index 0 le off || true
        btmgmt --index 0 sc off || true
        btmgmt --index 0 ssp on || true
        btmgmt --index 0 io-cap "$IO_CAPABILITY" || true
        btmgmt --index 0 connectable on || true
        btmgmt --index 0 bondable on || true
        btmgmt --index 0 discov on || true
        hciconfig hci0 name "Pro Controller" || true
        hciconfig hci0 class 0x002508 || true

        if [ "$MODE" = "reconnect" ]; then
          AGENT_CAPABILITY="NoInputNoOutput"
          IO_CAPABILITY="3"
          btmgmt --index 0 io-cap "$IO_CAPABILITY" || true
          # Check whether we have a stored Bluetooth link key for the Switch.
          # Without one (e.g. after an OS reinstall) the Switch will drop the
          # connection immediately.  Fall back to pairing mode automatically.
          LOCAL_MAC=$(hciconfig hci0 2>/dev/null | awk '/BD Address/{print $3}' | tr '[:lower:]' '[:upper:]' | head -1)
          LINK_KEY_INFO="/var/lib/bluetooth/${LOCAL_MAC}/${SWITCH_ADDR}/info"
          echo "Checking for link key: $LINK_KEY_INFO"
          if [ -n "$LOCAL_MAC" ] && [ -f "$LINK_KEY_INFO" ] && grep -q "^Key=" "$LINK_KEY_INFO" 2>/dev/null; then
            bluetoothctl trust "$SWITCH_ADDR" || true
            echo "Reconnect mode: stored link key found – connecting as controller."
          else
            echo "WARNING: No Bluetooth link key found for $SWITCH_ADDR"
            echo "Falling back to PAIRING mode – please open Change Grip/Order on Switch."
            MODE="pair"
            AUTO_REGISTER_LR="1"
            bluetoothctl remove "$SWITCH_ADDR" 2>/dev/null || true
          fi
        else
          AGENT_CAPABILITY="DisplayYesNo"
          IO_CAPABILITY="1"
          btmgmt --index 0 io-cap "$IO_CAPABILITY" || true
          AUTO_REGISTER_LR="0"
          bluetoothctl remove "$SWITCH_ADDR" || true
          AUTO_RECONNECT_ON_DISCONNECT="1"
        fi

        nohup env AGENT_CAPABILITY="$AGENT_CAPABILITY" python3 agent_noinput.py > logs/agent.log 2>&1 &
        sleep 1

        BRIDGE_ARGS=(python3 scripts/headless_macro_bridge.py --bind-host "$BRIDGE_HOST" --port "$BRIDGE_PORT")
        if [ "$MODE" = "reconnect" ]; then
          BRIDGE_ARGS+=(--reconnect-bt-addr "$SWITCH_ADDR")
        fi

        nohup env \
          PYTHONPATH="$PWD" \
          PATH="$PATH" \
          JOYCONTROL_AUTO_REGISTER_LR="$AUTO_REGISTER_LR" \
          AUTO_RECONNECT_ON_DISCONNECT="$AUTO_RECONNECT_ON_DISCONNECT" \
          PAIR_SWITCH_ADDR="$SWITCH_ADDR" \
          "${BRIDGE_ARGS[@]}" > logs/controller.log 2>&1 &
        sleep 3

        echo "=== macro bridge started ==="
        echo "MODE=$MODE"
        echo "SWITCH_ADDR=$SWITCH_ADDR"
        echo "BRIDGE_HOST=$BRIDGE_HOST"
        echo "BRIDGE_PORT=$BRIDGE_PORT"
        ps -ef | grep -E "bluetoothd|agent_noinput.py|headless_macro_bridge.py" | grep -v grep || true
        echo "=== controller.log ==="
        tail -n 120 logs/controller.log || true
        """
    }

    nonisolated private static var headlessMacroBridgeScript: String {
        """
        #!/usr/bin/env python3
        import argparse
        import asyncio
        import json
        import logging
        import os
        import signal
        import subprocess
        from typing import Any, Dict, Iterable, List, Optional

        from joycontrol import logging_default as log
        from joycontrol.controller import Controller
        from joycontrol.controller_state import button_press, button_release
        from joycontrol.memory import FlashMemory
        from joycontrol.protocol import controller_protocol_factory
        from joycontrol.report import InputReport
        from joycontrol.server import create_hid_server

        LOGGER = logging.getLogger(__name__)

        BUTTON_ALIASES = {
            "A": "a", "B": "b", "X": "x", "Y": "y",
            "L": "l", "R": "r", "ZL": "zl", "ZR": "zr",
            "HOME": "home", "PLUS": "plus", "MINUS": "minus", "CAPTURE": "capture",
            "DPAD_UP": "up", "DPAD_DOWN": "down", "DPAD_LEFT": "left", "DPAD_RIGHT": "right",
            "UP": "up", "DOWN": "down", "LEFT": "left", "RIGHT": "right",
            "L_STICK": "l_stick", "R_STICK": "r_stick",
        }

        STICK_TARGETS = {
            "LEFT": "l_stick_state",
            "RIGHT": "r_stick_state",
        }

        def normalize_button(name):
            key = str(name).strip().replace("-", "_").replace(" ", "_").upper()
            if not key:
                raise ValueError("Empty button name.")
            return BUTTON_ALIASES.get(key, key.lower())

        def extract_buttons(step):
            raw = step.get("buttons")
            if raw is None and "button" in step:
                raw = [step["button"]]
            elif isinstance(raw, str):
                raw = [raw]
            elif raw is None:
                raw = []
            return [normalize_button(b) for b in raw]


        class MacroBridge:
            def __init__(
                self,
                bind_host,
                port,
                reconnect_bt_addr=None,
                pair_switch_addr=None,
                auto_reconnect_on_disconnect=False,
            ):
                self.bind_host = bind_host
                self.port = port
                self.reconnect_bt_addr = reconnect_bt_addr
                self.pair_switch_addr = pair_switch_addr
                self.auto_reconnect_on_disconnect = auto_reconnect_on_disconnect
                self.stop_event = asyncio.Event()
                self.connected_event = asyncio.Event()
                self.execution_lock = asyncio.Lock()
                self.transport = None
                self.protocol = None
                self.controller_state = None
                self.server = None
                self._reconnect_handoff_started = False

            async def _send_pre_ready_buttons(self, buttons, duration_ms=80):
                if self.protocol is None or self.controller_state is None or self.protocol.transport is None:
                    raise RuntimeError("Controller protocol is not ready.")

                for button in buttons:
                    self.controller_state.button_state.set_button(button, pushed=True)
                press_report = InputReport()
                press_report.set_input_report_id(0x30)
                press_report.set_misc()
                press_report.set_vibrator_input()
                await self.protocol.write(press_report)

                if duration_ms > 0:
                    await asyncio.sleep(duration_ms / 1000)

                for button in buttons:
                    self.controller_state.button_state.set_button(button, pushed=False)
                release_report = InputReport()
                release_report.set_input_report_id(0x30)
                release_report.set_misc()
                release_report.set_vibrator_input()
                await self.protocol.write(release_report)

            async def start(self):
                loop = asyncio.get_running_loop()
                for sig in (signal.SIGINT, signal.SIGTERM):
                    try:
                        loop.add_signal_handler(sig, self.stop_event.set)
                    except NotImplementedError:
                        pass
                self.server = await asyncio.start_server(self._handle_client, self.bind_host, self.port)
                sockets = self.server.sockets or []
                listen_addrs = ", ".join(str(s.getsockname()) for s in sockets)
                LOGGER.info("Macro bridge listening on %s", listen_addrs or f"{self.bind_host}:{self.port}")
                controller_task = asyncio.create_task(self._run_controller())
                async with self.server:
                    await self.stop_event.wait()
                controller_task.cancel()
                try:
                    await controller_task
                except asyncio.CancelledError:
                    pass
                if self.transport is not None:
                    await self.transport.close()

            async def _run_controller(self):
                factory = controller_protocol_factory(Controller.PRO_CONTROLLER, spi_flash=FlashMemory())
                transport, protocol = await create_hid_server(factory, device_id=0, reconnect_bt_addr=self.reconnect_bt_addr)
                self.transport = transport
                self.protocol = protocol
                self.controller_state = protocol.get_controller_state()
                await self.controller_state.connect()
                self.connected_event.set()
                LOGGER.info("Macro bridge controller connected and ready.")
                while not self.stop_event.is_set() and self.protocol.transport is not None:
                    await asyncio.sleep(1)
                self.connected_event.clear()
                self.transport = None
                LOGGER.info("Macro bridge controller disconnected.")
                await self._maybe_handoff_to_reconnect()

            async def _maybe_handoff_to_reconnect(self):
                if self._reconnect_handoff_started:
                    return
                if self.reconnect_bt_addr is not None:
                    return
                if not self.auto_reconnect_on_disconnect:
                    return
                if not self.pair_switch_addr:
                    return

                self._reconnect_handoff_started = True
                LOGGER.info("Pair session ended; handing off to reconnect mode for %s", self.pair_switch_addr)
                cmd = (
                    "cd ~/joycontrol && "
                    f"bluetoothctl trust {self.pair_switch_addr} >/dev/null 2>&1 || true; "
                    f"MODE=reconnect ./run_macro_bridge_stack.sh {self.pair_switch_addr} "
                    "> logs/reconnect_handoff.log 2>&1"
                )
                subprocess.Popen(
                    ["/bin/sh", "-lc", cmd],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                self.stop_event.set()

            async def _handle_client(self, reader, writer):
                peer = writer.get_extra_info("peername")
                try:
                    raw_data = await reader.read()
                    if not raw_data:
                        return
                    request = json.loads(raw_data.decode("utf-8"))
                    response = await self._handle_request(request)
                except Exception as exc:
                    LOGGER.exception("Failed to handle macro request from %s", peer)
                    response = {"ok": False, "error": str(exc)}
                writer.write((json.dumps(response, ensure_ascii=False) + "\\n").encode("utf-8"))
                await writer.drain()
                writer.close()
                await writer.wait_closed()

            async def _handle_request(self, request):
                command = str(request.get("command", "run_macro"))
                is_connected = self.connected_event.is_set() and self.protocol is not None and self.protocol.transport is not None
                if command == "ping":
                    return {"ok": True, "connected": is_connected, "reconnect_bt_addr": self.reconnect_bt_addr}
                if command != "run_macro":
                    raise ValueError(f"Unsupported command: {command}")
                allow_before_ready = bool(request.get("allow_before_ready"))
                if not allow_before_ready:
                    await self.connected_event.wait()
                elif self.controller_state is None:
                    raise ValueError("Controller transport is not ready yet.")
                steps = request.get("steps")
                if steps is None and isinstance(request.get("macro"), dict):
                    steps = request["macro"].get("steps")
                if not isinstance(steps, list):
                    raise ValueError("Request must include a steps array.")
                async with self.execution_lock:
                    steps_executed = await self._run_steps(steps)
                return {"ok": True, "connected": self.connected_event.is_set() and self.protocol is not None and self.protocol.transport is not None, "steps_executed": steps_executed, "name": request.get("name")}

            async def _run_steps(self, steps):
                executed = 0
                for step_index, step in enumerate(steps, start=1):
                    if not isinstance(step, dict):
                        raise ValueError(f"Step {step_index} must be an object.")
                    repeat = int(step.get("repeat", 1))
                    if repeat < 1:
                        continue
                    for _ in range(repeat):
                        await self._run_step(step, step_index)
                        executed += 1
                return executed

            async def _run_step(self, step, step_index):
                duration_ms = max(0, int(step.get("duration_ms", 100)))
                wait_ms = max(0, int(step.get("wait_ms", 0)))
                if "stick" in step:
                    await self._run_stick_step(step, duration_ms, wait_ms, step_index)
                    return
                buttons = extract_buttons(step)
                if buttons:
                    if not self.connected_event.is_set():
                        await self._send_pre_ready_buttons(buttons, duration_ms=duration_ms)
                        if wait_ms > 0:
                            await asyncio.sleep(wait_ms / 1000)
                        return
                    await button_press(self.controller_state, *buttons)
                    if duration_ms > 0:
                        await asyncio.sleep(duration_ms / 1000)
                    await button_release(self.controller_state, *buttons)
                elif duration_ms > 0:
                    await asyncio.sleep(duration_ms / 1000)
                if wait_ms > 0:
                    await asyncio.sleep(wait_ms / 1000)

            async def _run_stick_step(self, step, duration_ms, wait_ms, step_index):
                stick_name = str(step.get("stick", "")).strip().upper()
                direction = str(step.get("direction", "")).strip().lower()

                if stick_name not in STICK_TARGETS:
                    raise ValueError(f"Step {step_index} has unsupported stick target: {stick_name}")
                if direction not in {"up", "down", "left", "right", "up_left", "up_right", "down_left", "down_right", "center"}:
                    raise ValueError(f"Step {step_index} has unsupported stick direction: {direction}")

                stick_state = getattr(self.controller_state, STICK_TARGETS[stick_name], None)
                if stick_state is None:
                    raise ValueError(f"Stick state {stick_name} is unavailable.")

                if direction == "center":
                    stick_state.set_center()
                else:
                    if "up" in direction:
                        stick_state.set_up()
                    if "down" in direction:
                        stick_state.set_down()
                    if "left" in direction:
                        stick_state.set_left()
                    if "right" in direction:
                        stick_state.set_right()
                await self.controller_state.send()
                if duration_ms > 0:
                    await asyncio.sleep(duration_ms / 1000)
                stick_state.set_center()
                await self.controller_state.send()

                if wait_ms > 0:
                    await asyncio.sleep(wait_ms / 1000)


        async def async_main():
            parser = argparse.ArgumentParser(description="Headless joycontrol bridge server.")
            parser.add_argument("--bind-host", default="0.0.0.0")
            parser.add_argument("--port", type=int, default=18864)
            parser.add_argument("--reconnect-bt-addr", default=None)
            args = parser.parse_args()
            bridge = MacroBridge(
                bind_host=args.bind_host,
                port=args.port,
                reconnect_bt_addr=args.reconnect_bt_addr,
                pair_switch_addr=os.environ.get("PAIR_SWITCH_ADDR"),
                auto_reconnect_on_disconnect=os.environ.get("AUTO_RECONNECT_ON_DISCONNECT", "0") == "1",
            )
            await bridge.start()

        def main():
            log.configure()
            asyncio.run(async_main())

        if __name__ == "__main__":
            main()
        """
    }

    nonisolated private static var macroBridgeClientScript: String {
        """
        #!/usr/bin/env python3
        import argparse, base64, json, socket, time
        from pathlib import Path

        def send_request(host, port, payload, retry_seconds=0.0, response_timeout_seconds=25.0):
            deadline = time.time() + max(0.0, float(retry_seconds))
            last_error = None
            while True:
                try:
                    with socket.create_connection((host, port), timeout=10) as sock:
                        sock.settimeout(max(1.0, float(response_timeout_seconds)))
                        sock.sendall(json.dumps(payload, ensure_ascii=False).encode("utf-8"))
                        sock.shutdown(socket.SHUT_WR)
                        response = sock.recv(1024 * 1024)
                    if not response:
                        raise RuntimeError("Bridge server returned no response.")
                    return json.loads(response.decode("utf-8"))
                except (ConnectionRefusedError, TimeoutError, OSError) as exc:
                    last_error = exc
                    if time.time() >= deadline:
                        raise
                    time.sleep(0.25)

        def main():
            parser = argparse.ArgumentParser()
            parser.add_argument("--host", default="127.0.0.1")
            parser.add_argument("--port", type=int, default=18864)
            parser.add_argument("--file", type=Path)
            parser.add_argument("--payload-base64")
            parser.add_argument("--ping", action="store_true")
            parser.add_argument("--retry-seconds", type=float, default=0.0)
            parser.add_argument("--response-timeout-seconds", type=float, default=25.0)
            args = parser.parse_args()
            if args.ping:
                response = send_request(
                    args.host,
                    args.port,
                    {"command": "ping"},
                    retry_seconds=args.retry_seconds,
                    response_timeout_seconds=args.response_timeout_seconds,
                )
            else:
                if args.payload_base64:
                    payload = json.loads(base64.b64decode(args.payload_base64).decode("utf-8"))
                else:
                    if args.file is None:
                        raise SystemExit("--file required unless --ping or --payload-base64 is used.")
                    payload = json.loads(args.file.read_text(encoding="utf-8"))
                payload["command"] = "run_macro"
                response = send_request(
                    args.host,
                    args.port,
                    payload,
                    retry_seconds=args.retry_seconds,
                    response_timeout_seconds=args.response_timeout_seconds,
                )
            print(json.dumps(response, ensure_ascii=False, indent=2))

        if __name__ == "__main__":
            main()
        """
    }

    func stopBridgeStack() async -> Bool {
        await runWithBusyState("Pi bridge を停止中...") {
            let command = """
            sh -lc 'sudo -S -p "__CODEX_SUDO__" pkill -9 -f headless_macro_bridge.py || true; \
            sudo -S -p "__CODEX_SUDO__" pkill -9 -f run_macro_bridge_stack.sh || true; \
            sudo -S -p "__CODEX_SUDO__" pkill -9 -f agent_noinput.py || true; \
            sudo -S -p "__CODEX_SUDO__" pkill -9 -x bluetoothd || true; \
            echo "__STOP_DONE__"'
            """
            let output = try await self.runRemoteCommand(command, timeout: 60)
            self.bridgeRunning = false
            self.statusMessage = "Pi bridge を停止しました"
            self.lastCommandSummary = "bridge stop"
            self.appendDiagnostic("STOP -> \(self.summarize(output))")
        }
        return !bridgeRunning
    }

    func fetchRecentLogs() async -> String {
        var captured = ""
        await runWithBusyState("Pi のログを取得中...") {
            let command = """
            sh -lc 'cd ~/joycontrol && \
            echo "__PI_CONTROLLER_LOG__"; tail -n 40 logs/controller.log 2>/dev/null || true; \
            echo "__PI_AGENT_LOG__"; tail -n 20 logs/agent.log 2>/dev/null || true; \
            echo "__PI_BRIDGE_PING__"; python3 scripts/macro_bridge_client.py --host 127.0.0.1 --port 18864 --ping 2>/dev/null || true'
            """
            let output = try await self.runRemoteCommand(command, timeout: 40)
            captured = output
            self.appendDiagnostic("LOGS -> \(self.summarize(output))")
            self.statusMessage = "Pi ログ取得完了"
            self.lastCommandSummary = "logs fetched"
        }
        return captured
    }

    func sendPairingRegistrationPulse(repeatCount: Int = 3) async -> Bool {
        let count = max(1, repeatCount)
        if !(await waitForRemoteIdle()) {
            appendDiagnostic("PAIRING LR skipped: remote stayed busy")
            return false
        }
        if !awaitingRegistration {
            if waitingForSwitch {
                statusMessage = "まだ Switch から接続されていません。Switch で Change Grip/Order を開いてください。"
                appendDiagnostic("PAIRING LR skipped: waiting for switch connection")
            } else if controllerConnected {
                statusMessage = "すでに Pi と Switch は接続済みです"
                appendDiagnostic("PAIRING LR skipped: controller already connected")
            } else {
                statusMessage = "まだ L+R を送れる段階ではありません"
                appendDiagnostic("PAIRING LR skipped: bridge not awaiting registration")
            }
            return false
        }
        var success = false
        await runWithBusyState("Pi から L+R を送信中...") {
            let steps = (0..<count).map { _ in
                ["buttons": ["L", "R"], "duration_ms": 140, "wait_ms": 140]
            }
            let payload: [String: Any] = [
                "command": "run_macro",
                "name": "pairing-lr",
                "allow_before_ready": true,
                "steps": steps
            ]
            let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [])
            let encodedPayload = payloadData.base64EncodedString()
            let command = """
            sh -lc 'cd ~/joycontrol && python3 -c "import base64, socket; payload = base64.b64decode(\\"\(encodedPayload)\\"); s = socket.create_connection((\\"127.0.0.1\\", 18864), 10); s.sendall(payload); s.shutdown(socket.SHUT_WR); print(s.recv(1048576).decode(\\"utf-8\\"))"'
            """
            let output = try await self.runRemoteCommand(command, timeout: 30)
            self.appendDiagnostic("PAIRING LR -> \(self.summarize(output))")
            self.statusMessage = "Pi から L+R を送信しました"
            self.lastCommandSummary = "pairing l+r"
            success = true
        }
        return success
    }

    func sendPairingConfirmButton() async -> Bool {
        appendDiagnostic("PAIRING A requested")
        if !(await waitForRemoteIdle()) {
            appendDiagnostic("PAIRING A skipped: remote stayed busy")
            return false
        }
        guard bridgeRunning else {
            statusMessage = "Pi bridge が起動していません"
            appendDiagnostic("PAIRING A skipped: bridge not running")
            return false
        }
        if controllerConnected {
            statusMessage = "すでに Pi と Switch は接続済みです"
            appendDiagnostic("PAIRING A skipped: controller already connected")
            return false
        }
        var success = false
        await runWithBusyState("Pi から A を送信中...") {
            let payload: [String: Any] = [
                "command": "run_macro",
                "name": "pairing-a",
                "allow_before_ready": true,
                "steps": [[
                    "buttons": ["A"],
                    "duration_ms": 120,
                    "wait_ms": 0
                ]]
            ]
            let output = try await self.runBridgePayload(payload, timeout: 30, retrySeconds: 8)
            self.appendDiagnostic("PAIRING A -> \(self.summarize(output))")
            self.statusMessage = "Pi から A を送信しました。接続切替を確認しています..."
            self.lastCommandSummary = "pairing a"
            success = true
        }
        if success {
            Task { @MainActor in
                await self.followUpAfterPairingConfirm()
            }
        }
        return success
    }

    func sendManualButtons(
        _ buttons: [ControllerButton],
        durationMs: Int = 100,
        waitMs: Int = 0,
        allowBeforeReady: Bool = false
    ) async -> Bool {
        let normalizedButtons = buttons.compactMap(Self.bridgeButtonName(for:))
        guard !normalizedButtons.isEmpty else {
            statusMessage = "未対応のボタンです"
            appendDiagnostic("MANUAL BUTTON skipped: unsupported buttons \(buttons.map { $0.rawValue })")
            return false
        }
        if !(await waitForRemoteIdle()) {
            appendDiagnostic("MANUAL BUTTON skipped: remote stayed busy")
            return false
        }
        if !bridgeRunning {
            appendDiagnostic("MANUAL BUTTON -> bridge not running, attempting reconnect recovery")
            if !(await ensureBridgeReady(mode: .reconnect)) {
                statusMessage = "Pi bridge が起動していません"
                appendDiagnostic("MANUAL BUTTON skipped: bridge recovery failed")
                return false
            }
        }
        let payload: [String: Any] = [
            "command": "run_macro",
            "name": "manual-button",
            "allow_before_ready": allowBeforeReady,
            "steps": [[
                "buttons": normalizedButtons,
                "duration_ms": max(0, durationMs),
                "wait_ms": max(0, waitMs)
            ]]
        ]
        do {
            let output = try await performBusyOperation("Pi に入力送信中...") {
                try await self.runBridgePayload(payload, timeout: 30, retrySeconds: 8)
            }
            self.appendDiagnostic("MANUAL BUTTON -> \(self.summarize(output))")
            self.statusMessage = "Pi に入力送信完了"
            self.lastCommandSummary = "manual button"
            return true
        } catch {
            guard isBridgeConnectionRefused(error) else {
                return false
            }
            appendDiagnostic("MANUAL BUTTON recovery -> bridge connection refused")
            guard await recoverReconnectBridgeAfterInputFailure() else {
                return false
            }
            do {
                let output = try await performBusyOperation("Pi に入力再送中...") {
                    try await self.runBridgePayload(payload, timeout: 30, retrySeconds: 8)
                }
                self.appendDiagnostic("MANUAL BUTTON RETRY -> \(self.summarize(output))")
                self.statusMessage = "Pi に入力再送完了"
                self.lastCommandSummary = "manual button retry"
                return true
            } catch {
                return false
            }
        }
    }

    func sendManualStick(
        _ button: ControllerButton,
        direction: StickDirection,
        durationMs: Int = 100,
        waitMs: Int = 0
    ) async -> Bool {
        guard let stickName = Self.bridgeStickName(for: button),
              let stickDirection = Self.bridgeStickDirection(for: direction)
        else {
            statusMessage = "未対応のスティック操作です"
            appendDiagnostic("MANUAL STICK skipped: unsupported button=\(button.rawValue) direction=\(direction.rawValue)")
            return false
        }
        if !(await waitForRemoteIdle()) {
            appendDiagnostic("MANUAL STICK skipped: remote stayed busy")
            return false
        }
        if !bridgeRunning {
            appendDiagnostic("MANUAL STICK -> bridge not running, attempting reconnect recovery")
            if !(await ensureBridgeReady(mode: .reconnect)) {
                statusMessage = "Pi bridge が起動していません"
                appendDiagnostic("MANUAL STICK skipped: bridge recovery failed")
                return false
            }
        }
        let payload: [String: Any] = [
            "command": "run_macro",
            "name": "manual-stick",
            "steps": [[
                "stick": stickName,
                "direction": stickDirection,
                "duration_ms": max(0, durationMs),
                "wait_ms": max(0, waitMs)
            ]]
        ]
        do {
            let output = try await performBusyOperation("Pi にスティック入力送信中...") {
                try await self.runBridgePayload(payload, timeout: 30, retrySeconds: 8)
            }
            self.appendDiagnostic("MANUAL STICK -> \(self.summarize(output))")
            self.statusMessage = "Pi にスティック入力送信完了"
            self.lastCommandSummary = "manual stick"
            return true
        } catch {
            guard isBridgeConnectionRefused(error) else {
                return false
            }
            appendDiagnostic("MANUAL STICK recovery -> bridge connection refused")
            guard await recoverReconnectBridgeAfterInputFailure() else {
                return false
            }
            do {
                let output = try await performBusyOperation("Pi にスティック再送中...") {
                    try await self.runBridgePayload(payload, timeout: 30, retrySeconds: 8)
                }
                self.appendDiagnostic("MANUAL STICK RETRY -> \(self.summarize(output))")
                self.statusMessage = "Pi にスティック再送完了"
                self.lastCommandSummary = "manual stick retry"
                return true
            } catch {
                return false
            }
        }
    }

    private func waitForRemoteIdle(timeoutSeconds: Double = 2.0) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while requestInFlight && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return !requestInFlight
    }

    private func runBridgePayload(_ payload: [String: Any], timeout: Int, retrySeconds: Double = 0) async throws -> String {
        let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [])
        let encodedPayload = payloadData.base64EncodedString()
        let responseTimeout = max(25, timeout - 5)
        let primaryCommand = """
        sh -lc 'cd ~/joycontrol && python3 scripts/macro_bridge_client.py --host 127.0.0.1 --port 18864 --payload-base64 "\(encodedPayload)" --retry-seconds \(String(format: "%.1f", retrySeconds)) --response-timeout-seconds \(responseTimeout)'
        """

        do {
            return try await runRemoteCommand(primaryCommand, timeout: timeout)
        } catch {
            let errorText = error.localizedDescription
            guard errorText.contains("unrecognized arguments: --response-timeout-seconds") else {
                throw error
            }

            appendDiagnostic("BRIDGE PAYLOAD fallback -> legacy macro_bridge_client.py detected")
            let legacyScript = """
            import base64
            import json
            import socket
            import time

            payload = json.loads(base64.b64decode("\(encodedPayload)").decode("utf-8"))
            deadline = time.time() + max(0.0, \(String(format: "%.1f", retrySeconds)))
            response_timeout = max(1.0, \(responseTimeout).0)

            while True:
                sock = None
                try:
                    sock = socket.create_connection(("127.0.0.1", 18864), 10)
                    sock.settimeout(response_timeout)
                    sock.sendall(json.dumps(payload, ensure_ascii=False).encode("utf-8"))
                    sock.shutdown(socket.SHUT_WR)
                    response = sock.recv(1048576)
                    print(response.decode("utf-8"))
                    break
                except (ConnectionRefusedError, TimeoutError, OSError):
                    if time.time() >= deadline:
                        raise
                    time.sleep(0.25)
                finally:
                    if sock is not None:
                        try:
                            sock.close()
                        except Exception:
                            pass
            """
            let encodedLegacyScript = Data(legacyScript.utf8).base64EncodedString()
            let inlineLegacyCompatibleCommand = """
            sh -lc 'cd ~/joycontrol && python3 -c "import base64; exec(base64.b64decode(\\"\(encodedLegacyScript)\\").decode(\\"utf-8\\"))"'
            """
            return try await runRemoteCommand(inlineLegacyCompatibleCommand, timeout: timeout)
        }
    }

    func sendBridgePayloadForMacro(_ payload: [String: Any], timeout: Int = 30, retrySeconds: Double = 8) async throws -> [String: Any] {
        if !bridgeRunning {
            guard await ensureBridgeReady(mode: .reconnect) else {
                throw PiRemoteError.commandFailed(code: 1, output: "bridge not running")
            }
        }
        let output = try await performBusyOperation("Pi でマクロ実行中...") {
            try await self.runBridgePayload(payload, timeout: timeout, retrySeconds: retrySeconds)
        }
        return try Self.parseBridgeResponse(output)
    }

    private func performBusyOperation<T>(_ status: String, operation: @escaping () async throws -> T) async throws -> T {
        guard !requestInFlight else { throw PiRemoteError.busy }
        requestInFlight = true
        statusMessage = status
        defer { requestInFlight = false }
        do {
            return try await operation()
        } catch {
            bridgeRunning = false
            statusMessage = error.localizedDescription
            appendDiagnostic("ERROR -> \(error.localizedDescription)")
            throw error
        }
    }

    private static func parseBridgeResponse(_ output: String) throws -> [String: Any] {
        let normalized = output.replacingOccurrences(of: "\r", with: "")
        guard let start = normalized.firstIndex(of: "{"),
              let end = normalized.lastIndex(of: "}") else {
            throw PiRemoteError.commandFailed(code: 1, output: output)
        }
        let jsonText = String(normalized[start...end])
        guard let data = jsonText.data(using: .utf8),
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PiRemoteError.commandFailed(code: 1, output: output)
        }
        return object
    }

    private func isBridgeConnectionRefused(_ error: Error) -> Bool {
        guard case let PiRemoteError.commandFailed(_, output) = error else {
            return false
        }
        return output.contains("ConnectionRefusedError")
            || output.contains("Connection refused")
            || output.contains("Errno 111")
    }

    private func recoverReconnectBridgeAfterInputFailure() async -> Bool {
        appendDiagnostic("INPUT RECOVERY -> refreshing status before reconnect")
        _ = await refreshStatus()
        if bridgeRunning && currentMode == .reconnect && controllerConnected {
            appendDiagnostic("INPUT RECOVERY -> reconnect bridge already back")
            return true
        }
        appendDiagnostic("INPUT RECOVERY -> starting reconnect bridge")
        let started = await startBridgeStack(mode: .reconnect, deployScripts: false)
        if started {
            _ = await refreshStatus()
        }
        return started
    }

    private func followUpAfterPairingConfirm() async {
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        _ = await refreshStatus()
        if controllerConnected && currentMode == .reconnect {
            appendDiagnostic("PAIRING A follow-up -> reconnect already active")
            return
        }
        appendDiagnostic("PAIRING A follow-up -> switching to reconnect bridge")
        _ = await startBridgeStack(mode: .reconnect, deployScripts: false)
        _ = await refreshStatus()
    }

    func ensureBridgeReady(mode: PiBridgeStartMode = .reconnect) async -> Bool {
        guard validateNetworkPrerequisites() else { return false }
        if await refreshStatus() {
            if mode == .pairing {
                return true
            }
            if currentMode == .reconnect && controllerConnected {
                return true
            }
            if currentMode == .reconnect {
                statusMessage = "Pi 再接続待機中です。Switch 側の接続完了を待っています。"
                appendDiagnostic("ENSURE skipped: reconnect bridge active but controller not connected yet")
                return false
            }
            if currentMode == .pairing {
                if awaitingRegistration {
                    statusMessage = "登録中です。Switch でコントローラーを選び、表示されたら A を押してください。"
                } else if waitingForSwitch {
                    statusMessage = "ペアリング待機中です。Switch で Change Grip/Order を開いてください。"
                } else {
                    statusMessage = "Pi はペアリングモードです。再接続の前に現在の接続手順を完了してください。"
                }
                appendDiagnostic("ENSURE skipped: pairing session active while reconnect requested")
                return false
            }
        }
        return await startBridgeStack(mode: mode)
    }

    private func validateNetworkPrerequisites() -> Bool {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else {
            statusMessage = "Pi Remote の host を入力してください"
            appendDiagnostic("NETWORK CHECK failed: empty host")
            return false
        }
        guard !PiHostResolver.isIPAddress(trimmedHost), trimmedHost != "localhost" else {
            return true
        }
        if !PiHostResolver.canResolve(trimmedHost) {
            statusMessage = "\(trimmedHost) を名前解決できません。この Mac を Pi と同じネットワークに接続してから再試行してください。"
            appendDiagnostic("NETWORK CHECK failed: cannot resolve host \(trimmedHost)")
            return false
        }
        return true
    }

    @discardableResult
    func copyDiagnosticsLogToPasteboard() -> Bool {
        let text = diagnosticsLogText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            statusMessage = "Pi remote log が空です"
            return false
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let success = pasteboard.setString(text, forType: .string)
        statusMessage = success ? "Pi remote log をコピーしました" : "Pi remote log のコピーに失敗しました"
        return success
    }

    @discardableResult
    func exportDiagnosticsLog() -> String? {
        let text = diagnosticsLogText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            statusMessage = "保存する Pi remote log がありません"
            return nil
        }
        do {
            try FileManager.default.createDirectory(at: logFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: logFileURL, atomically: true, encoding: .utf8)
            statusMessage = "Pi remote log saved: \(logFileURL.lastPathComponent)"
            return logFileURL.path
        } catch {
            statusMessage = "Pi remote log 保存失敗: \(error.localizedDescription)"
            return nil
        }
    }

    func clearDiagnosticsLog() {
        diagnosticsLines.removeAll()
        diagnosticsLogText = ""
        appendDiagnostic("Diagnostics log cleared.")
    }

    private func runWithBusyState(_ status: String, operation: @escaping () async throws -> Void) async {
        guard !requestInFlight else { return }
        requestInFlight = true
        statusMessage = status
        defer { requestInFlight = false }
        do {
            try await operation()
        } catch {
            bridgeRunning = false
            statusMessage = error.localizedDescription
            appendDiagnostic("ERROR -> \(error.localizedDescription)")
        }
    }

    private func statusCommand() -> String {
        """
        sh -lc 'cd ~/joycontrol && \
        if pgrep -af headless_macro_bridge.py >/dev/null; then echo "BRIDGE_PROCESS=1"; else echo "BRIDGE_PROCESS=0"; fi; \
        if pgrep -af bluetoothd >/dev/null; then echo "BLUETOOTHD_PROCESS=1"; else echo "BLUETOOTHD_PROCESS=0"; fi; \
        echo "__PI_BRIDGE_PROCESS_ARGS__"; \
        pgrep -af headless_macro_bridge.py || true; \
        echo "__PI_BRIDGE_PING__"; \
        python3 scripts/macro_bridge_client.py --host 127.0.0.1 --port 18864 --ping 2>/dev/null || true; \
        echo "__PI_CONTROLLER_TAIL__"; \
        tail -n 20 logs/controller.log 2>/dev/null || true; \
        echo "__PI_AGENT_TAIL__"; \
        tail -n 20 logs/agent.log 2>/dev/null || true; \
        echo "__PI_RECONNECT_HANDOFF_TAIL__"; \
        tail -n 20 logs/reconnect_handoff.log 2>/dev/null || true; \
        echo "__PI_BLUETOOTHD_TAIL__"; \
        tail -n 40 logs/bluetoothd.log 2>/dev/null || true'
        """
    }

    private func handleStatusOutput(_ output: String) {
        let previousMode = currentMode
        let bridgeProcess = output.contains("BRIDGE_PROCESS=1")
        let pingOK = output.contains("\"ok\": true") || output.contains("\"ok\":true")
        let pingConnected = output.contains("\"connected\": true")
            || output.contains("\"connected\":true")
        let processArgsSection = output.components(separatedBy: "__PI_BRIDGE_PROCESS_ARGS__").dropFirst().first ?? output
        let reconnectConfigured = processArgsSection.contains("--reconnect-bt-addr")
            || output.contains("\"reconnect_bt_addr\": \"")
            || output.contains("\"reconnect_bt_addr\":\"")
        let pairTransportConnected = pingConnected && !reconnectConfigured
        let controllerReady = (pingConnected && reconnectConfigured)
            || (reconnectConfigured && output.contains("Connection established."))
            || (reconnectConfigured && output.contains("Macro bridge controller connected and ready."))
        // transportConnected: BT link is currently alive.
        // If "No data received." or "Connection lost." appears in the log tail the
        // connection was dropped – mark as not connected so we don't false-positive.
        let connectionDropped = output.contains("No data received.")
            || output.contains("Connection lost.")
            || output.contains("link key may be missing")
        let transportConnected = output.contains("Connection established.") && !connectionDropped
        let waitingForSwitch = output.contains("Waiting for Switch to connect")
            || output.contains("Change Grip/Order")
        // Detect link-key-missing auto-fallback written by the startup script.
        let linkKeyMissing = output.contains("No Bluetooth link key found")
            || output.contains("Falling back to PAIRING mode")
        let authFailed = output.contains("status 0x5")
            || output.contains("Authentication Failed")
        let pairingRejected = output.contains("device_bonding_failed() status 14")
            || output.contains("device_bonding_failed() status 11")
            || output.contains("status 0x0e")
            || output.contains("Connection refused (111)")
        let pageTimeout = output.contains("status 0x4")
            || output.contains("connect_failed_callback")
            || output.contains("status 0x0e")
        let agentReady = output.contains("Agent ready")
        let reconnectHandoffStarted = output.contains("handing off to reconnect mode")
            || output.contains("MODE=reconnect ./run_macro_bridge_stack.sh")
        if pairingRejected && (previousMode == .pairing || currentMode == .pairing || !reconnectConfigured) {
            pairingRejectedStreak += 1
        } else {
            pairingRejectedStreak = 0
        }
        awaitingRegistration = pairTransportConnected || (transportConnected && !controllerReady && !reconnectConfigured)
        self.waitingForSwitch = (bridgeProcess || pingOK) && (waitingForSwitch || linkKeyMissing) && !transportConnected && !controllerReady
        controllerConnected = controllerReady
        bridgeRunning = bridgeProcess || pingOK || awaitingRegistration || reconnectConfigured
        if controllerReady {
            statusMessage = "Pi と Switch 接続済み"
            currentMode = .reconnect
            awaitingRegistration = false
            self.waitingForSwitch = false
        } else if pairTransportConnected {
            statusMessage = "登録用の一時接続中です。A を押して接続を確定してください"
            currentMode = .pairing
        } else if awaitingRegistration {
            statusMessage = "登録中です。Switch でコントローラーを選び、表示されたら A を押してください。"
            currentMode = .pairing
        } else if linkKeyMissing && bridgeRunning {
            statusMessage = "ペアリングが必要です。Switch で「コントローラーの持ち方/順番を変える」を開いてください。"
            currentMode = .pairing
            self.waitingForSwitch = true
        } else if pairingRejected && (previousMode == .pairing || !reconnectConfigured) {
            statusMessage = "再ペア待機中です。Switch で「持ちかた/順番を変える」を開き、必要なら登録済みコントローラーを削除してからもう一度 A を押してください。"
            currentMode = .pairing
            self.waitingForSwitch = true
        } else if authFailed {
            statusMessage = "Pi接続失敗: 保存ペアが古い可能性があります。`接続` を押して再ペアしてください。"
            currentMode = .pairing
        } else if pageTimeout {
            statusMessage = "PiからSwitchへ再接続できませんでした。Switch本体を起動して近くに置いてください。"
            currentMode = .reconnect
        } else if bridgeRunning && (reconnectConfigured || reconnectHandoffStarted) {
            statusMessage = "Pi 再接続待機中 – Switch 側の接続完了を待っています"
            currentMode = .reconnect
            self.waitingForSwitch = false
        } else if bridgeRunning && self.waitingForSwitch {
            statusMessage = "Pi ペアリング待機中 – Switch で「コントローラーの持ち方/順番を変える」を開いてください"
            currentMode = .pairing
        } else if bridgeRunning && previousMode == .pairing {
            statusMessage = "Pi ペアリング進行中 – コントローラーが表示されたら A を押してください"
            currentMode = .pairing
        } else if bridgeRunning && !agentReady {
            statusMessage = "Pi bridge 起動中。ペアリング agent の準備を待っています。"
            currentMode = .reconnect
        } else if bridgeRunning {
            statusMessage = "Pi bridge 稼働中"
            currentMode = .reconnect
        } else {
            statusMessage = "Pi bridge 停止中"
        }
        lastCommandSummary = bridgeRunning
            ? (controllerReady ? "bridge connected to switch" : (awaitingRegistration ? "bridge awaiting l+r registration" : (waitingForSwitch ? "bridge waiting for switch pairing" : "bridge running")))
            : "bridge stopped"
        maybeSchedulePairingRecovery(pairingRejected: pairingRejected, previousMode: previousMode)
    }

    private func maybeSchedulePairingRecovery(pairingRejected: Bool, previousMode: PiBridgeStartMode) {
        guard pairingRejected else { return }
        guard previousMode == .pairing || currentMode == .pairing else { return }
        guard pairingRejectedStreak >= 3 else { return }
        if let lastRecoveryAt = lastPairingRecoveryAt,
           Date().timeIntervalSince(lastRecoveryAt) < 15 {
            return
        }
        guard pairingRecoveryTask == nil else { return }

        lastPairingRecoveryAt = Date()
        statusMessage = "ペアリング失敗が続いたため、Pi 側の接続待機をリセットしています..."
        appendDiagnostic("PAIRING RECOVERY -> restarting pairing stack after repeated bonding failure")

        pairingRecoveryTask = Task { @MainActor in
            defer { self.pairingRecoveryTask = nil }
            try? await Task.sleep(nanoseconds: 500_000_000)
            _ = await self.stopBridgeStack()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            self.pairingRejectedStreak = 0
            _ = await self.startBridgeStack(mode: .pairing, deployScripts: false)
        }
    }

    private func runRemoteCommand(_ command: String, timeout: Int) async throws -> String {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let user = user.trimmingCharacters(in: .whitespacesAndNewlines)
        loadSavedPasswordFromKeychainIfNeeded()
        let password = self.password
        guard !host.isEmpty else { throw PiRemoteError.invalidHost }
        guard !user.isEmpty else { throw PiRemoteError.invalidUser }
        let resolvedHost = PiHostResolver.resolveEndpointHost(for: host)
        if let note = resolvedHost.resolutionNote {
            appendDiagnostic("HOST RESOLVED -> \(note)")
        }
        appendDiagnostic("REMOTE CMD (\(timeout)s) -> ssh \(user)@\(resolvedHost.endpointHost) :: \(commandPreview(command))")

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                let outputPipe = Pipe()
                let errorPipe = Pipe()

                let scriptContent = Self.expectScript(
                    timeout: timeout,
                    password: password,
                    user: user,
                    host: resolvedHost.endpointHost,
                    command: command
                )
                let tmpScript = FileManager.default.temporaryDirectory.appendingPathComponent("pokemacro_ssh_\(UUID().uuidString).exp")

                do {
                    try scriptContent.write(to: tmpScript, atomically: true, encoding: .utf8)
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                process.executableURL = URL(fileURLWithPath: "/usr/bin/expect")
                process.arguments = [tmpScript.path]
                process.standardOutput = outputPipe
                process.standardError = errorPipe

                do {
                    try process.run()
                } catch {
                    try? FileManager.default.removeItem(at: tmpScript)
                    continuation.resume(throwing: error)
                    return
                }

                process.waitUntilExit()
                try? FileManager.default.removeItem(at: tmpScript)
                let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
                let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: outputData, encoding: .utf8) ?? ""
                let errorOutput = String(data: errorData, encoding: .utf8) ?? ""
                let combined = [output, errorOutput]
                    .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                    .joined(separator: "\n")

                if process.terminationStatus == 0 {
                    Task { @MainActor in
                        self.appendDiagnostic("REMOTE OK -> \(self.summarize(combined))")
                    }
                    continuation.resume(returning: combined)
                } else {
                    Task { @MainActor in
                        self.appendDiagnostic("REMOTE ERR (\(process.terminationStatus)) -> \(self.summarize(combined))")
                    }
                    continuation.resume(throwing: PiRemoteError.commandFailed(code: Int(process.terminationStatus), output: combined))
                }
            }
        }
    }

    private func maybeCanonicalizeHost(from output: String) {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PiHostResolver.isIPAddress(trimmedHost) else { return }

        let hostname = parseRemoteHostname(from: output)
        guard !hostname.isEmpty else { return }

        let candidate = hostname.contains(".") ? hostname : "\(hostname).local"
        guard PiHostResolver.canResolve(candidate) else { return }
        guard candidate != trimmedHost else { return }

        host = candidate
        appendDiagnostic("HOST CANONICALIZED -> \(trimmedHost) -> \(candidate)")
    }

    private func parseRemoteHostname(from output: String) -> String {
        let lines = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for line in lines {
            if let range = line.range(of: "SSH_OK ") {
                let suffix = line[range.upperBound...]
                let parts = suffix.split(separator: " ")
                if let hostname = parts.last {
                    return String(hostname)
                }
            }
        }
        return ""
    }

    private func loadSavedPasswordFromKeychainIfNeeded() {
        guard !hasAttemptedKeychainLoad else { return }
        hasAttemptedKeychainLoad = true
        guard password.isEmpty else { return }
        if let saved = Self.passwordStore.load(account: passwordAccount) {
            password = saved
            appendDiagnostic("Loaded saved Pi password from Keychain on demand.")
        } else {
            appendDiagnostic("No saved Pi password found in Keychain; waiting for manual entry.")
        }
    }

    private func commandPreview(_ command: String, maxLength: Int = 220) -> String {
        let flattened = command
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if flattened.count <= maxLength {
            return flattened
        }
        let index = flattened.index(flattened.startIndex, offsetBy: maxLength)
        return String(flattened[..<index]) + "..."
    }

    nonisolated private static func expectScript(timeout: Int, password: String, user: String, host: String, command: String) -> String {
        // Escape special Tcl characters in values
        func tclEscape(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
             .replacingOccurrences(of: "\"", with: "\\\"")
             .replacingOccurrences(of: "[", with: "\\[")
             .replacingOccurrences(of: "]", with: "\\]")
             .replacingOccurrences(of: "$", with: "\\$")
             .replacingOccurrences(of: "{", with: "\\{")
             .replacingOccurrences(of: "}", with: "\\}")
        }
        let ePwd  = tclEscape(password)
        let eUser = tclEscape(user)
        let eHost = tclEscape(host)
        let eCmd  = tclEscape(command)
        return """
        set timeout \(timeout)
        set password "\(ePwd)"
        set user "\(eUser)"
        set host "\(eHost)"
        set command "\(eCmd)"
        log_user 1
        match_max 100000
        spawn /usr/bin/ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ServerAliveInterval=5 -i ~/.ssh/id_ed25519_raspi -o IdentitiesOnly=yes -tt "$user@$host" $command
        expect {
            -re ".*yes/no.*" {
                send "yes\\r"
                exp_continue
            }
            -re "(?i)password:" {
                send "$password\\r"
                exp_continue
            }
            -re "__CODEX_SUDO__" {
                send "$password\\r"
                exp_continue
            }
            timeout {
                exit 124
            }
            eof
        }
        catch wait result
        set code [lindex $result 3]
        exit $code
        """
    }

    nonisolated private static func expectScpScript(
        timeout: Int,
        password: String,
        user: String,
        host: String,
        localPath: String,
        remotePath: String
    ) -> String {
        func tclEscape(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\")
             .replacingOccurrences(of: "\"", with: "\\\"")
             .replacingOccurrences(of: "[", with: "\\[")
             .replacingOccurrences(of: "]", with: "\\]")
             .replacingOccurrences(of: "$", with: "\\$")
             .replacingOccurrences(of: "{", with: "\\{")
             .replacingOccurrences(of: "}", with: "\\}")
        }
        let ePwd = tclEscape(password)
        let eUser = tclEscape(user)
        let eHost = tclEscape(host)
        let eLocalPath = tclEscape(localPath)
        let eRemotePath = tclEscape(remotePath)
        return """
        set timeout \(timeout)
        set password "\(ePwd)"
        set user "\(eUser)"
        set host "\(eHost)"
        set localPath "\(eLocalPath)"
        set remotePath "\(eRemotePath)"
        log_user 1
        match_max 100000
        spawn /usr/bin/scp -O -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -i ~/.ssh/id_ed25519_raspi -o IdentitiesOnly=yes "$localPath" "$user@$host:$remotePath"
        expect {
            -re ".*yes/no.*" {
                send "yes\\r"
                exp_continue
            }
            -re "(?i)password:" {
                send "$password\\r"
                exp_continue
            }
            timeout {
                exit 124
            }
            eof
        }
        catch wait result
        set code [lindex $result 3]
        exit $code
        """
    }

    private func appendDiagnostic(_ message: String) {
        let line = "[\(Self.isoTimestamp(Date()))] \(message)"
        print("[PiRemote] \(line)")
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
            // Logging must not break app execution.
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
        return repoRoot.appendingPathComponent("logs/pi_remote_client.log")
    }

    private static func isoTimestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private func summarize(_ output: String) -> String {
        output
            .replacingOccurrences(of: "\r", with: "")
            .split(separator: "\n")
            .suffix(6)
            .joined(separator: " | ")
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
}

enum PiRemoteError: LocalizedError {
    case invalidHost
    case invalidUser
    case busy
    case commandFailed(code: Int, output: String)

    var errorDescription: String? {
        switch self {
        case .invalidHost:
            return "Pi host が空です。"
        case .invalidUser:
            return "Pi user が空です。"
        case .busy:
            return "Pi remote が別の処理中です。"
        case let .commandFailed(code, output):
            let tail = output
                .replacingOccurrences(of: "\r", with: "")
                .split(separator: "\n")
                .suffix(8)
                .joined(separator: " | ")
            return "Pi remote command failed (\(code)): \(tail)"
        }
    }
}

struct PiResolvedHost: Hashable {
    let requestedHost: String
    let endpointHost: String
    let resolutionNote: String?
}

enum PiHostResolver {
    static func resolveEndpointHost(for requestedHost: String) -> PiResolvedHost {
        let trimmed = requestedHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return PiResolvedHost(requestedHost: requestedHost, endpointHost: requestedHost, resolutionNote: nil)
        }
        if trimmed == "localhost" {
            return PiResolvedHost(requestedHost: trimmed, endpointHost: "127.0.0.1", resolutionNote: "\(trimmed) -> 127.0.0.1")
        }
        guard let resolvedAddress = preferredNumericAddress(for: trimmed) else {
            return PiResolvedHost(requestedHost: trimmed, endpointHost: trimmed, resolutionNote: nil)
        }
        return PiResolvedHost(
            requestedHost: trimmed,
            endpointHost: resolvedAddress,
            resolutionNote: "\(trimmed) -> \(resolvedAddress)"
        )
    }

    static func canResolve(_ host: String) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if trimmed == "localhost" || isIPAddress(trimmed) {
            return true
        }
        return systemResolves(trimmed)
    }

    private static func systemResolves(_ host: String) -> Bool {
        preferredNumericAddress(for: host) != nil
    }

    private static func preferredNumericAddress(for host: String) -> String? {
        var hints = addrinfo(
            ai_flags: AI_ADDRCONFIG,
            ai_family: AF_UNSPEC,
            ai_socktype: SOCK_STREAM,
            ai_protocol: IPPROTO_TCP,
            ai_addrlen: 0,
            ai_canonname: nil,
            ai_addr: nil,
            ai_next: nil
        )
        var info: UnsafeMutablePointer<addrinfo>?
        let result = getaddrinfo(host, nil, &hints, &info)
        guard result == 0, let info else {
            if let info {
                freeaddrinfo(info)
            }
            return nil
        }
        defer { freeaddrinfo(info) }

        var fallbackIPv6: String?
        var cursor: UnsafeMutablePointer<addrinfo>? = info
        while let current = cursor {
            if let numeric = numericHostString(from: current.pointee.ai_addr, family: current.pointee.ai_family) {
                if current.pointee.ai_family == AF_INET {
                    return numeric
                }
                if fallbackIPv6 == nil, current.pointee.ai_family == AF_INET6 {
                    fallbackIPv6 = numeric
                }
            }
            cursor = current.pointee.ai_next
        }
        return fallbackIPv6
    }

    private static func numericHostString(from address: UnsafeMutablePointer<sockaddr>?, family: Int32) -> String? {
        guard let address else { return nil }
        switch family {
        case AF_INET:
            return withUnsafePointer(to: address.pointee) { pointer in
                pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { ipv4Pointer in
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    var addr = ipv4Pointer.pointee.sin_addr
                    guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
                        return nil
                    }
                    return String(cString: buffer)
                }
            }
        case AF_INET6:
            return withUnsafePointer(to: address.pointee) { pointer in
                pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { ipv6Pointer in
                    var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    var addr = ipv6Pointer.pointee.sin6_addr
                    guard inet_ntop(AF_INET6, &addr, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil else {
                        return nil
                    }
                    return String(cString: buffer)
                }
            }
        default:
            return nil
        }
    }

    static func isIPAddress(_ host: String) -> Bool {
        if host.contains(":") {
            return true
        }
        let parts = host.split(separator: ".")
        return parts.count == 4 && parts.allSatisfy { Int($0).map { 0...255 ~= $0 } ?? false }
    }
}

private struct KeychainPasswordStore {
    let service: String

    func save(_ password: String, account: String) {
        let data = Data(password.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        SecItemDelete(query as CFDictionary)

        guard !password.isEmpty else {
            return
        }

        var attributes = query
        attributes[kSecValueData as String] = data
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func load(account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let string = String(data: data, encoding: .utf8)
        else {
            return nil
        }

        return string
    }
}

private extension String {
    var escapedForSingleQuotes: String {
        replacingOccurrences(of: "'", with: "'\"'\"'")
    }

    var escapedForDoubleQuotes: String {
        replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
