import Foundation

enum SecurityCheckState: String, Sendable {
    case on = "On"
    case off = "Off"
    case unknown = "Unknown"
}

struct SecurityCheckItem: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let state: SecurityCheckState
    let explanation: String
}

/// Reads FileVault, Gatekeeper, SIP, and firewall state from system tools.
nonisolated enum SecurityCheckupScanner {
    static func scan() -> [SecurityCheckItem] {
        [
            fileVault(),
            gatekeeper(),
            sip(),
            firewall()
        ]
    }

    private static func fileVault() -> SecurityCheckItem {
        let output = run("/usr/bin/fdesetup", ["status"])
        let lowered = output?.lowercased() ?? ""
        if lowered.contains("filevault is on") {
            return SecurityCheckItem(name: "FileVault", state: .on, explanation: "The startup disk is encrypted.")
        }
        if lowered.contains("filevault is off") {
            return SecurityCheckItem(name: "FileVault", state: .off, explanation: "The startup disk is not encrypted.")
        }
        return unknown("FileVault")
    }

    private static func gatekeeper() -> SecurityCheckItem {
        let output = run("/usr/sbin/spctl", ["--status"])
        let lowered = output?.lowercased() ?? ""
        if lowered.contains("assessments enabled") {
            return SecurityCheckItem(name: "Gatekeeper", state: .on, explanation: "macOS checks apps before they open.")
        }
        if lowered.contains("assessments disabled") {
            return SecurityCheckItem(name: "Gatekeeper", state: .off, explanation: "App signature checks are turned off.")
        }
        return unknown("Gatekeeper")
    }

    private static func sip() -> SecurityCheckItem {
        let output = run("/usr/bin/csrutil", ["status"])
        let lowered = output?.lowercased() ?? ""
        if lowered.contains("status: enabled") {
            return SecurityCheckItem(name: "SIP", state: .on, explanation: "System files are protected from modification.")
        }
        if lowered.contains("status: disabled") {
            return SecurityCheckItem(name: "SIP", state: .off, explanation: "System Integrity Protection is disabled.")
        }
        return unknown("SIP")
    }

    private static func firewall() -> SecurityCheckItem {
        let output = run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"])
        let lowered = output?.lowercased() ?? ""
        if lowered.contains("firewall is enabled") || lowered.contains("state = 1") || lowered.contains("state = 2") {
            return SecurityCheckItem(name: "Firewall", state: .on, explanation: "Incoming connections are filtered.")
        }
        if lowered.contains("firewall is disabled") || lowered.contains("state = 0") {
            return SecurityCheckItem(name: "Firewall", state: .off, explanation: "The application firewall is turned off.")
        }
        return unknown("Firewall")
    }

    private static func unknown(_ name: String) -> SecurityCheckItem {
        SecurityCheckItem(name: name, state: .unknown, explanation: "MacCheck could not read this setting.")
    }

    private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}
