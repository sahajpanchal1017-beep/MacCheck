import AppKit
import CoreAudio
import Darwin
import Foundation

nonisolated struct MicrophoneClient: Equatable, Sendable {
    let pid: pid_t
    let bundleID: String?
    let processPath: String
}

nonisolated struct ResolvedMicrophoneClient: Equatable, Sendable {
    let key: String
    let pid: pid_t
    let processPath: String
    let bundleID: String?
    let displayName: String?
}

/// Watches Core Audio process objects for active microphone input.
nonisolated final class MicrophoneInputMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.sahajpanchal.MacCheck.mic-input")
    private weak var coordinator: AppCoordinator?
    private var started = false
    private var stopping = false
    private var knownClients: [pid_t: MicrophoneClient] = [:]
    private var sensorClients: [PrivacySensorClient] = []
    private var emittedKeys: Set<String> = []
    private var pendingUnknown = false
    private var processListListener: AudioObjectPropertyListenerBlock?
    private var inputListeners: [AudioObjectID: AudioObjectPropertyListenerBlock] = [:]
    private var recheckWorkItems: [DispatchWorkItem] = []

    func start(coordinator: AppCoordinator) {
        queue.async { [weak self] in
            guard let self, !self.started else { return }
            self.started = true
            self.stopping = false
            self.coordinator = coordinator
            self.installListenersIfAvailable()
            self.refreshClients(notifyStarts: true)
            self.scheduleRechecks()
        }
    }

    func stop() {
        queue.sync {
            stopping = true
            started = false
            recheckWorkItems.forEach { $0.cancel() }
            recheckWorkItems.removeAll()
            removeListeners()
            knownClients.removeAll()
            sensorClients.removeAll()
            emittedKeys.removeAll()
            pendingUnknown = false
            coordinator = nil
        }
    }

    func recheckSoon() {
        queue.async { [weak self] in
            self?.scheduleRechecks()
        }
    }

    func updateSensorClients(_ clients: [PrivacySensorClient]) {
        queue.async { [weak self] in
            guard let self else { return }
            self.sensorClients = clients
            self.refreshClients(notifyStarts: true)
        }
    }

    private func installListenersIfAvailable() {
        guard processListAvailable() else { return }

        var address = processListAddress()
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let monitor = self else { return }
            monitor.queue.async {
                monitor.refreshClients(notifyStarts: true)
                monitor.scheduleRechecks()
            }
        }
        processListListener = listener
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            queue,
            listener
        )
    }

    private func removeListeners() {
        if let processListListener {
            var address = processListAddress()
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                queue,
                processListListener
            )
        }
        processListListener = nil

        for (objectID, listener) in inputListeners {
            var address = runningInputAddress()
            AudioObjectRemovePropertyListenerBlock(objectID, &address, queue, listener)
        }
        inputListeners.removeAll()
    }

    private func refreshClients(notifyStarts: Bool) {
        guard !stopping else { return }
        let clients = currentInputClients()
        syncInputListeners(for: clients)

        knownClients = Dictionary(uniqueKeysWithValues: clients.map { ($0.pid, $0) })

        let resolved = resolvedClients(from: clients)
        let nextKeys = Set(resolved.map(\.key))
        let started = resolved.filter { !emittedKeys.contains($0.key) }
        let stopped = emittedKeys.subtracting(nextKeys)
        let coordinator = coordinator
        let timestamp = Date()

        if clients.isEmpty {
            pendingUnknown = false
            for key in emittedKeys {
                emit(key: key, client: nil, state: .off, timestamp: timestamp, coordinator: coordinator)
            }
            emittedKeys.removeAll()
            return
        }

        if notifyStarts {
            for client in started {
                emit(key: client.key, client: client, state: .on, timestamp: timestamp, coordinator: coordinator)
                emittedKeys.insert(client.key)
            }
            for key in stopped where key != "unknown" {
                emit(key: key, client: nil, state: .off, timestamp: timestamp, coordinator: coordinator)
                emittedKeys.remove(key)
            }
        }

        if resolved.isEmpty {
            if !pendingUnknown {
                pendingUnknown = true
                scheduleRechecks()
            }
        } else {
            pendingUnknown = false
            if emittedKeys.contains("unknown") {
                emit(key: "unknown", client: nil, state: .off, timestamp: timestamp, coordinator: coordinator)
                emittedKeys.remove("unknown")
            }
        }
    }

    func emitPendingUnknownIfNeeded() {
        queue.async { [weak self] in
            guard let self, self.pendingUnknown, self.emittedKeys.isEmpty, !self.knownClients.isEmpty else { return }
            let coordinator = self.coordinator
            self.emit(key: "unknown", client: nil, state: .on, timestamp: Date(), coordinator: coordinator)
            self.emittedKeys.insert("unknown")
            self.pendingUnknown = false
        }
    }

    private func resolvedClients(from clients: [MicrophoneClient]) -> [ResolvedMicrophoneClient] {
        var resolved: [ResolvedMicrophoneClient] = []
        var sawUnresolvedDaemon = false

        for client in clients {
            if PrivacyAppNamer.isUnresolvedCaptureClient(bundleID: client.bundleID, processPath: client.processPath) {
                sawUnresolvedDaemon = true
                continue
            }
            let key = client.bundleID ?? "pid:\(client.pid)"
            resolved.append(
                ResolvedMicrophoneClient(
                    key: key,
                    pid: client.pid,
                    processPath: client.processPath,
                    bundleID: client.bundleID,
                    displayName: nil
                )
            )
        }

        if sawUnresolvedDaemon || (clients.isEmpty == false && resolved.isEmpty) {
            for sensor in sensorClients {
                resolved.append(
                    ResolvedMicrophoneClient(
                        key: sensor.bundleID,
                        pid: 0,
                        processPath: "",
                        bundleID: sensor.bundleID,
                        displayName: sensor.displayName
                    )
                )
            }
        }

        var unique: [String: ResolvedMicrophoneClient] = [:]
        for client in resolved {
            unique[client.key] = client
        }
        return Array(unique.values)
    }

    private func emit(
        key: String,
        client: ResolvedMicrophoneClient?,
        state: PrivacyDeviceState,
        timestamp: Date,
        coordinator: AppCoordinator?
    ) {
        let transition = PrivacyDeviceTransition(
            device: .microphone,
            state: state,
            pid: client?.pid ?? 0,
            processPath: client?.processPath ?? "",
            bundleID: client?.bundleID ?? (key == "unknown" ? nil : key),
            timestamp: timestamp,
            displayName: client?.displayName ?? (key == "unknown" ? nil : emittedDisplayName(for: key))
        )
        Task { @MainActor in
            coordinator?.recordPrivacyTransition(transition)
        }
    }

    private func emittedDisplayName(for key: String) -> String? {
        sensorClients.first { $0.bundleID == key }?.displayName
    }

    private func scheduleRechecks() {
        recheckWorkItems.forEach { $0.cancel() }
        recheckWorkItems.removeAll()
        for delay in [0.25, 0.7, 1.4] {
            let work = DispatchWorkItem { [weak self] in
                self?.refreshClients(notifyStarts: true)
            }
            recheckWorkItems.append(work)
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
        let unknownWork = DispatchWorkItem { [weak self] in
            self?.emitPendingUnknownIfNeeded()
        }
        recheckWorkItems.append(unknownWork)
        queue.asyncAfter(deadline: .now() + 1.5, execute: unknownWork)
    }

    private func currentInputClients() -> [MicrophoneClient] {
        guard processListAvailable() else { return [] }
        return processObjectIDs().compactMap { objectID in
            guard isRunningInput(objectID), hasInputDevice(objectID) else { return nil }
            let pid = processPID(objectID)
            guard pid > 0 else { return nil }
            return MicrophoneClient(
                pid: pid,
                bundleID: processBundleID(objectID),
                processPath: processPath(for: pid)
            )
        }
    }

    private func syncInputListeners(for clients: [MicrophoneClient]) {
        let liveIDs = Set(processObjectIDs())
        for objectID in liveIDs where inputListeners[objectID] == nil {
            guard propertyAvailable(objectID, selector: kAudioProcessPropertyIsRunningInput) else { continue }
            var address = runningInputAddress()
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                guard let monitor = self else { return }
                monitor.queue.async {
                    monitor.refreshClients(notifyStarts: true)
                    monitor.scheduleRechecks()
                }
            }
            inputListeners[objectID] = listener
            AudioObjectAddPropertyListenerBlock(objectID, &address, queue, listener)
        }

        for objectID in inputListeners.keys where !liveIDs.contains(objectID) {
            if let listener = inputListeners.removeValue(forKey: objectID) {
                var address = runningInputAddress()
                AudioObjectRemovePropertyListenerBlock(objectID, &address, queue, listener)
            }
        }
        _ = clients
    }

    private func processListAvailable() -> Bool {
        var address = processListAddress()
        return AudioObjectHasProperty(AudioObjectID(kAudioObjectSystemObject), &address)
    }

    private func processObjectIDs() -> [AudioObjectID] {
        var address = processListAddress()
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr else {
            return []
        }
        let count = Int(dataSize) / MemoryLayout<AudioObjectID>.size
        guard count > 0 else { return [] }
        var objectIDs = [AudioObjectID](repeating: 0, count: count)
        let status = objectIDs.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &address,
                0,
                nil,
                &dataSize,
                buffer.baseAddress!
            )
        }
        return status == noErr ? objectIDs : []
    }

    private func hasInputDevice(_ objectID: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyDevices,
            mScope: kAudioObjectPropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return true }
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(objectID, &address, 0, nil, &dataSize) == noErr else { return true }
        return dataSize >= UInt32(MemoryLayout<AudioObjectID>.size)
    }

    private func isRunningInput(_ objectID: AudioObjectID) -> Bool {
        guard propertyAvailable(objectID, selector: kAudioProcessPropertyIsRunningInput) else { return false }
        var address = runningInputAddress()
        var value: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &dataSize, &value)
        return status == noErr && value != 0
    }

    private func processPID(_ objectID: AudioObjectID) -> pid_t {
        guard propertyAvailable(objectID, selector: kAudioProcessPropertyPID) else { return 0 }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: pid_t = 0
        var dataSize = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &dataSize, &value)
        return status == noErr ? value : 0
    }

    private func processBundleID(_ objectID: AudioObjectID) -> String? {
        guard propertyAvailable(objectID, selector: kAudioProcessPropertyBundleID) else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyBundleID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: Unmanaged<CFString>?
        var dataSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &dataSize, &value)
        guard status == noErr, let value else { return nil }
        let bundleID = value.takeRetainedValue() as String
        return bundleID.isEmpty ? nil : bundleID
    }

    private func propertyAvailable(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectHasProperty(objectID, &address)
    }

    private func processListAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func runningInputAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyIsRunningInput,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func processPath(for pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "" }
        return utf8String(from: buffer)
    }
}
