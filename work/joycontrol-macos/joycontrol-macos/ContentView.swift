//
//  ContentView.swift
//  joycontrol-macos
//

import Combine
import GameController
import os.log
import SwiftUI
import UniformTypeIdentifiers

// MARK: - StickDirection

enum StickDirection: Int {
    case top = 0
    case right = 2
    case bottom = 4
    case left = 6
    case topRight = 1
    case bottomRight = 3
    case bottomLeft = 5
    case topLeft = -1
    case center = -2
}

// MARK: - Design System

private enum DS {
    static let bgBase      = Color(red: 0.05,  green: 0.063, blue: 0.09)
    static let bgPanel     = Color(red: 0.088, green: 0.106, blue: 0.153)
    static let bgCard      = Color(red: 0.118, green: 0.141, blue: 0.204)
    static let bgCardHover = Color(red: 0.145, green: 0.173, blue: 0.247)
    static let border      = Color(red: 0.173, green: 0.208, blue: 0.298)
    static let borderFaint = Color(red: 0.118, green: 0.145, blue: 0.208)

    static let accentRed   = Color(red: 0.910, green: 0.063, blue: 0.114)
    static let accentBlue  = Color(red: 0.078, green: 0.671, blue: 0.894)
    static let success     = Color(red: 0.22,  green: 0.78,  blue: 0.40)
    static let warning     = Color(red: 1.0,   green: 0.647, blue: 0.0)

    static let text1       = Color.white
    static let text2       = Color(white: 0.70)
    static let text3       = Color(white: 0.48)
    static let text4       = Color(white: 0.32)

    // Nintendo Switch face-button colors
    static let btnA        = Color(red: 0.960, green: 0.212, blue: 0.188)
    static let btnB        = Color(red: 1.000, green: 0.820, blue: 0.082)
    static let btnX        = Color(red: 0.196, green: 0.694, blue: 0.859)
    static let btnY        = Color(red: 0.216, green: 0.776, blue: 0.373)

    // Controller body colors
    static let controllerBody     = Color(red: 0.12, green: 0.14, blue: 0.19)
    static let controllerGripL    = Color(red: 0.18, green: 0.22, blue: 0.32)
    static let controllerGripR    = Color(red: 0.18, green: 0.22, blue: 0.32)
    static let controllerHighlight = Color(white: 0.25)
}

// MARK: - Button Styles

private struct FaceButtonStyle: ButtonStyle {
    var color: Color = DS.text2
    var size: CGFloat = 38

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: size, height: size)
            .background(
                Circle()
                    .fill(configuration.isPressed ? color : DS.bgCard)
                    .shadow(color: configuration.isPressed ? color.opacity(0.5) : .clear, radius: 6)
            )
            .overlay(
                Circle()
                    .strokeBorder(configuration.isPressed ? color : DS.border, lineWidth: 1.5)
            )
            .foregroundColor(configuration.isPressed ? .white : color)
            .scaleEffect(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.10, dampingFraction: 0.65), value: configuration.isPressed)
    }
}

private struct ShoulderButtonStyle: ButtonStyle {
    var width: CGFloat = 60
    var height: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(configuration.isPressed ? DS.accentBlue.opacity(0.22) : DS.bgCard)
                    .shadow(color: configuration.isPressed ? DS.accentBlue.opacity(0.35) : .clear, radius: 5)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(configuration.isPressed ? DS.accentBlue : DS.border, lineWidth: 1.5)
            )
            .foregroundColor(configuration.isPressed ? DS.accentBlue : DS.text2)
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct PairingBridgeButtonStyle: ButtonStyle {
    var enabled: Bool
    var accentColor: Color

    func makeBody(configuration: Configuration) -> some View {
        let glow = enabled ? accentColor : DS.text4
        return configuration.label
            .frame(minWidth: 84)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: enabled
                                ? [DS.controllerHighlight.opacity(0.52), accentColor.opacity(0.16), DS.controllerHighlight.opacity(0.52)]
                                : [DS.controllerHighlight.opacity(0.44), DS.bgCard, DS.controllerHighlight.opacity(0.44)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(enabled ? accentColor.opacity(0.55) : DS.border, lineWidth: 1.2)
            )
            .overlay(
                Capsule()
                    .strokeBorder(Color.white.opacity(enabled ? 0.10 : 0.05), lineWidth: 0.8)
                    .blur(radius: 0.2)
                    .padding(1)
            )
            .foregroundColor(enabled ? accentColor : DS.text3)
            .shadow(color: enabled ? glow.opacity(configuration.isPressed ? 0.18 : 0.28) : .clear, radius: 10, y: 2)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

private struct DPadButtonStyle: ButtonStyle {
    var size: CGFloat = 34

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(configuration.isPressed ? DS.accentBlue.opacity(0.22) : DS.bgCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(configuration.isPressed ? DS.accentBlue : DS.border, lineWidth: 1.5)
            )
            .foregroundColor(configuration.isPressed ? DS.accentBlue : DS.text2)
            .scaleEffect(configuration.isPressed ? 0.90 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

private struct StickArrowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: 26, height: 26)
            .background(
                Circle()
                    .fill(configuration.isPressed ? DS.accentBlue.opacity(0.18) : Color.clear)
            )
            .foregroundColor(configuration.isPressed ? DS.accentBlue : DS.text4)
            .scaleEffect(configuration.isPressed ? 0.88 : 1.0)
            .animation(.easeOut(duration: 0.07), value: configuration.isPressed)
    }
}

private struct SidebarActionButtonStyle: ButtonStyle {
    var active: Bool = true
    var color: Color = DS.accentBlue
    var expands: Bool = true
    var verticalPadding: CGFloat = 7
    var cornerRadius: CGFloat = 7

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: expands ? .infinity : nil)
            .padding(.horizontal, expands ? 0 : 8)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(active
                        ? (configuration.isPressed ? color.opacity(0.25) : color.opacity(0.12))
                        : DS.bgCard
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(active ? color.opacity(0.40) : DS.border, lineWidth: 1)
            )
            .foregroundColor(active ? color : DS.text3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.07), value: configuration.isPressed)
    }
}

private struct MacroActionButtonStyle: ButtonStyle {
    var color: Color = DS.accentBlue
    var active: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(active
                        ? (configuration.isPressed ? color.opacity(0.30) : color.opacity(0.15))
                        : DS.bgCard
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(active ? color.opacity(0.45) : DS.border, lineWidth: 1.5)
            )
            .foregroundColor(active ? color : DS.text3)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.07), value: configuration.isPressed)
    }
}

// MARK: - Candidate Filter

private enum CandidateFilterMode: String, CaseIterable, Identifiable {
    case switchFocused = "Switch候補のみ"
    case allNearby     = "全デバイス"
    var id: String { rawValue }
}

// MARK: - ContentView

struct ContentView: View {
    private struct PendingMacroLaunch {
        let filePath: String
        let startsLoop: Bool
        let usesStartupSync: Bool
    }

    @State var toggleAllowPairing: Bool
    @State private var jsonMacroPath: String = JsonMacroLoader.defaultSamplePath()
    @State private var loadedJsonMacro: ControllerQuickAction?
    @State private var jsonMacroStatus = "未ロード"
    @State private var selectedCandidateAddress: String = ""
    @State private var candidateFilterMode: CandidateFilterMode = .switchFocused
    @State private var showDiagnostics: Bool = false
    @State private var selectedTab: SidebarTab = .macro
    @State private var pendingMacroLaunch: PendingMacroLaunch?
    @StateObject private var macControllerManager = MacExternalControllerManager()

    var quickActions: [ControllerQuickActionTopLevel]
    @AppStorage("deviceAddress") private var deviceAddress: String = ""
    @AppStorage("piLoopCount") private var piLoopCountText: String = "0"
    @AppStorage("piLoopMinutes") private var piLoopMinutesText: String = "0"
    @ObservedObject var piBridgeManager = PiBridgeManager.shared
    @ObservedObject var piRemoteManager = PiRemoteManager.shared

    private var bluetoothManager: NintendoSwitchBluetoothManager { NintendoSwitchBluetoothManager.shared }

    var body: some View {
        ZStack {
            DS.bgBase.ignoresSafeArea()

            VStack(spacing: 0) {
                topBarView
                DS.borderFaint.frame(height: 1)

                HStack(spacing: 0) {
                    // ── Left Sidebar ──
                    sidebarView
                        .frame(width: 260)

                    DS.border.frame(width: 1)

                    // ── Main Area ──
                    VStack(spacing: 0) {
                        mainAreaView
                            .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if showDiagnostics {
                            DS.borderFaint.frame(height: 1)
                            diagnosticsInlineView
                                .frame(height: 150)
                        }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .frame(width: 1060, height: 740)
        .onChange(of: piRemoteManager.host) { newHost in
            piBridgeManager.host = newHost
        }
        .onChange(of: piRemoteManager.controllerConnected) { _ in
            runPendingMacroLaunchIfPossible()
        }
        .onChange(of: piRemoteManager.statusMessage) { _ in
            guard pendingMacroLaunch != nil else { return }
            runPendingMacroLaunchIfPossible()
        }
        .onAppear {
            reloadJsonMacro()
            piBridgeManager.host = piRemoteManager.host
            macControllerManager.onButtonPulse = { buttons, durationMs in
                guard !piBridgeManager.macroLoopRunning else { return }
                sendControllerButtons(buttons, durationInMs: durationMs)
            }
            macControllerManager.onStickPulse = { button, direction, durationMs in
                guard !piBridgeManager.macroLoopRunning else { return }
                sendStickDirection(button, direction, durationInMs: durationMs)
            }
            runPendingMacroLaunchIfPossible()
        }
    }

    // MARK: - Top Bar

    private var topBarView: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(DS.accentRed)
                Text("PokeMacro")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundColor(DS.text1)
            }

            Spacer()

            // Macro status
            if piBridgeManager.macroLoopRunning {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.5)
                        .progressViewStyle(CircularProgressViewStyle(tint: DS.accentBlue))
                    Text("ループ実行中 \(piBridgeManager.currentLoopIteration) 周")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(DS.accentBlue)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(DS.accentBlue.opacity(0.08))
                .clipShape(Capsule())
            }

            // Connection status badge
            HStack(spacing: 6) {
                Circle()
                    .fill(remoteConnectionStatusColor)
                    .frame(width: 7, height: 7)
                    .shadow(color: remoteConnectionStatusColor.opacity(0.8), radius: 4)
                Text(remoteConnectionStatusText)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(remoteConnectionStatusColor)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(remoteConnectionStatusColor.opacity(0.10))
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(remoteConnectionStatusColor.opacity(0.25), lineWidth: 1))

            // Diagnostics toggle
            Button(action: { withAnimation(.easeInOut(duration: 0.18)) { showDiagnostics.toggle() } }) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(showDiagnostics ? DS.accentBlue : DS.text3)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(showDiagnostics ? DS.accentBlue.opacity(0.14) : DS.bgCard)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(DS.bgPanel)
    }

    // MARK: - Sidebar Tabs

    private enum SidebarTab: String, CaseIterable {
        case macro = "マクロ"
        case connection = "接続"
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            // Tab selector
            HStack(spacing: 0) {
                ForEach(SidebarTab.allCases, id: \.self) { tab in
                    Button(action: { withAnimation(.easeInOut(duration: 0.15)) { selectedTab = tab } }) {
                        Text(tab.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(selectedTab == tab ? DS.accentBlue : DS.text3)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .background(selectedTab == tab ? DS.accentBlue.opacity(0.08) : Color.clear)
                    .overlay(
                        Rectangle()
                            .fill(selectedTab == tab ? DS.accentBlue : Color.clear)
                            .frame(height: 2),
                        alignment: .bottom
                    )
                }
            }
            .background(DS.bgPanel)

            DS.borderFaint.frame(height: 1)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    switch selectedTab {
                    case .macro:
                        macroTabView
                    case .connection:
                        connectionTabView
                    }
                }
                .padding(12)
            }
            .background(DS.bgPanel)
        }
    }

    // MARK: - Macro Tab

    private var macroTabView: some View {
        VStack(spacing: 12) {
            // Quick macro load
            SectionCard(icon: "doc.text.fill", title: "マクロ選択") {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Button(action: loadFRLGMacroSample) {
                            HStack(spacing: 4) {
                                Image(systemName: "leaf.fill").font(.system(size: 9))
                                Text("FRLG色違い").font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(SidebarActionButtonStyle(active: true, color: DS.success))

                        Button(action: loadMashASample) {
                            HStack(spacing: 4) {
                                Image(systemName: "hand.tap.fill").font(.system(size: 9))
                                Text("A連打").font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(SidebarActionButtonStyle(active: true, color: DS.warning))
                    }

                    HStack(spacing: 6) {
                        TextField("ファイルパス", text: $jsonMacroPath)
                            .font(.system(size: 10, design: .monospaced))
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(DS.bgBase)
                            .cornerRadius(6)
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DS.border, lineWidth: 1))
                            .foregroundColor(DS.text2)

                        Button(action: pickJsonFile) {
                            Image(systemName: "folder")
                                .font(.system(size: 12))
                                .foregroundColor(DS.text3)
                                .frame(width: 28, height: 28)
                                .background(DS.bgCard)
                                .cornerRadius(6)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DS.border, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 5) {
                        Image(systemName: loadedJsonMacro != nil ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(loadedJsonMacro != nil ? DS.success : DS.text4)
                        Text(jsonMacroStatus)
                            .font(.system(size: 10))
                            .foregroundColor(loadedJsonMacro != nil ? DS.text2 : DS.text4)
                            .lineLimit(2)
                        Spacer()
                        Button(action: reloadJsonMacro) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10))
                                .foregroundColor(DS.text3)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Execution controls
            SectionCard(icon: "play.fill", title: "マクロ実行") {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Button(action: runSelectedMacroOnPi) {
                            macroActionLabel(systemImage: "play.fill", title: "実行")
                        }
                        .buttonStyle(MacroActionButtonStyle(
                            color: DS.success,
                            active: piBridgeManager.canSend && loadedJsonMacro != nil && !piBridgeManager.requestInFlight && !piRemoteManager.requestInFlight
                        ))
                        .disabled(!piBridgeManager.canSend || loadedJsonMacro == nil || piBridgeManager.requestInFlight || piRemoteManager.requestInFlight)

                        Button(action: startSelectedMacroLoopOnPi) {
                            macroActionLabel(systemImage: "repeat", title: "ループ開始")
                        }
                        .buttonStyle(MacroActionButtonStyle(
                            color: DS.accentBlue,
                            active: canStartSelectedMacroLoop
                        ))
                        .disabled(!canStartSelectedMacroLoop)

                        Button(action: { piBridgeManager.stopMacroLoop() }) {
                            macroActionLabel(systemImage: "stop.fill", title: "停止")
                        }
                        .buttonStyle(MacroActionButtonStyle(
                            color: DS.warning,
                            active: piBridgeManager.macroLoopRunning
                        ))
                        .disabled(!piBridgeManager.macroLoopRunning)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(selectedMacroSummaryText)
                            .font(.system(size: 10))
                            .foregroundColor(DS.text3)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if selectedMacroUsesStartupSync {
                            Text("FRLG v2 は `実行` で startup_sync + 本体を1回実行し、`ループ開始` では startup_sync のあと本体を周回します。")
                                .font(.system(size: 9))
                                .foregroundColor(DS.accentBlue)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Text("選択中の JSON マクロをそのまま Pi で繰り返し実行します。")
                                .font(.system(size: 9))
                                .foregroundColor(DS.text4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }

            // Loop settings
            SectionCard(icon: "slider.horizontal.3", title: "ループ設定") {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("周回数").font(.system(size: 9)).foregroundColor(DS.text3)
                            TextField("0 = 無制限", text: $piLoopCountText)
                                .font(.system(size: 10, design: .monospaced))
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(DS.bgBase)
                                .cornerRadius(6)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DS.border, lineWidth: 1))
                                .foregroundColor(DS.text2)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text("時間制限 (分)").font(.system(size: 9)).foregroundColor(DS.text3)
                            TextField("0 = 無効", text: $piLoopMinutesText)
                                .font(.system(size: 10, design: .monospaced))
                                .textFieldStyle(.plain)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(DS.bgBase)
                                .cornerRadius(6)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DS.border, lineWidth: 1))
                                .foregroundColor(DS.text2)
                        }
                    }
                    Text("周回数と時間制限がどちらも 0 の場合は、停止するまで継続します。")
                        .font(.system(size: 8))
                        .foregroundColor(DS.text4)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if piBridgeManager.macroLoopRunning {
                        Text("ループ実行中: \(piBridgeManager.currentLoopIteration) 周")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundColor(DS.accentBlue)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    // MARK: - Connection Tab

    private var connectionTabView: some View {
        VStack(spacing: 12) {
            // Pi Remote
            SectionCard(icon: "desktopcomputer", title: "Pi Remote (SSH)") {
                VStack(spacing: 8) {
                    LabeledField(label: "ホスト") {
                        TextField("raspberrypi.local", text: $piRemoteManager.host)
                    }

                    Text("`raspberrypi.local` と `pi` ユーザーを前提に接続します。まず `SSH確認` で認証が通るかを確認してから、`接続` を押してください。必要に応じて新規接続と再接続を自動で切り替えます。")
                        .font(.system(size: 9))
                        .foregroundColor(DS.text4)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 6) {
                        LabeledField(label: "ユーザー") {
                            TextField("pi", text: $piRemoteManager.user)
                        }
                        .frame(width: 80)

                        LabeledField(label: "パスワード") {
                            SecureField("SSH / sudo", text: $piRemoteManager.password)
                        }
                    }

                    LabeledField(label: "Switch BT Addr") {
                        TextField("EC:C4:0D:EF:B7:8C", text: $piRemoteManager.switchAddress)
                    }

                    HStack(spacing: 5) {
                        Image(systemName: piRemoteManager.bridgeRunning ? "checkmark.circle.fill" : "xmark.circle")
                            .font(.system(size: 10))
                            .foregroundColor(piRemoteManager.bridgeRunning ? DS.success : DS.text4)
                        Text(piRemoteManager.statusMessage)
                            .font(.system(size: 10))
                            .foregroundColor(piRemoteManager.bridgeRunning ? DS.text2 : DS.text4)
                            .lineLimit(2)
                    }

                    // Connection buttons
                    Button(action: startPiSmartConnectFromApp) {
                        HStack(spacing: 4) {
                            Image(systemName: "link.circle.fill").font(.system(size: 9))
                            Text("接続").font(.system(size: 11, weight: .medium))
                        }
                    }
                    .buttonStyle(SidebarActionButtonStyle(active: piRemoteManager.canConnect && !piRemoteManager.requestInFlight, color: DS.success))
                    .disabled(!piRemoteManager.canConnect || piRemoteManager.requestInFlight)

                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(minimum: 0), spacing: 6),
                            GridItem(.flexible(minimum: 0), spacing: 6)
                        ],
                        spacing: 6
                    ) {
                        Button(action: verifyPiSSHFromApp) {
                            HStack(spacing: 4) {
                                Image(systemName: "terminal").font(.system(size: 9))
                                Text("SSH確認").font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(SidebarActionButtonStyle(
                            active: piRemoteManager.canConnect && !piRemoteManager.requestInFlight,
                            color: DS.text2,
                            expands: true,
                            verticalPadding: 6,
                            cornerRadius: 7
                        ))
                        .disabled(!piRemoteManager.canConnect || piRemoteManager.requestInFlight)

                        Button(action: refreshPiRemoteStatus) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.clockwise.circle").font(.system(size: 9))
                                Text("状態").font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(SidebarActionButtonStyle(
                            active: piRemoteManager.canConnect && !piRemoteManager.requestInFlight,
                            color: DS.text2,
                            expands: true,
                            verticalPadding: 6,
                            cornerRadius: 7
                        ))
                        .disabled(!piRemoteManager.canConnect || piRemoteManager.requestInFlight)

                        Button(action: fetchPiRemoteLogs) {
                            HStack(spacing: 4) {
                                Image(systemName: "doc.text.magnifyingglass").font(.system(size: 9))
                                Text("ログ").font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(SidebarActionButtonStyle(
                            active: piRemoteManager.canConnect && !piRemoteManager.requestInFlight,
                            color: DS.accentBlue,
                            expands: true,
                            verticalPadding: 6,
                            cornerRadius: 7
                        ))
                        .disabled(!piRemoteManager.canConnect || piRemoteManager.requestInFlight)

                        Button(action: stopPiBridgeFromApp) {
                            HStack(spacing: 4) {
                                Image(systemName: "stop.circle.fill").font(.system(size: 9))
                                Text("停止").font(.system(size: 11, weight: .medium))
                            }
                        }
                        .buttonStyle(SidebarActionButtonStyle(
                            active: piRemoteManager.canConnect && !piRemoteManager.requestInFlight,
                            color: DS.warning,
                            expands: true,
                            verticalPadding: 6,
                            cornerRadius: 7
                        ))
                        .disabled(!piRemoteManager.canConnect || piRemoteManager.requestInFlight)
                    }
                }
            }

            // Pi Bridge (TCP)
            SectionCard(icon: "network", title: "Pi Bridge (TCP)") {
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        LabeledField(label: "ホスト") {
                            TextField("raspberrypi.local", text: $piBridgeManager.host)
                        }
                        LabeledField(label: "ポート") {
                            TextField("18864", text: $piBridgeManager.portText)
                        }
                        .frame(width: 72)
                    }

                    HStack(spacing: 5) {
                        Image(systemName: piBridgeManager.connected ? "dot.radiowaves.left.and.right" : "bolt.horizontal.circle")
                            .font(.system(size: 10))
                            .foregroundColor(piBridgeManager.connected ? DS.success : DS.text4)
                        Text(piBridgeManager.statusMessage)
                            .font(.system(size: 10))
                            .foregroundColor(piBridgeManager.connected ? DS.text2 : DS.text4)
                            .lineLimit(2)
                    }

                    Button(action: pingPiBridge) {
                        HStack(spacing: 4) {
                            Image(systemName: "wave.3.right").font(.system(size: 9))
                            Text("疎通確認").font(.system(size: 11, weight: .medium))
                        }
                    }
                    .buttonStyle(SidebarActionButtonStyle(active: piBridgeManager.canSend && !piBridgeManager.requestInFlight && !piRemoteManager.requestInFlight, color: DS.text2))
                    .disabled(!piBridgeManager.canSend || piBridgeManager.requestInFlight || piRemoteManager.requestInFlight)
                }
            }

            // Info
            VStack(spacing: 4) {
                Text("SSH と sudo はアプリ内から自動で実行します")
                    .font(.system(size: 8))
                    .foregroundColor(DS.text4)
                Text("パスワードは macOS Keychain に保存されます")
                    .font(.system(size: 8))
                    .foregroundColor(DS.text4)
            }
        }
    }

    // MARK: - Main Area

    private var mainAreaView: some View {
        VStack(spacing: 0) {
            // Status hint
            HStack {
                Text(piRemoteConnectionHintText)
                    .font(.system(size: 10))
                    .foregroundColor(DS.text3)
                    .lineLimit(1)
                Spacer()
                Text(piStatusDetailText)
                    .font(.system(size: 10))
                    .foregroundColor(DS.text4)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 6)
            .background(DS.bgPanel.opacity(0.5))

            Spacer()

            // Pro Controller Visual
            proControllerView
                .padding(.horizontal, 20)

            Spacer()

            // Bottom status bar
            HStack(spacing: 16) {
                piStageIndicator(
                    icon: "desktopcomputer",
                    label: "Pi",
                    active: piRemoteManager.bridgeRunning
                )
                Image(systemName: "arrow.right")
                    .font(.system(size: 9))
                    .foregroundColor(DS.text4)
                piStageIndicator(
                    icon: "gamecontroller",
                    label: "Switch",
                    active: piRemoteManager.controllerConnected
                )
                Image(systemName: "arrow.right")
                    .font(.system(size: 9))
                    .foregroundColor(DS.text4)
                piStageIndicator(
                    icon: "play.circle",
                    label: "マクロ",
                    active: piBridgeManager.macroLoopRunning
                )

                Spacer()

                Text(latestDashboardStatusText)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(DS.text3)
                    .lineLimit(1)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(DS.bgPanel.opacity(0.5))
        }
    }

    // MARK: - Pro Controller Visual

    private var proControllerView: some View {
        ZStack {
            // Controller body
            RoundedRectangle(cornerRadius: 40)
                .fill(DS.controllerBody)
                .overlay(
                    RoundedRectangle(cornerRadius: 40)
                        .strokeBorder(DS.border, lineWidth: 1.5)
                )
                .shadow(color: Color.black.opacity(0.4), radius: 20, y: 8)

            VStack(spacing: 12) {
                // Shoulder buttons row
                HStack(spacing: 0) {
                    // Left shoulders
                    HStack(spacing: 6) {
                        shoulderBtn("ZL", .zl, width: 56, height: 26)
                        shoulderBtn("L", .l, width: 56, height: 26)
                    }

                    Spacer()

                    // Right shoulders
                    HStack(spacing: 6) {
                        shoulderBtn("R", .r, width: 56, height: 26)
                        shoulderBtn("ZR", .zr, width: 56, height: 26)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 4)

                // Main controls row
                HStack(alignment: .center, spacing: 0) {
                    // ── Left grip ──
                    VStack(spacing: 20) {
                        // Left stick
                        stickWidget(.leftStick)

                        // D-Pad
                        dpadWidget
                    }
                    .frame(width: 140)

                    Spacer()

                    // ── Center column ──
                    VStack(spacing: 16) {
                        // Minus / Plus
                        HStack(spacing: 40) {
                            smallCircleBtn(text: "-", button: .minus)
                            smallCircleBtn(text: "+", button: .plus)
                        }

                        // Capture / Home
                        HStack(spacing: 40) {
                            captureBtn()
                            homeBtn()
                        }
                    }

                    Spacer()

                    // ── Right grip ──
                    VStack(spacing: 20) {
                        // ABXY
                        abxyWidget

                        // Right stick
                        stickWidget(.rightStick)
                    }
                    .frame(width: 140)
                }
                .padding(.horizontal, 24)
            }
            .padding(.vertical, 16)
        }
        .frame(maxWidth: 580, maxHeight: 310)
    }

    // MARK: - Diagnostics Inline

    private var diagnosticsInlineView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("Diagnostics", systemImage: "terminal.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(DS.text3)
                Spacer()
                HStack(spacing: 10) {
                    diagButton("PiRemoteコピー") { _ = piRemoteManager.copyDiagnosticsLogToPasteboard() }
                    diagButton("PiRemote保存") { _ = piRemoteManager.exportDiagnosticsLog() }
                    diagButton("PiRemoteクリア") { piRemoteManager.clearDiagnosticsLog() }
                    Text("|").foregroundColor(DS.text4).font(.system(size: 9))
                    diagButton("Piコピー") { _ = piBridgeManager.copyDiagnosticsLogToPasteboard() }
                    diagButton("Pi保存") { _ = piBridgeManager.exportDiagnosticsLog() }
                    diagButton("Piクリア") { piBridgeManager.clearDiagnosticsLog() }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(DS.bgPanel)

            ScrollView {
                Text(combinedDiagnosticsText)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(DS.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 6)
            }
            .background(Color.black.opacity(0.28))
        }
    }

    @ViewBuilder
    private func diagButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .font(.system(size: 9))
            .foregroundColor(DS.text3)
            .buttonStyle(.plain)
    }

    // MARK: - Controller Sub-Views

    @ViewBuilder
    private func shoulderBtn(_ label: String, _ button: ControllerButton, width: CGFloat = 60, height: CGFloat = 28) -> some View {
        Button(action: { sendControllerButtons([button]) }) {
            Text(label).font(.system(size: 11, weight: .bold))
        }
        .buttonStyle(ShoulderButtonStyle(width: width, height: height))
    }

    @ViewBuilder
    private func smallCircleBtn(text: String, button: ControllerButton) -> some View {
        Button(action: { sendControllerButtons([button]) }) {
            Text(text)
                .font(.system(size: 14, weight: .semibold))
        }
        .buttonStyle(FaceButtonStyle(color: DS.text2, size: 28))
    }

    @ViewBuilder
    private func captureBtn() -> some View {
        Button(action: { sendControllerButtons([.capture]) }) {
            Image(systemName: "camera.fill")
                .font(.system(size: 10))
        }
        .buttonStyle(FaceButtonStyle(color: DS.text3, size: 26))
    }

    @ViewBuilder
    private func homeBtn() -> some View {
        Button(action: { sendControllerButtons([.home]) }) {
            Image(systemName: "house.fill")
                .font(.system(size: 12, weight: .bold))
        }
        .buttonStyle(FaceButtonStyle(color: DS.text2, size: 34))
    }

    // MARK: - D-Pad

    private var dpadWidget: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: 34, height: 34)
                dpadBtn(.up, sfSymbol: "chevron.up")
                Color.clear.frame(width: 34, height: 34)
            }
            HStack(spacing: 0) {
                dpadBtn(.left,  sfSymbol: "chevron.left")
                dpadCenterPiece
                dpadBtn(.right, sfSymbol: "chevron.right")
            }
            HStack(spacing: 0) {
                Color.clear.frame(width: 34, height: 34)
                dpadBtn(.down, sfSymbol: "chevron.down")
                Color.clear.frame(width: 34, height: 34)
            }
        }
    }

    @ViewBuilder
    private func dpadBtn(_ button: ControllerButton, sfSymbol: String) -> some View {
        Button(action: { sendControllerButtons([button]) }) {
            Image(systemName: sfSymbol)
                .font(.system(size: 12, weight: .bold))
        }
        .buttonStyle(DPadButtonStyle())
    }

    private var dpadCenterPiece: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(DS.bgCard)
            .frame(width: 34, height: 34)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(DS.border, lineWidth: 1.5))
    }

    // MARK: - ABXY

    private var abxyWidget: some View {
        VStack(spacing: 4) {
            HStack { Spacer(); abxyBtn(.x, "X", DS.btnX); Spacer() }
            HStack { abxyBtn(.y, "Y", DS.btnY); Spacer().frame(width: 44); abxyBtn(.a, "A", DS.btnA) }
            HStack { Spacer(); abxyBtn(.b, "B", DS.btnB); Spacer() }
        }
    }

    @ViewBuilder
    private func abxyBtn(_ button: ControllerButton, _ label: String, _ color: Color) -> some View {
        Button(action: { sendControllerButtons([button]) }) {
            Text(label).font(.system(size: 13, weight: .bold))
        }
        .buttonStyle(FaceButtonStyle(color: color, size: 38))
    }

    // MARK: - Analog Stick Widget

    @ViewBuilder
    private func stickWidget(_ stickButton: ControllerButton) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                stickArrow(.topLeft,     stickButton)
                stickArrow(.top,         stickButton)
                stickArrow(.topRight,    stickButton)
            }
            HStack(spacing: 0) {
                stickArrow(.left,        stickButton)
                stickCenter(stickButton)
                stickArrow(.right,       stickButton)
            }
            HStack(spacing: 0) {
                stickArrow(.bottomLeft,  stickButton)
                stickArrow(.bottom,      stickButton)
                stickArrow(.bottomRight, stickButton)
            }
        }
    }

    @ViewBuilder
    private func stickCenter(_ button: ControllerButton) -> some View {
        Button(action: {
            sendControllerButtons([button])
        }) {
            ZStack {
                Circle()
                    .fill(DS.bgBase)
                    .frame(width: 36, height: 36)
                    .overlay(Circle().strokeBorder(DS.border, lineWidth: 1.5))
                Circle()
                    .fill(DS.border)
                    .frame(width: 10, height: 10)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func stickArrow(_ direction: StickDirection, _ button: ControllerButton) -> some View {
        Button(action: { sendStickDirection(button, direction) }) {
            Image(systemName: "arrow.up")
                .font(.system(size: 9, weight: .bold))
                .rotationEffect(.degrees(Double(direction.rawValue) * 45))
        }
        .buttonStyle(StickArrowButtonStyle())
    }

    // MARK: - Stage Indicator

    @ViewBuilder
    private func piStageIndicator(icon: String, label: String, active: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundColor(active ? DS.success : DS.text4)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(active ? DS.text1 : DS.text3)
            Circle()
                .fill(active ? DS.success : DS.text4)
                .frame(width: 5, height: 5)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(active ? DS.success.opacity(0.08) : Color.clear)
        .cornerRadius(6)
    }

    // MARK: - Helpers

    private var remoteConnectionStatusColor: Color {
        if piRemoteManager.controllerConnected { return DS.success }
        if piRemoteManager.awaitingRegistration { return DS.warning }
        if piRemoteManager.currentMode == .pairing && piRemoteManager.bridgeRunning { return DS.accentBlue }
        if piRemoteManager.bridgeRunning { return DS.warning }
        return DS.text3
    }

    private var remoteConnectionStatusText: String {
        if piRemoteManager.controllerConnected { return "Pi接続済み" }
        if piRemoteManager.awaitingRegistration { return "A待ち" }
        if piRemoteManager.currentMode == .pairing && piRemoteManager.bridgeRunning { return "Pi待機中" }
        if piRemoteManager.bridgeRunning { return "Pi起動済み" }
        return "未接続"
    }

    private var piStatusDetailText: String {
        if !piBridgeManager.lastHistoryFilePath.isEmpty {
            return URL(fileURLWithPath: piBridgeManager.lastHistoryFilePath).lastPathComponent
        }
        return piRemoteManager.statusMessage
    }

    private var latestDashboardStatusText: String {
        let remote = piRemoteManager.statusMessage
        let bridge = piBridgeManager.statusMessage
        if piRemoteManager.requestInFlight || piBridgeManager.requestInFlight {
            return "処理中..."
        }
        return "Pi: \(remote) | Bridge: \(bridge)"
    }

    private var visibleAddressCandidates: [SwitchAddressCandidate] {
        let all = bluetoothManager.addressCandidates
        guard candidateFilterMode == .switchFocused else { return all }
        let currentScan = all.filter(\.seenInCurrentScan)
        let nintendoKeywords = ["nintendo", "switch", "joy-con"]
        let bannedKeywords = ["tv", "テレビ", "bravia", "regza", "aquos", "fire tv", "apple tv",
                              "iphone", "ipad", "watch", "airpods", "macbook", "imac"]
        let bannedClasses: Set<String> = ["class:audio-video", "class:phone", "class:computer", "class:wearable"]
        return currentScan.filter { c in
            let name = c.displayName.lowercased()
            if c.likelySwitch || c.vendorHint == "vendor:nintendo-oui" {
                return true
            }
            if !c.nameResolved && c.seenInCurrentScan && !c.isConnected {
                return true
            }
            if nintendoKeywords.contains(where: { name.contains($0) }) {
                return true
            }
            if bannedKeywords.contains(where: { name.contains($0) }) || bannedClasses.contains(c.classHint) {
                return c.seenInCurrentScan && !c.isConnected && !c.isPaired
            }
            return c.seenInCurrentScan
        }
    }

    private func syncSelected() {
        guard !visibleAddressCandidates.contains(where: { $0.address == selectedCandidateAddress }) else { return }
        selectedCandidateAddress = visibleAddressCandidates.first?.address ?? ""
    }

    private func setAllowPairing(_ enabled: Bool) {
        guard bluetoothManager.setScanEnabled(enabled: enabled) else {
            toggleAllowPairing = bluetoothManager.isScanEnabled
            return
        }
        if !enabled { bluetoothManager.stopDeviceDiscovery() }
    }

    private func startScan() {
        if bluetoothManager.startDeviceDiscovery(durationInSeconds: 12) { syncSelected() }
    }

    private func selectRecommended() {
        if let addr = bluetoothManager.selectRecommendedSwitchCandidate() {
            selectedCandidateAddress = addr
            deviceAddress = addr
        }
    }

    private func applySelectedCandidate() {
        if let addr = bluetoothManager.setSelectedCandidateAddress(selectedCandidateAddress) {
            deviceAddress = addr
        }
    }

    private func pickJsonFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType.json]
        panel.message = "JSONマクロファイルを選択"
        panel.prompt = "選択"
        if panel.runModal() == .OK, let url = panel.url {
            jsonMacroPath = url.path
            reloadJsonMacro()
        }
    }

    private func reloadJsonMacro() {
        do {
            let macro = try JsonMacroLoader.loadQuickAction(fromJSONFile: jsonMacroPath)
            loadedJsonMacro = macro
            jsonMacroStatus = "\(macro.name)  (\(macro.steps.count) ステップ)"
        } catch {
            loadedJsonMacro = nil
            jsonMacroStatus = error.localizedDescription
        }
    }

    private func runJsonMacro() {
        guard let macro = loadedJsonMacro else { return }
        bluetoothManager.performQuickAction(quickAction: macro)
    }

    private func loadFRLGMacroSample() {
        jsonMacroPath = JsonMacroLoader.defaultFRLGSamplePath()
        reloadJsonMacro()
    }

    private func loadMashASample() {
        jsonMacroPath = JsonMacroLoader.defaultMashASamplePath()
        reloadJsonMacro()
    }

    private var selectedMacroUsesStartupSync: Bool {
        let current = URL(fileURLWithPath: jsonMacroPath).standardizedFileURL.path
        let frlg = URL(fileURLWithPath: JsonMacroLoader.defaultFRLGSamplePath()).standardizedFileURL.path
        return current == frlg
    }

    private var selectedMacroSummaryText: String {
        guard let macro = loadedJsonMacro else {
            return "マクロを読み込むと、ここに実行内容が表示されます。"
        }
        if selectedMacroUsesStartupSync {
            return "\(macro.name) を選択中です。実行では startup_sync を先行実行し、ループでは startup_sync 後に本体を繰り返します。"
        }
        return "\(macro.name) を選択中です。実行またはループ開始を選べます。"
    }

    private var canStartSelectedMacroLoop: Bool {
        piBridgeManager.canSend
            && loadedJsonMacro != nil
            && !piBridgeManager.macroLoopRunning
            && !piBridgeManager.requestInFlight
            && !piRemoteManager.requestInFlight
    }

    private func macroActionLabel(systemImage: String, title: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 10))
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .allowsTightening(true)
        }
        .frame(maxWidth: .infinity)
    }

    private func sendControllerButtons(_ buttons: [ControllerButton], durationInMs: Int = 100) {
        Task { @MainActor in
            let pairingLikeState = piRemoteManager.currentMode == .pairing
                || piRemoteManager.awaitingRegistration
                || piRemoteManager.waitingForSwitch

            if piRemoteManager.bridgeRunning {
                if buttons == [.a] && pairingLikeState {
                    if await piRemoteManager.sendPairingConfirmButton() {
                        piRemoteManager.statusMessage = "A を送信しました。登録後は一度切断され、数秒後に再接続します。"
                        startPostRegistrationReconnectWatch()
                    }
                    return
                }
                if pairingLikeState {
                    piBridgeManager.statusMessage = "登録中です。コントローラーが表示されたら A を押してください"
                    _ = await piRemoteManager.refreshStatus()
                    return
                }
                _ = await piRemoteManager.sendManualButtons(buttons, durationMs: durationInMs)
                return
            }
            guard await preparePiBridgeForInAppRun() else { return }
            _ = await piRemoteManager.sendManualButtons(buttons, durationMs: durationInMs)
        }
    }

    private func sendStickDirection(_ button: ControllerButton, _ direction: StickDirection, durationInMs: Int = 100) {
        Task { @MainActor in
            if piRemoteManager.bridgeRunning && piRemoteManager.currentMode == .pairing {
                piBridgeManager.host = piRemoteManager.host
                piBridgeManager.statusMessage = "登録中は A で接続を完了してください"
                return
            }
            guard await preparePiBridgeForInAppRun() else { return }
            _ = await piRemoteManager.sendManualStick(button, direction: direction, durationMs: durationInMs)
        }
    }

    private func runFRLGMacroNow() {
        let startupPath = JsonMacroLoader.defaultStartupSyncSamplePath()
        let mainPath = JsonMacroLoader.defaultFRLGSamplePath()
        jsonMacroPath = mainPath
        reloadJsonMacro()
        guard loadedJsonMacro != nil else { return }
        piBridgeManager.runMacroSequence(
            filePaths: [startupPath, mainPath],
            label: "FRLG startup + shinyhunt"
        )
    }

    private func queueSelectedMacroLaunch(startsLoop: Bool) {
        guard loadedJsonMacro != nil else { return }
        pendingMacroLaunch = PendingMacroLaunch(
            filePath: jsonMacroPath,
            startsLoop: startsLoop,
            usesStartupSync: selectedMacroUsesStartupSync
        )
        piBridgeManager.statusMessage = startsLoop
            ? "接続完了後にループ開始を自動実行します"
            : "接続完了後にマクロ実行を自動開始します"
        runPendingMacroLaunchIfPossible()
    }

    private func runSelectedMacroOnPi() {
        Task { @MainActor in
            guard loadedJsonMacro != nil else { return }
            guard await preparePiBridgeForInAppRun() else {
                if piRemoteManager.bridgeRunning && piRemoteManager.currentMode == .pairing {
                    queueSelectedMacroLaunch(startsLoop: false)
                }
                return
            }
            if selectedMacroUsesStartupSync {
                runFRLGMacroNow()
            } else {
                runRemoteJsonMacroNow(filePath: jsonMacroPath)
            }
        }
    }

    private func startSelectedMacroLoopOnPi() {
        Task { @MainActor in
            guard loadedJsonMacro != nil else { return }
            guard await preparePiBridgeForInAppRun() else {
                if piRemoteManager.bridgeRunning && piRemoteManager.currentMode == .pairing {
                    queueSelectedMacroLaunch(startsLoop: true)
                }
                return
            }
            if selectedMacroUsesStartupSync {
                startFRLGLoopNow()
            } else {
                startRemoteLoopNow(filePath: jsonMacroPath)
            }
        }
    }

    private func runRemoteJsonMacroNow(filePath: String) {
        jsonMacroPath = filePath
        reloadJsonMacro()
        guard loadedJsonMacro != nil else { return }
        piBridgeManager.runMacro(filePath: filePath)
    }

    private func startLoop() {
        guard let macro = loadedJsonMacro else { return }
        bluetoothManager.startQuickActionLoop(quickAction: macro)
    }

    private func startFRLGLoopNow() {
        let startupPath = JsonMacroLoader.defaultStartupSyncSamplePath()
        let mainPath = JsonMacroLoader.defaultFRLGSamplePath()
        jsonMacroPath = mainPath
        reloadJsonMacro()
        guard loadedJsonMacro != nil else { return }
        piBridgeManager.startMacroLoop(
            filePath: mainPath,
            loopCount: configuredPiLoopCount,
            maxDuration: configuredPiMaxDuration,
            preflightFilePath: startupPath,
            label: "FRLG startup + shinyhunt loop"
        )
    }

    private func startRemoteLoopNow(filePath: String) {
        jsonMacroPath = filePath
        reloadJsonMacro()
        guard loadedJsonMacro != nil else { return }
        piBridgeManager.startMacroLoop(
            filePath: filePath,
            loopCount: configuredPiLoopCount,
            maxDuration: configuredPiMaxDuration,
            label: URL(fileURLWithPath: filePath).lastPathComponent
        )
    }

    private func runPendingMacroLaunchIfPossible() {
        guard let pendingMacroLaunch else { return }
        let readyForMacro = piRemoteManager.controllerConnected
        guard readyForMacro else { return }

        self.pendingMacroLaunch = nil
        piBridgeManager.statusMessage = pendingMacroLaunch.startsLoop
            ? "予約していたループ開始を実行します"
            : "予約していたマクロ実行を開始します"
        if pendingMacroLaunch.usesStartupSync {
            if pendingMacroLaunch.startsLoop {
                startFRLGLoopNow()
            } else {
                runFRLGMacroNow()
            }
            return
        }

        if pendingMacroLaunch.startsLoop {
            startRemoteLoopNow(filePath: pendingMacroLaunch.filePath)
        } else {
            runRemoteJsonMacroNow(filePath: pendingMacroLaunch.filePath)
        }
    }

    private var configuredPiLoopCount: Int? {
        let trimmed = piLoopCountText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(trimmed), value > 0 else { return nil }
        return value
    }

    private var configuredPiMaxDuration: TimeInterval? {
        let trimmed = piLoopMinutesText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(trimmed), value > 0 else { return nil }
        return value * 60
    }

    private var combinedDiagnosticsText: String {
        let remoteText = piRemoteManager.diagnosticsLogText.trimmingCharacters(in: .whitespacesAndNewlines)
        let piText = piBridgeManager.diagnosticsLogText.trimmingCharacters(in: .whitespacesAndNewlines)

        var sections: [String] = []
        if !remoteText.isEmpty {
            sections.append("[Pi Remote]\n\(remoteText)")
        }
        if !piText.isEmpty {
            sections.append("[Pi Bridge]\n\(piText)")
        }
        return sections.isEmpty ? "ログなし" : sections.joined(separator: "\n\n")
    }

    private func refreshPiRemoteStatus() {
        Task { @MainActor in
            _ = await piRemoteManager.refreshStatus()
        }
    }

    private func verifyPiSSHFromApp() {
        Task { @MainActor in
            _ = await piRemoteManager.verifySSHConnection()
            piBridgeManager.host = piRemoteManager.host
        }
    }

    private var piRemoteNeedsRepairing: Bool {
        piRemoteManager.statusMessage.contains("保存ペアが古い可能性があります")
            || piRemoteManager.statusMessage.contains("再ペア")
    }

    private func pollPiRemoteStatus(afterStarting mode: PiBridgeStartMode) async -> Bool {
        for _ in 0..<8 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            _ = await piRemoteManager.refreshStatus()
            piBridgeManager.host = piRemoteManager.host
            if piRemoteManager.awaitingRegistration {
                _ = await piRemoteManager.sendPairingRegistrationPulse(repeatCount: 2)
            }
            if piRemoteManager.controllerConnected {
                piBridgeManager.ping()
                return true
            }
            if mode == .reconnect && piRemoteNeedsRepairing {
                return false
            }
        }
        if mode == .reconnect {
            piBridgeManager.connected = false
            piBridgeManager.statusMessage = "Pi bridge は起動しましたが、Switch がまだ再接続していません"
        }
        return false
    }

    /// ポーリング終了後もawaitingRegistrationがtrueの間、L+Rを自動送信し続けるバックグラウンドループ。
    /// 接続完了またはブリッジ停止で自動終了する。
    private func startLRAutoRetryLoop() {
        Task { @MainActor in
            while piRemoteManager.bridgeRunning && !piRemoteManager.controllerConnected {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard piRemoteManager.bridgeRunning && !piRemoteManager.controllerConnected else { break }
                if piRemoteManager.awaitingRegistration && !piRemoteManager.requestInFlight {
                    _ = await piRemoteManager.sendPairingRegistrationPulse(repeatCount: 2)
                } else {
                    _ = await piRemoteManager.refreshStatus()
                }
            }
        }
    }

    /// 登録確定のA送信後は、一度切断されてから reconnect に移ることがある。
    /// そのため短時間だけ状態を追って、UIを「失敗」ではなく「再接続中」に寄せる。
    private func startPostRegistrationReconnectWatch() {
        Task { @MainActor in
            for _ in 0..<10 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                _ = await piRemoteManager.refreshStatus()
                piBridgeManager.host = piRemoteManager.host
                if piRemoteManager.controllerConnected {
                    piBridgeManager.connected = true
                    piBridgeManager.statusMessage = "Pi と Switch の再接続が完了しました"
                    runPendingMacroLaunchIfPossible()
                    return
                }
                if piRemoteManager.bridgeRunning {
                    piBridgeManager.connected = false
                    piBridgeManager.statusMessage = "登録完了後の再接続を待っています..."
                }
            }
        }
    }

    private func startPiPairingFromApp() {
        Task { @MainActor in
            let started = await piRemoteManager.startBridgeStack(mode: .pairing)
            piBridgeManager.host = piRemoteManager.host
            guard started else { return }
            startLRAutoRetryLoop()
            _ = await pollPiRemoteStatus(afterStarting: .pairing)
        }
    }

    private func startPiReconnectFromApp() {
        Task { @MainActor in
            let started = await piRemoteManager.startBridgeStack(mode: .reconnect)
            piBridgeManager.host = piRemoteManager.host
            guard started else { return }
            let connected = await pollPiRemoteStatus(afterStarting: .reconnect)
            guard !connected else { return }

            if piRemoteManager.bridgeRunning && !piRemoteManager.controllerConnected {
                piRemoteManager.statusMessage = "再接続待機中です。Switch を HOME に戻すか、「持ちかた/順番を変える」を開いてください"
            }
        }
    }

    private func startPiSmartConnectFromApp() {
        Task { @MainActor in
            piBridgeManager.host = piRemoteManager.host
            _ = await piRemoteManager.refreshStatus()
            piBridgeManager.host = piRemoteManager.host

            if piRemoteManager.controllerConnected {
                piBridgeManager.connected = true
                piBridgeManager.statusMessage = "Pi と Switch は接続済みです"
                runPendingMacroLaunchIfPossible()
                return
            }

            if piRemoteNeedsRepairing {
                let started = await piRemoteManager.startBridgeStack(mode: .pairing)
                piBridgeManager.host = piRemoteManager.host
                guard started else { return }
                startLRAutoRetryLoop()
                _ = await pollPiRemoteStatus(afterStarting: .pairing)
                return
            }

            if piRemoteManager.bridgeRunning && piRemoteManager.currentMode == .pairing {
                startLRAutoRetryLoop()
                if piRemoteManager.awaitingRegistration {
                    piRemoteManager.statusMessage = "接続中です。コントローラーが表示されたら A を押してください"
                } else if piRemoteManager.waitingForSwitch {
                    piRemoteManager.statusMessage = "接続中です。Switch で Change Grip/Order を開いてください"
                } else {
                    piRemoteManager.statusMessage = "接続中です。数秒待ってから再度状態を確認します"
                }
                return
            }

            let started = await piRemoteManager.startBridgeStack(mode: .reconnect)
            piBridgeManager.host = piRemoteManager.host
            guard started else { return }

            let connected = await pollPiRemoteStatus(afterStarting: .reconnect)
            guard !connected else { return }

            if piRemoteNeedsRepairing {
                let started = await piRemoteManager.startBridgeStack(mode: .pairing)
                piBridgeManager.host = piRemoteManager.host
                guard started else { return }
                startLRAutoRetryLoop()
                _ = await pollPiRemoteStatus(afterStarting: .pairing)
                return
            }

            if piRemoteManager.bridgeRunning && !piRemoteManager.controllerConnected {
                if piRemoteManager.currentMode == .pairing || piRemoteManager.awaitingRegistration || piRemoteManager.waitingForSwitch {
                    startLRAutoRetryLoop()
                    piRemoteManager.statusMessage = "接続中です。Switch で Change Grip/Order を開き、表示後に A を押してください"
                } else {
                    piRemoteManager.statusMessage = "再接続待機中です。Switch を HOME に戻すか、「持ちかた/順番を変える」を開いてください"
                }
            }
        }
    }

    private func stopPiBridgeFromApp() {
        Task { @MainActor in
            _ = await piRemoteManager.stopBridgeStack()
        }
    }

    private func fetchPiRemoteLogs() {
        Task { @MainActor in
            _ = await piRemoteManager.fetchRecentLogs()
        }
    }

    private func pingPiBridge() {
        Task { @MainActor in
            guard await preparePiBridgeForInAppRun() else { return }
            piBridgeManager.ping()
        }
    }

    private func preparePiBridgeForInAppRun() async -> Bool {
        guard piRemoteManager.canConnect else {
            piRemoteManager.statusMessage = "Pi Remote の host / user を確認してください。"
            return false
        }
        let ready = await piRemoteManager.ensureBridgeReady(mode: .reconnect)
        guard ready else { return false }
        piBridgeManager.host = piRemoteManager.host
        piBridgeManager.statusMessage = "Pi Remote で bridge 準備完了"
        return true
    }

    private var piRemoteConnectionHintText: String {
        if piRemoteManager.requestInFlight {
            return "Pi 側を準備しています..."
        }
        if piRemoteManager.awaitingRegistration {
            return "Switch の登録待ちです。コントローラーが表示されたら A を押してください"
        }
        if piRemoteManager.waitingForSwitch {
            return "Switch で Change Grip/Order を開いてください。必要な L+R は内部で処理します"
        }
        if piRemoteManager.controllerConnected {
            return "Pi と Switch は接続済み - マクロ実行可能"
        }
        if piRemoteManager.currentMode == .pairing {
            return "Switch で Change Grip/Order を開いて待機してください"
        }
        if piRemoteManager.bridgeRunning {
            return "Pi bridge 起動中 - `接続` を押すと状態に応じて続行します"
        }
        return "サイドバーの接続タブで `接続` を押してください"
    }
}

// MARK: - LabeledField Helper

private struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .font(.system(size: 10, design: .monospaced))
            .textFieldStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(DS.bgBase)
            .cornerRadius(6)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DS.border, lineWidth: 1))
            .foregroundColor(DS.text2)
    }
}

@MainActor
final class MacExternalControllerManager: ObservableObject {
    @Published private(set) var activeControllerName: String = ""
    @Published private(set) var controllerConnected: Bool = false

    var onButtonPulse: (([ControllerButton], Int) -> Void)?
    var onStickPulse: ((ControllerButton, StickDirection, Int) -> Void)?

    private var observers: [NSObjectProtocol] = []
    private var pollTask: Task<Void, Never>?
    private var lastButtonSentAt: [String: Date] = [:]
    private var lastStickSentAt: [String: Date] = [:]
    private let repeatInterval: TimeInterval = 0.14
    private let stickThreshold: Float = 0.45
    private let triggerThreshold: Float = 0.55

    init() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .GCControllerDidConnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                self?.handleControllerConnect(note.object as? GCController)
            }
        })
        observers.append(center.addObserver(
            forName: .GCControllerDidDisconnect,
            object: nil,
            queue: .main
        ) { [weak self] note in
            Task { @MainActor in
                self?.handleControllerDisconnect(note.object as? GCController)
            }
        })
        refreshActiveController(preferred: GCController.controllers().first)
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        pollTask?.cancel()
    }

    private func handleControllerConnect(_ controller: GCController?) {
        refreshActiveController(preferred: controller)
    }

    private func handleControllerDisconnect(_ controller: GCController?) {
        if let controller, controller.vendorName == activeControllerName {
            clearCachedInputs()
        }
        refreshActiveController(preferred: nil)
    }

    private func refreshActiveController(preferred: GCController?) {
        let allControllers = GCController.controllers()
        let nextController = [preferred]
            .compactMap { $0 }
            .first(where: { $0.extendedGamepad != nil })
            ?? allControllers.first(where: { $0.extendedGamepad != nil })

        controllerConnected = nextController != nil
        activeControllerName = nextController?.vendorName ?? ""

        if nextController == nil {
            clearCachedInputs()
            pollTask?.cancel()
            pollTask = nil
            return
        }

        if pollTask == nil || pollTask?.isCancelled == true {
            startPolling()
        }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                self.pollCurrentControllerState()
                try? await Task.sleep(nanoseconds: 90_000_000)
            }
        }
    }

    private func pollCurrentControllerState() {
        guard let controller = GCController.controllers().first(where: { $0.extendedGamepad != nil }),
              let gamepad = controller.extendedGamepad
        else {
            controllerConnected = false
            activeControllerName = ""
            clearCachedInputs()
            return
        }

        controllerConnected = true
        activeControllerName = controller.vendorName ?? "Game Controller"

        sendButtonIfNeeded("face-bottom", pressed: gamepad.buttonA.isPressed, mappedTo: .b)
        sendButtonIfNeeded("face-right", pressed: gamepad.buttonB.isPressed, mappedTo: .a)
        sendButtonIfNeeded("face-left", pressed: gamepad.buttonX.isPressed, mappedTo: .y)
        sendButtonIfNeeded("face-top", pressed: gamepad.buttonY.isPressed, mappedTo: .x)

        sendButtonIfNeeded("dpad-up", pressed: gamepad.dpad.up.isPressed, mappedTo: .up)
        sendButtonIfNeeded("dpad-down", pressed: gamepad.dpad.down.isPressed, mappedTo: .down)
        sendButtonIfNeeded("dpad-left", pressed: gamepad.dpad.left.isPressed, mappedTo: .left)
        sendButtonIfNeeded("dpad-right", pressed: gamepad.dpad.right.isPressed, mappedTo: .right)

        sendButtonIfNeeded("left-shoulder", pressed: gamepad.leftShoulder.isPressed, mappedTo: .l)
        sendButtonIfNeeded("right-shoulder", pressed: gamepad.rightShoulder.isPressed, mappedTo: .r)
        sendButtonIfNeeded("left-trigger", pressed: gamepad.leftTrigger.value >= triggerThreshold, mappedTo: .zl)
        sendButtonIfNeeded("right-trigger", pressed: gamepad.rightTrigger.value >= triggerThreshold, mappedTo: .zr)

        sendButtonIfNeeded("button-menu", pressed: gamepad.buttonMenu.isPressed, mappedTo: .minus)
        if let buttonOptions = gamepad.buttonOptions {
            sendButtonIfNeeded("button-options", pressed: buttonOptions.isPressed, mappedTo: .plus)
        }
        if let buttonHome = gamepad.buttonHome {
            sendButtonIfNeeded("button-home", pressed: buttonHome.isPressed, mappedTo: .home)
        }

        sendStickIfNeeded(
            "left-stick",
            direction: stickDirection(x: gamepad.leftThumbstick.xAxis.value, y: gamepad.leftThumbstick.yAxis.value),
            mappedTo: .leftStick
        )
        sendStickIfNeeded(
            "right-stick",
            direction: stickDirection(x: gamepad.rightThumbstick.xAxis.value, y: gamepad.rightThumbstick.yAxis.value),
            mappedTo: .rightStick
        )
    }

    private func sendButtonIfNeeded(_ key: String, pressed: Bool, mappedTo button: ControllerButton) {
        guard pressed else {
            lastButtonSentAt.removeValue(forKey: key)
            return
        }

        let now = Date()
        if let lastSentAt = lastButtonSentAt[key], now.timeIntervalSince(lastSentAt) < repeatInterval {
            return
        }
        lastButtonSentAt[key] = now
        onButtonPulse?([button], 100)
    }

    private func sendStickIfNeeded(_ key: String, direction: StickDirection?, mappedTo button: ControllerButton) {
        guard let direction else {
            lastStickSentAt.removeValue(forKey: key)
            return
        }

        let now = Date()
        if let lastSentAt = lastStickSentAt[key], now.timeIntervalSince(lastSentAt) < repeatInterval {
            return
        }
        lastStickSentAt[key] = now
        onStickPulse?(button, direction, 110)
    }

    private func clearCachedInputs() {
        lastButtonSentAt.removeAll()
        lastStickSentAt.removeAll()
    }

    private func stickDirection(x: Float, y: Float) -> StickDirection? {
        let absX = abs(x)
        let absY = abs(y)
        guard absX >= stickThreshold || absY >= stickThreshold else { return nil }

        let horizontal: Int = x > stickThreshold ? 1 : (x < -stickThreshold ? -1 : 0)
        let vertical: Int = y > stickThreshold ? 1 : (y < -stickThreshold ? -1 : 0)

        switch (horizontal, vertical) {
        case (0, 1): return .top
        case (0, -1): return .bottom
        case (1, 0): return .right
        case (-1, 0): return .left
        case (1, 1): return .topRight
        case (1, -1): return .bottomRight
        case (-1, -1): return .bottomLeft
        case (-1, 1): return .topLeft
        default: return nil
        }
    }
}

// MARK: - SectionCard Helper

private struct SectionCard<Content: View>: View {
    let icon: String
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(DS.accentRed)
                Text(title.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundColor(DS.text3)
                Spacer()
            }
            content()
        }
        .padding(12)
        .background(DS.bgCard)
        .cornerRadius(12)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(DS.border, lineWidth: 1))
    }
}

// MARK: - Preview

struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView(toggleAllowPairing: false, quickActions: kQuickActions)
    }
}
