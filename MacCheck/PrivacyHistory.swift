import AppKit
import Darwin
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
    var displayName: String? = nil
}

struct PrivacyHistoryEntry: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let device: PrivacyDevice
    let appName: String
    let startedAt: Date
    var endedAt: Date?
    var offTimeUnknown: Bool
    var bundleID: String?

    var isActive: Bool { endedAt == nil && !offTimeUnknown }

    init(
        id: UUID,
        device: PrivacyDevice,
        appName: String,
        startedAt: Date,
        endedAt: Date?,
        offTimeUnknown: Bool,
        bundleID: String? = nil
    ) {
        self.id = id
        self.device = device
        self.appName = appName
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.offTimeUnknown = offTimeUnknown
        self.bundleID = bundleID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        device = try container.decode(PrivacyDevice.self, forKey: .device)
        appName = try container.decode(String.self, forKey: .appName)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        endedAt = try container.decodeIfPresent(Date.self, forKey: .endedAt)
        offTimeUnknown = try container.decode(Bool.self, forKey: .offTimeUnknown)
        bundleID = try container.decodeIfPresent(String.self, forKey: .bundleID)
    }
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

struct PrivacyAppIdentity: Sendable {
    let name: String
    let bundleID: String?
    let appPath: String?
}

nonisolated struct PrivacySensorClient: Equatable, Sendable {
    let displayName: String
    let bundleID: String
}

@MainActor
enum PrivacyAppNamer {
    static func identity(
        pid: pid_t,
        processPath: String,
        bundleID: String?,
        displayName: String?
    ) -> PrivacyAppIdentity {
        if let resolved = resolveParentApp(pid: pid, processPath: processPath, bundleID: bundleID) {
            return resolved
        }
        if let bundleID, let resolved = identity(forBundleID: bundleID) {
            return resolved
        }
        if let displayName = plainName(displayName), let bundleID, bundleID.contains(".") {
            return PrivacyAppIdentity(name: displayName, bundleID: bundleID, appPath: appPath(forBundleID: bundleID))
        }
        if let systemName = systemServiceName(bundleID: bundleID, processPath: processPath, displayName: displayName) {
            return PrivacyAppIdentity(name: systemName, bundleID: bundleID, appPath: processPath.isEmpty ? nil : processPath)
        }
        return PrivacyAppIdentity(name: "Unknown app", bundleID: bundleID, appPath: nil)
    }

    static func reliableName(pid: pid_t, processPath: String, bundleID: String?) -> String {
        identity(pid: pid, processPath: processPath, bundleID: bundleID, displayName: nil).name
    }

    static func icon(for entry: PrivacyHistoryEntry) -> NSImage? {
        if let bundleID = entry.bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return nil
    }

    private static func resolveParentApp(pid: pid_t, processPath: String, bundleID: String?) -> PrivacyAppIdentity? {
        if let bundleID, let parentBundle = parentBundleID(fromHelper: bundleID), let resolved = identity(forBundleID: parentBundle) {
            return resolved
        }
        if let path = appBundlePath(from: processPath), !isHelperPath(path), let resolved = identity(forAppPath: path) {
            return resolved
        }

        var currentPID = pid
        var hops = 0
        while currentPID > 1, hops < 8 {
            if let app = NSRunningApplication(processIdentifier: currentPID),
               let url = app.bundleURL,
               let resolved = identity(forAppPath: url.path) {
                return resolved
            }
            let path = processPathForPID(currentPID)
            if let bundlePath = appBundlePath(from: path), !isHelperPath(bundlePath), let resolved = identity(forAppPath: bundlePath) {
                return resolved
            }
            let parent = parentPID(of: currentPID)
            if parent == currentPID { break }
            currentPID = parent
            hops += 1
        }
        return nil
    }

    private static func identity(forBundleID bundleID: String) -> PrivacyAppIdentity? {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("."), !isUnreliableIdentifier(trimmed) else { return nil }
        if let parent = parentBundleID(fromHelper: trimmed), let resolved = identity(forBundleID: parent) {
            return resolved
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: trimmed) else { return nil }
        return identity(forAppPath: url.path)
    }

    private static func identity(forAppPath path: String) -> PrivacyAppIdentity? {
        guard let bundlePath = appBundlePath(from: path) ?? (path.hasSuffix(".app") ? path : nil) else { return nil }
        if isHelperPath(bundlePath) { return nil }
        guard let bundle = Bundle(path: bundlePath) else { return nil }
        let name = plainName(
            bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? FileManager.default.displayName(atPath: bundlePath).replacingOccurrences(of: ".app", with: "")
        )
        guard let name else { return nil }
        return PrivacyAppIdentity(name: name, bundleID: bundle.bundleIdentifier, appPath: bundlePath)
    }

    private static func systemServiceName(bundleID: String?, processPath: String, displayName: String?) -> String? {
        if let displayName = plainName(displayName) {
            return displayName
        }
        let haystack = "\(bundleID ?? "") \(processPath)".lowercased()
        let services: [(String, String)] = [
            ("com.apple.facetime", "FaceTime"),
            ("com.apple.voicememos", "Voice Memos"),
            ("com.apple.photobooth", "Photo Booth"),
            ("com.apple.siri", "Siri"),
            ("com.apple.assistantservices", "Siri"),
            ("com.apple.speech", "Speech"),
            ("com.apple.controlcenter", "Control Center")
        ]
        return services.first { haystack.contains($0.0) }?.1
    }

    private static func parentBundleID(fromHelper bundleID: String) -> String? {
        let lowered = bundleID.lowercased()
        let suffixes = [".helper", ".helper.renderer", ".helper.plugin", ".xpc"]
        for suffix in suffixes where lowered.hasSuffix(suffix) {
            return String(bundleID.dropLast(suffix.count))
        }
        if lowered.contains(".helper") {
            return bundleID.components(separatedBy: ".helper").first
        }
        return nil
    }

    private static func appBundlePath(from path: String) -> String? {
        guard !path.isEmpty else { return nil }
        var url = URL(fileURLWithPath: path)
        while url.path != "/" {
            if url.pathExtension == "app" {
                return url.path
            }
            url.deleteLastPathComponent()
        }
        return nil
    }

    private static func isHelperPath(_ path: String) -> Bool {
        let lowered = path.lowercased()
        return lowered.contains("/helpers/")
            || lowered.contains(".helper.app")
            || lowered.contains("/xpcservices/")
            || lowered.contains(".xpc/")
    }

    private static func appPath(forBundleID bundleID: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path
    }

    private static func plainName(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.replacingOccurrences(of: ".app", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func isUnreliableIdentifier(_ value: String) -> Bool {
        let lowered = value.lowercased()
        let blocked = [
            "com.apple.corespeech",
            "systemsoundserverd",
            "corespeechd",
            "avconferenced",
            "cameracaptured",
            "audioaccessoryd",
            "tccd"
        ]
        return blocked.contains { lowered == $0 || lowered.contains($0) }
    }

    nonisolated static func isUnresolvedCaptureClient(bundleID: String?, processPath: String) -> Bool {
        let haystack = "\(bundleID ?? "") \(processPath)".lowercased()
        let daemons = ["avconferenced", "cameracaptured", "audioaccessoryd", "systemsoundserverd", "corespeech"]
        return daemons.contains { haystack.contains($0) }
    }

    private static func parentPID(of pid: pid_t) -> pid_t {
        var info = proc_bsdinfo()
        let size = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard size > 0 else { return 0 }
        return pid_t(info.pbi_ppid)
    }

    private static func processPathForPID(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "" }
        return utf8String(from: buffer)
    }
}
