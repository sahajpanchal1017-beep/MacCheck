import AppKit
import Darwin
import Foundation
import IOKit
import Security

/// Watches USB accessories, external volumes, and newly arrived installer or script files.
final class HardwareFileGuard {
    private weak var coordinator: AppCoordinator?
    private var started = false
    private var usbArmed = false
    private var notifyPort: IONotificationPortRef?
    private var usbIterators: [io_iterator_t] = []
    private var knownDeviceIDs: Set<UInt64> = []
    private var knownVolumes: Set<String> = []
    private var knownWatchedFiles: [String: Set<String>] = [:]
    private var sources: [DispatchSourceFileSystemObject] = []
    private var mountObserver: NSObjectProtocol?

    func start(coordinator: AppCoordinator) {
        guard !started else { return }
        started = true
        self.coordinator = coordinator

        knownVolumes = mountedVolumePaths()
        startUSBNotifications()
        startVolumeNotifications()
        watchDirectory(downloadsDirectory)
        watchDirectory(temporaryDirectory)
    }

    func stop() {
        if let mountObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(mountObserver)
        }
        mountObserver = nil

        for source in sources {
            source.cancel()
        }
        sources.removeAll()

        for iterator in usbIterators where iterator != 0 {
            IOObjectRelease(iterator)
        }
        usbIterators.removeAll()

        if let notifyPort {
            IONotificationPortDestroy(notifyPort)
        }
        notifyPort = nil
        started = false
        usbArmed = false
    }

    func ejectVolume(at path: String) -> Bool {
        let url = URL(fileURLWithPath: path)
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            coordinator?.recordEvent(
                severity: .info,
                source: "Hardware Guard",
                message: "Ejected \(url.lastPathComponent)."
            )
            return true
        } catch {
            coordinator?.recordEvent(
                severity: .warning,
                source: "Hardware Guard",
                message: "Could not eject \(url.lastPathComponent): \(error.localizedDescription)"
            )
            return false
        }
    }

    private var downloadsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
    }

    private var temporaryDirectory: URL {
        URL(fileURLWithPath: "/tmp", isDirectory: true).resolvingSymlinksInPath()
    }

    private func startUSBNotifications() {
        let port = IONotificationPortCreate(kIOMainPortDefault)
        notifyPort = port
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for className in ["IOUSBHostDevice", "IOUSBDevice"] {
            guard let matching = IOServiceMatching(className) else { continue }
            var iterator: io_iterator_t = 0
            let result = IOServiceAddMatchingNotification(
                port,
                kIOFirstMatchNotification,
                matching,
                usbDeviceMatched,
                refcon,
                &iterator
            )
            guard result == KERN_SUCCESS else { continue }
            usbIterators.append(iterator)
            consumeUSBDevices(iterator, alert: false)
        }
        usbArmed = true
    }

    fileprivate func handleUSBMatch(_ iterator: io_iterator_t) {
        consumeUSBDevices(iterator, alert: usbArmed)
    }

    private func consumeUSBDevices(_ iterator: io_iterator_t, alert: Bool) {
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)
            let inserted = knownDeviceIDs.insert(entryID).inserted
            guard alert, inserted else { continue }

            let name = usbDeviceName(service)
            coordinator?.recordAlert(
                id: "usb-\(entryID)",
                kind: .usbVolume,
                title: "MacCheck Hardware Alert",
                body: "USB accessory connected: \(name)",
                ignoreKey: name,
                ignoreLabel: name
            )
        }
    }

    private func usbDeviceName(_ service: io_service_t) -> String {
        if let product = registryString(service, key: "USB Product Name") ?? registryString(service, key: "kUSBProductString") {
            return product
        }
        var name = [CChar](repeating: 0, count: 128)
        if IORegistryEntryGetName(service, &name) == KERN_SUCCESS {
            let resolved = utf8String(from: name)
            if !resolved.isEmpty { return resolved }
        }
        return "Unknown USB device"
    }

    private func registryString(_ service: io_service_t, key: String) -> String? {
        guard let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        let text = value as? String
        return (text?.isEmpty == false) ? text : nil
    }

    private func startVolumeNotifications() {
        mountObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didMountNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let volumeURL = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            let guardian = self
            Task { @MainActor in
                guardian?.handleMountedVolume(volumeURL)
            }
        }
    }

    private func handleMountedVolume(_ url: URL?) {
        guard let url else { return }
        let path = url.path
        guard knownVolumes.insert(path).inserted else { return }
        guard isExternalVolume(url) else { return }

        let name = volumeName(url)
        coordinator?.recordAlert(
            id: "volume-\(path)",
            kind: .usbVolume,
            title: "MacCheck Hardware Alert",
            body: "External volume mounted: \(name)",
            ejectPath: path,
            ignoreKey: name,
            ignoreLabel: name
        )
    }

    private func mountedVolumePaths() -> Set<String> {
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeNameKey], options: []) ?? []
        return Set(urls.map(\.path))
    }

    private func isExternalVolume(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [
            .volumeIsInternalKey,
            .volumeIsRemovableKey,
            .volumeIsEjectableKey,
            .volumeIsRootFileSystemKey
        ])
        if values?.volumeIsRootFileSystem == true { return false }
        if values?.volumeIsInternal == true && values?.volumeIsRemovable != true && values?.volumeIsEjectable != true {
            return false
        }
        return url.path.hasPrefix("/Volumes/") || values?.volumeIsRemovable == true || values?.volumeIsEjectable == true
    }

    private func volumeName(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.volumeNameKey])
        if let name = values?.volumeName, !name.isEmpty {
            return name
        }
        return url.lastPathComponent
    }

    private func watchDirectory(_ url: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return
        }

        knownWatchedFiles[url.path] = matchingFiles(in: url)
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete, .link, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.scanWatchedDirectory(url)
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        source.resume()
        sources.append(source)
    }

    private func scanWatchedDirectory(_ url: URL) {
        let current = matchingFiles(in: url)
        let previous = knownWatchedFiles[url.path] ?? []
        let created = current.subtracting(previous).sorted()
        knownWatchedFiles[url.path] = current

        for name in created {
            inspectNewFile(url.appendingPathComponent(name))
        }
    }

    private func matchingFiles(in url: URL) -> Set<String> {
        let watchedExtensions: Set<String> = ["dmg", "pkg", "sh", "command"]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return Set(files.compactMap { file in
            guard watchedExtensions.contains(file.pathExtension.lowercased()) else { return nil }
            let isRegular = (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? true
            return isRegular ? file.lastPathComponent : nil
        })
    }

    private func inspectNewFile(_ url: URL) {
        let signature = ProcessSignature.status(forPath: url.path)
        let quarantined = hasQuarantineAttribute(url.path)
        let kind = fileKind(url)
        let quarantineText = quarantined ? "quarantined" : "not quarantined"

        if signature != "Unsigned" && !quarantined {
            coordinator?.recordAlert(
                id: "file-info-\(url.path)",
                kind: .infoEvent,
                title: "File Guard",
                body: "New \(kind) \(url.lastPathComponent) is \(signature.lowercased()) and \(quarantineText).",
                severity: .info,
                ignoreKey: url.lastPathComponent,
                ignoreLabel: url.lastPathComponent
            )
            return
        }
        coordinator?.recordAlert(
            id: "unsigned-file-\(url.path)",
            kind: .unsignedInstaller,
            title: "MacCheck File Guard",
            body: "\(signature == "Unsigned" ? "Unsigned" : "Quarantined") \(kind) arrived: \(url.lastPathComponent).",
            ignoreKey: url.lastPathComponent,
            ignoreLabel: url.lastPathComponent
        )
    }

    private func fileKind(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "dmg", "pkg": return "installer"
        case "sh", "command": return "script"
        default: return "file"
        }
    }

    private func hasQuarantineAttribute(_ path: String) -> Bool {
        let size = getxattr(path, "com.apple.quarantine", nil, 0, 0, 0)
        return size > 0
    }
}

nonisolated private func usbDeviceMatched(refcon: UnsafeMutableRawPointer?, iterator: io_iterator_t) {
    guard let refcon else { return }
    let guardian = Unmanaged<HardwareFileGuard>.fromOpaque(refcon).takeUnretainedValue()
    MainActor.assumeIsolated {
        guardian.handleUSBMatch(iterator)
    }
}
