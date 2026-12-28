import Foundation

/// Streams Control Center sensor-indicator logs and attributes camera use.
/// Microphone attribution is handled separately by Core Audio process objects.
nonisolated final class PrivacyWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.sahajpanchal.MacCheck.privacy")
    private var process: Process?
    private var seedProcess: Process?
    private var outputPipe: Pipe?
    private var buffer = Data()
    private var stopping = false
    private var ingestScheduled = false
    private var activeCameraClients: [String: SensorClient] = [:]
    private var activeMicrophoneClients: [String: SensorClient] = [:]
    private weak var coordinator: AppCoordinator?
    private let timestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSSSSSZ"
        return formatter
    }()

    func start(coordinator: AppCoordinator) {
        queue.sync {
            self.coordinator = coordinator
            stopping = false
        }
        queue.async { [weak self] in
            self?.launchStream()
        }
    }

    func stop() {
        queue.sync {
            stopping = true
            outputPipe?.fileHandleForReading.readabilityHandler = nil
            if process?.isRunning == true {
                process?.terminate()
            }
            if seedProcess?.isRunning == true {
                seedProcess?.terminate()
            }
            process = nil
            seedProcess = nil
            outputPipe = nil
            buffer.removeAll(keepingCapacity: false)
            ingestScheduled = false
            activeCameraClients.removeAll()
            activeMicrophoneClients.removeAll()
        }
    }

    private func launchStream() {
        guard process?.isRunning != true else { return }

        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "stream",
            "--style", "ndjson",
            "--predicate",
            "subsystem == \"com.apple.controlcenter\" AND category == \"sensor-indicators\""
        ]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] _ in
            guard let self else { return }
            self.queue.async {
                self.handleStreamEnded()
            }
        }

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            self.queue.async {
                if data.isEmpty {
                    self.handleStreamEnded()
                } else {
                    self.buffer.append(data)
                    self.scheduleIngest()
                }
            }
        }

        do {
            try process.run()
            self.process = process
            self.outputPipe = pipe
            seedCurrentAttributions()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            scheduleRestart()
        }
    }

    private func seedCurrentAttributions() {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        process.arguments = [
            "show",
            "--last", "2m",
            "--style", "ndjson",
            "--predicate",
            "subsystem == \"com.apple.controlcenter\" AND category == \"sensor-indicators\""
        ]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        seedProcess = process
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let watcher = self else { return }
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                watcher.queue.async {
                    guard !watcher.stopping else { return }
                    watcher.seedProcess = nil
                    var lastLine: Data?
                    var buffer = data
                    for line in NDJSONLineBuffer.extractLines(from: &buffer) {
                        if let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                           let message = json["eventMessage"] as? String,
                           message.hasPrefix("Sorted active attributions from SystemStatus update:") {
                            lastLine = line
                        }
                    }
                    if let lastLine {
                        watcher.handle(lastLine)
                    }
                }
            } catch {
                watcher.queue.async {
                    watcher.seedProcess = nil
                }
            }
        }
    }

    private func handleStreamEnded() {
        outputPipe?.fileHandleForReading.readabilityHandler = nil
        process = nil
        outputPipe = nil
        buffer.removeAll(keepingCapacity: true)
        ingestScheduled = false
        scheduleRestart()
    }

    private func scheduleRestart() {
        guard !stopping else { return }
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.stopping else { return }
            self.launchStream()
        }
    }

    private func scheduleIngest() {
        guard !ingestScheduled else { return }
        ingestScheduled = true
        queue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.ingestScheduled = false
            self.ingestBufferedLines()
        }
    }

    private func ingestBufferedLines() {
        if buffer.count > 2_000_000 {
            buffer.removeAll(keepingCapacity: true)
            return
        }

        for line in NDJSONLineBuffer.extractLines(from: &buffer) {
            handle(line)
        }
    }

    private func handle(_ data: Data) {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let message = json["eventMessage"] as? String,
            !message.isEmpty
        else {
            return
        }

        guard message.hasPrefix("Sorted active attributions from SystemStatus update:") else {
            return
        }

        let timestamp = date(from: (json["timestamp"] as? String) ?? "")
        applyCameraClients(sensorClients(in: message, kind: "cam"), timestamp: timestamp)
        applyMicrophoneClients(sensorClients(in: message, kind: "mic"))
    }

    private func applyCameraClients(_ clients: [SensorClient], timestamp: Date) {
        let next = Dictionary(uniqueKeysWithValues: clients.map { ($0.key, $0) })
        let started = next.filter { activeCameraClients[$0.key] == nil }
        let stopped = activeCameraClients.filter { next[$0.key] == nil }
        activeCameraClients = next
        let coordinator = coordinator

        for client in started.values {
            emit(device: .camera, state: .on, client: client, timestamp: timestamp, coordinator: coordinator)
        }
        for client in stopped.values {
            emit(device: .camera, state: .off, client: client, timestamp: timestamp, coordinator: coordinator)
        }
    }

    private func applyMicrophoneClients(_ clients: [SensorClient]) {
        let next = Dictionary(uniqueKeysWithValues: clients.map { ($0.key, $0) })
        guard next != activeMicrophoneClients else { return }
        activeMicrophoneClients = next
        let published = next.values.map {
            PrivacySensorClient(displayName: $0.displayName, bundleID: $0.bundleID)
        }
        let coordinator = coordinator
        Task { @MainActor in
            coordinator?.updateSensorMicrophoneClients(published)
        }
    }

    private func emit(
        device: PrivacyDevice,
        state: PrivacyDeviceState,
        client: SensorClient,
        timestamp: Date,
        coordinator: AppCoordinator?
    ) {
        let transition = PrivacyDeviceTransition(
            device: device,
            state: state,
            pid: 0,
            processPath: "",
            bundleID: client.bundleID,
            timestamp: timestamp,
            displayName: client.displayName
        )
        Task { @MainActor in
            coordinator?.recordPrivacyTransition(transition)
        }
    }

    private func sensorClients(in message: String, kind: String) -> [SensorClient] {
        let pattern = "\\[\(kind)\\] ([^\\[\\]]+?) \\(([^)]+)\\)"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(message.startIndex..<message.endIndex, in: message)
        return regex.matches(in: message, range: range).compactMap { match in
            guard
                let nameRange = Range(match.range(at: 1), in: message),
                let bundleRange = Range(match.range(at: 2), in: message)
            else {
                return nil
            }
            let displayName = String(message[nameRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let bundleID = String(message[bundleRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !displayName.isEmpty, !bundleID.isEmpty else { return nil }
            return SensorClient(displayName: displayName, bundleID: bundleID)
        }
    }

    private func date(from timestamp: String) -> Date {
        timestampFormatter.date(from: timestamp) ?? Date()
    }
}

nonisolated private struct SensorClient: Equatable {
    let displayName: String
    let bundleID: String

    var key: String { bundleID }
}
