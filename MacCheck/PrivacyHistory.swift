import AppKit
import Foundation

enum PrivacyDevice: String, Codable, Sendable {
    case camera = "Camera"
    case microphone = "Microphone"
}

enum PrivacyDeviceState: String, Sendable {
    case on
    case off
}

struct PrivacyDeviceTransition: Sendable {
    let device: PrivacyDevice
    let state: PrivacyDeviceState
    let pid: pid_t
    let processPath: String
    let bundleID: String?
    let timestamp: Date
}

struct PrivacyHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let device: PrivacyDevice
    let appName: String
    let startedAt: Date
    var endedAt: Date?
    var offTimeUnknown: Bool

    var isActive: Bool { endedAt == nil && !offTimeUnknown }
}

nonisolated enum PrivacyHistoryStore {
    private static let maxEntries = 120

    static func load() -> [PrivacyHistoryEntry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([PrivacyHistoryEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [PrivacyHistoryEntry]) {
        let trimmed = Array(entries.prefix(maxEntries))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(trimmed) else { return }
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("MacCheck/camera-mic-history.json", isDirectory: false)
    }
}

@MainActor
enum PrivacyAppNamer {
    static func reliableName(pid: pid_t, processPath: String, bundleID: String?) -> String {
        if let bundleID, let name = name(forBundleID: bundleID) {
            return name
        }
        if pid > 0, let app = NSRunningApplication(processIdentifier: pid),
           app.activationPolicy == .regular,
           let name = app.localizedName?.trimmingCharacters(in: .whitespacesAndNewlines),
           !name.isEmpty {
            return name
        }
        if let name = name(forAppPath: processPath) {
            return name
        }
        return "Unknown app"
    }

    private static func name(forBundleID bundleID: String) -> String? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("."), !isUnreliableIdentifier(trimmed) else { return nil }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed) else { return nil }
        return name(forAppURL: url)
    }

    private static func name(forAppPath path: String) -> String? {
        guard !path.isEmpty else { return nil }
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            if url.pathExtension == "app" {
                return name(forAppURL: url)
            }
            url.deleteLastPathComponent()
        }
        return nil
    }

    private static func name(forAppURL url: URL) -> String? {
        let path = url.path
        if path.contains(".xpc") || path.contains(".appex") || path.contains("/Helpers/") {
            return nil
        }
        if path.hasPrefix("/System/") || path.hasPrefix("/usr/") || path.hasPrefix("/Library/PrivateFrameworks/") {
            return nil
        }
        guard let bundle = Bundle(url: url), bundle.bundleIdentifier != nil else { return nil }
        if bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool == true {
            return nil
        }
        if bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool == true {
            return nil
        }
        let name = FileManager.default.displayName(atPath: path)
            .replacingOccurrences(of: ".app", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private static func isUnreliableIdentifier(_ value: String) -> Bool {
        let lowered = value.lowercased()
        let blocked = [
            "com.apple.corespeech",
            "com.apple.avconferenced",
            "systemsoundserverd",
            "corespeechd",
            "avconferenced",
            "cameracaptured",
            "tccd"
        ]
        return blocked.contains { lowered == $0 || lowered.contains($0) }
    }
}
