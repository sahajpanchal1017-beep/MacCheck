import Foundation

enum AlertKind: String, CaseIterable, Identifiable, Sendable {
    case launchItem
    case unsignedInstaller
    case unknownPrivacy
    case criticalThermal
    case lowDisk
    case sustainedCPU
    case sustainedMemory
    case usbVolume
    case unencryptedHTTP
    case crashReport
    case systemLogError
    case seriousThermal
    case batteryDrain
    case lockSession
    case infoEvent
    case authFailure
    case test

    var id: String { rawValue }

    var title: String {
        switch self {
        case .launchItem: return "New LaunchAgents or LaunchDaemons"
        case .unsignedInstaller: return "Unsigned or quarantined installers and scripts"
        case .unknownPrivacy: return "Camera or microphone use by an unknown or unsigned app"
        case .criticalThermal: return "Critical temperature"
        case .lowDisk: return "Low disk space"
        case .sustainedCPU: return "CPU above the threshold for 5 minutes"
        case .sustainedMemory: return "Memory above the threshold for 5 minutes"
        case .usbVolume: return "USB and volume connections"
        case .unencryptedHTTP: return "Unencrypted HTTP"
        case .crashReport: return "Crash reports"
        case .systemLogError: return "System log errors"
        case .seriousThermal: return "Serious temperature"
        case .batteryDrain: return "Battery drain"
        case .lockSession: return "Lock session summaries"
        case .infoEvent: return "Info events"
        case .authFailure: return "Repeated sign-in failures"
        case .test: return "Test alerts"
        }
    }

    var notifiesByDefault: Bool {
        switch self {
        case .launchItem, .unsignedInstaller, .unknownPrivacy, .criticalThermal, .lowDisk, .sustainedCPU, .sustainedMemory:
            return true
        case .usbVolume, .unencryptedHTTP, .crashReport, .systemLogError, .seriousThermal, .batteryDrain, .lockSession, .infoEvent, .authFailure, .test:
            return false
        }
    }

    var isImportant: Bool {
        notifiesByDefault
    }

    var appearsInSettings: Bool {
        self != .test
    }

    static var notifyDefaults: [AlertKind] {
        allCases.filter { $0.notifiesByDefault && $0.appearsInSettings }
    }

    static var quietDefaults: [AlertKind] {
        allCases.filter { !$0.notifiesByDefault && $0.appearsInSettings }
    }
}

enum AlertPreferences {
    static func notificationsEnabled(for kind: AlertKind) -> Bool {
        if kind == .test { return true }
        let key = storageKey(for: kind)
        if UserDefaults.standard.object(forKey: key) == nil {
            return kind.notifiesByDefault
        }
        return UserDefaults.standard.bool(forKey: key)
    }

    static func setNotificationsEnabled(_ enabled: Bool, for kind: AlertKind) {
        UserDefaults.standard.set(enabled, forKey: storageKey(for: kind))
        NotificationCenter.default.post(name: .macCheckAlertPreferencesDidChange, object: nil)
    }

    static func storageKey(for kind: AlertKind) -> String {
        "alertNotify.\(kind.rawValue)"
    }
}

struct IgnoredAlertItem: Identifiable, Codable, Equatable, Sendable {
    var id: String { key }
    let key: String
    let label: String
}

enum AlertIgnoreStore {
    private static let storageKey = "ignoredAlertItems"

    static func items() -> [IgnoredAlertItem] {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return [] }
        return (try? JSONDecoder().decode([IgnoredAlertItem].self, from: data)) ?? []
    }

    static func isIgnored(_ key: String) -> Bool {
        items().contains { $0.key == key }
    }

    static func ignore(key: String, label: String) {
        var current = items()
        guard !current.contains(where: { $0.key == key }) else { return }
        current.append(IgnoredAlertItem(key: key, label: label))
        save(current)
    }

    static func restore(key: String) {
        save(items().filter { $0.key != key })
    }

    private static func save(_ items: [IgnoredAlertItem]) {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
        NotificationCenter.default.post(name: .macCheckAlertPreferencesDidChange, object: nil)
    }
}

extension Notification.Name {
    static let macCheckAlertPreferencesDidChange = Notification.Name("macCheckAlertPreferencesDidChange")
}
