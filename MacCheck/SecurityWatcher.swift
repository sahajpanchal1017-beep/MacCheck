import Darwin
import Foundation

/// Watches user LaunchAgents and diagnostic reports for newly created files.
final class SecurityWatcher {
    private var sources: [DispatchSourceFileSystemObject] = []
    private var knownLaunchAgents: Set<String> = []
    private var knownCrashReports: Set<String> = []
    private var started = false
    private weak var coordinator: AppCoordinator?

    func start(coordinator: AppCoordinator) {
        guard !started else { return }
        started = true
        self.coordinator = coordinator

        let crashReports = homeDirectory.appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)

        knownLaunchAgents = currentLaunchItems()
        knownCrashReports = fileNames(in: crashReports, pathExtension: "ips") ?? []

        for directory in launchItemDirectories() {
            watch(directory) { [weak self] in
                self?.scanLaunchItems()
            }
        }
        watch(crashReports) { [weak self] in
            self?.scanCrashReports()
        }
    }

    private var homeDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    private func watch(_ url: URL, onChange: @escaping @MainActor () -> Void) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return
        }

        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete, .link],
            queue: .main
        )
        source.setEventHandler {
            Task { @MainActor in
                onChange()
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        source.resume()
        sources.append(source)
    }

    private func scanLaunchItems() {
        let current = currentLaunchItems()
        let created = current.subtracting(knownLaunchAgents).sorted()
        knownLaunchAgents = current
        for name in created {
            let isDaemon = name.hasPrefix("LaunchDaemon:")
            let fileName = String(name.split(separator: ":").last ?? Substring(name))
            coordinator?.recordAlert(
                id: "\(isDaemon ? "launchdaemon" : "launchagent")-\(fileName)",
                kind: .launchItem,
                title: "MacCheck Persistence Alert",
                body: "New \(isDaemon ? "LaunchDaemon" : "LaunchAgent") created: \(fileName)",
                ignoreKey: fileName,
                ignoreLabel: fileName
            )
        }
    }

    private func scanCrashReports() {
        let url = homeDirectory.appendingPathComponent("Library/Logs/DiagnosticReports", isDirectory: true)
        let created = newlyCreatedFiles(in: url, pathExtension: "ips", known: &knownCrashReports)
        for name in created {
            coordinator?.recordAlert(
                id: "crash-\(name)",
                kind: .crashReport,
                title: "MacCheck Crash Report",
                body: "New diagnostic report: \(name)",
                ignoreKey: name,
                ignoreLabel: name
            )
        }
    }

    private func launchItemDirectories() -> [URL] {
        [
            homeDirectory.appendingPathComponent("Library/LaunchAgents", isDirectory: true),
            homeDirectory.appendingPathComponent("Library/LaunchDaemons", isDirectory: true),
            URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true),
            URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true)
        ]
    }

    private func currentLaunchItems() -> Set<String> {
        var names: Set<String> = []
        for directory in launchItemDirectories() {
            let prefix = directory.lastPathComponent == "LaunchDaemons" ? "LaunchDaemon" : "LaunchAgent"
            for file in fileNames(in: directory, pathExtension: "plist") ?? [] {
                names.insert("\(prefix):\(file)")
            }
        }
        return names
    }

    private func newlyCreatedFiles(in url: URL, pathExtension: String, known: inout Set<String>) -> [String] {
        guard let current = fileNames(in: url, pathExtension: pathExtension) else { return [] }
        let created = current.subtracting(known).sorted()
        known = current
        return created
    }

    private func fileNames(in url: URL, pathExtension: String) -> Set<String>? {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: []
        ) else {
            return nil
        }

        return Set(urls.compactMap { file -> String? in
            guard file.pathExtension.lowercased() == pathExtension else { return nil }
            let isRegular = (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? true
            return isRegular ? file.lastPathComponent : nil
        })
    }
}
