//
//  ControllerQuickAction.swift
//  joycontrol-macos
//
//  Created by Joey Jacobs on 2/25/21.
//

import Foundation

struct ControllerQuickActionStep {
    var durationInMs: Int
    var stickAndDirection: (ControllerButton, StickDirection)?
    var buttons: [ControllerButton] = []
}

private func insertWaitsAfterEachStep(waitInMs: Int, _ steps: [ControllerQuickActionStep]) -> [ControllerQuickActionStep] {
    steps.flatMap { step in
        [step, .init(durationInMs: waitInMs)]
    }
}

struct ControllerQuickActionTopLevel: Identifiable {
    // swiftlint:disable:next identifier_name
    var id = UUID()
    var name: String
    var children: [ControllerQuickAction]
}

/// Automated controller input
struct ControllerQuickAction: Identifiable {
    // swiftlint:disable:next identifier_name
    var id = UUID()
    var name: String
    var steps: [ControllerQuickActionStep] = []
}

enum JsonMacroLoaderError: LocalizedError {
    case fileNotFound(String)
    case invalidJson
    case unsupportedButton(step: Int, button: String)
    case unsupportedStickDirection(step: Int, direction: String)

    var errorDescription: String? {
        switch self {
        case let .fileNotFound(path):
            return "JSON macro file not found: \(path)"
        case .invalidJson:
            return "Invalid JSON macro format."
        case let .unsupportedButton(step, button):
            return "Unsupported button '\(button)' at step \(step)."
        case let .unsupportedStickDirection(step, direction):
            return "Unsupported left_stick direction '\(direction)' at step \(step)."
        }
    }
}

private struct JsonMacroDocument: Decodable {
    let name: String
    let steps: [JsonMacroStep]
}

private struct JsonMacroStep: Decodable {
    let button: String?
    let leftStick: String?
    let durationMs: Int
    let waitMs: Int
    let repeatCount: Int

    enum CodingKeys: String, CodingKey {
        case button
        case leftStick = "left_stick"
        case durationMs = "duration_ms"
        case waitMs = "wait_ms"
        case repeatCount = "repeat"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        button = try container.decodeIfPresent(String.self, forKey: .button)
        leftStick = try container.decodeIfPresent(String.self, forKey: .leftStick)
        durationMs = try container.decode(Int.self, forKey: .durationMs)
        waitMs = try container.decodeIfPresent(Int.self, forKey: .waitMs) ?? 0
        repeatCount = try container.decodeIfPresent(Int.self, forKey: .repeatCount) ?? 1
    }
}

private let kJsonMacroButtonMap: [String: ControllerButton] = [
    "A": .a,
    "B": .b,
    "X": .x,
    "Y": .y,
    "DPAD_UP": .up,
    "DPAD_DOWN": .down,
    "DPAD_LEFT": .left,
    "DPAD_RIGHT": .right,
    "UP": .up,
    "DOWN": .down,
    "LEFT": .left,
    "RIGHT": .right,
    "HOME": .home,
    "PLUS": .plus,
    "MINUS": .minus
]

private let kJsonLeftStickDirectionMap: [String: StickDirection] = [
    "UP": .top,
    "DOWN": .bottom,
    "LEFT": .left,
    "RIGHT": .right,
    "UP_RIGHT": .topRight,
    "DOWN_RIGHT": .bottomRight,
    "DOWN_LEFT": .bottomLeft,
    "UP_LEFT": .topLeft,
    "CENTER": .center
]

enum JsonMacroLoader {
    static func defaultSamplePath() -> String {
        defaultFRLGSamplePath()
    }

    static func defaultFRLGSamplePath() -> String {
        resolveSamplePath(named: "frlg02_sweet_scent_shinyhunt_macos_v2")
    }

    static func defaultStartupSyncSamplePath() -> String {
        resolveSamplePath(named: "frlg02_startup_sync")
    }

    static func defaultMashASamplePath() -> String {
        resolveSamplePath(named: "mash_a")
    }

    static func loadQuickAction(fromJSONFile path: String) throws -> ControllerQuickAction {
        guard FileManager.default.fileExists(atPath: path) else {
            throw JsonMacroLoaderError.fileNotFound(path)
        }

        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let decoder = JSONDecoder()
        guard let document = try? decoder.decode(JsonMacroDocument.self, from: data) else {
            throw JsonMacroLoaderError.invalidJson
        }

        var convertedSteps: [ControllerQuickActionStep] = []
        for (index, step) in document.steps.enumerated() {
            let duration = max(0, step.durationMs)
            let wait = max(0, step.waitMs)
            let repeatCount = max(1, step.repeatCount)
            for _ in 0 ..< repeatCount {
                if let buttonName = step.button, !buttonName.isEmpty {
                    let key = buttonName.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    guard let button = kJsonMacroButtonMap[key] else {
                        throw JsonMacroLoaderError.unsupportedButton(step: index + 1, button: buttonName)
                    }
                    convertedSteps.append(.init(durationInMs: duration, buttons: [button]))
                } else if let stickDirection = step.leftStick, !stickDirection.isEmpty {
                    let key = stickDirection.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    guard let direction = kJsonLeftStickDirectionMap[key] else {
                        throw JsonMacroLoaderError.unsupportedStickDirection(step: index + 1, direction: stickDirection)
                    }
                    convertedSteps.append(.init(durationInMs: duration, stickAndDirection: (.leftStick, direction)))
                } else {
                    convertedSteps.append(.init(durationInMs: duration))
                }

                if wait > 0 {
                    convertedSteps.append(.init(durationInMs: wait))
                }
            }
        }

        return ControllerQuickAction(name: document.name, steps: convertedSteps)
    }

    private static func resolveSamplePath(named baseName: String) -> String {
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let sourceFileURL = URL(fileURLWithPath: #filePath)
        let repoRootFromSource = sourceFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        var candidates: [String] = []

        if let bundleURL = Bundle.main.resourceURL {
            candidates.append(bundleURL.appendingPathComponent("samples/\(baseName).json").path)
            candidates.append(bundleURL.appendingPathComponent("\(baseName).json").path)
        }

        candidates += [
            cwd.appendingPathComponent("samples/\(baseName).json").path,
            cwd.appendingPathComponent("../samples/\(baseName).json").standardized.path,
            cwd.appendingPathComponent("../../samples/\(baseName).json").standardized.path,
            repoRootFromSource.appendingPathComponent("samples/\(baseName).json").path
        ]

        return candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) ?? candidates.last!
    }
}

let kQuickActions: [ControllerQuickActionTopLevel] = []
