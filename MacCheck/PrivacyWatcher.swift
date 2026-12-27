import Foundation

/// Streams camera, microphone, and screen-capture session events from the unified log.
nonisolated final class PrivacyWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.sahajpanchal.MacCheck.privacy")
    private var process: Process?
    private var outputPipe: Pipe?
    private var buffer = Data()
    private var stopping = false
    private var ingestScheduled = false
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
            process = nil
            outputPipe = nil
            buffer.removeAll(keepingCapacity: false)
            ingestScheduled = false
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
            "subsystem == \"com.apple.cmio\" OR subsystem BEGINSWITH \"com.apple.cmio.\" OR subsystem == \"com.apple.TCC\" OR (subsystem == \"com.apple.coremedia\" AND eventMessage CONTAINS \"MXCoreSession\" AND (eventMessage CONTAINS \"recording\" OR eventMessage CONTAINS \"Recording\" OR eventMessage CONTAINS \"going active\" OR eventMessage CONTAINS \"going inactive\")) OR eventMessage CONTAINS \"Microphone in-use state changed: no -> yes\" OR eventMessage CONTAINS \"Microphone in-use state changed: yes -> no\""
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
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            scheduleRestart()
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

        let processPath = (json["processImagePath"] as? String) ?? ""
        let timestamp = date(from: (json["timestamp"] as? String) ?? "")
        let coordinator = coordinator

        if let transition = deviceTransition(message: message, json: json, processPath: processPath, timestamp: timestamp) {
            Task { @MainActor in
                coordinator?.recordPrivacyTransition(transition)
            }
        }
    }

    private func deviceTransition(
        message: String,
        json: [String: Any],
        processPath: String,
        timestamp: Date
    ) -> PrivacyDeviceTransition? {
        if message.contains("backtrace") {
            return nil
        }

        if message.contains("CMIODeviceStartStream") {
            return PrivacyDeviceTransition(
                device: .camera,
                state: .on,
                pid: pid(from: json),
                processPath: processPath,
                bundleID: nil,
                timestamp: timestamp
            )
        }
        if message.contains("CMIODeviceStopStream") {
            return PrivacyDeviceTransition(
                device: .camera,
                state: .off,
                pid: pid(from: json),
                processPath: processPath,
                bundleID: nil,
                timestamp: timestamp
            )
        }

        let bundleID = bundleID(from: message)
        let sessionPID = pid(fromSessionMessage: message) ?? pid(from: json)
        if message.contains("starting recording")
            || (message.contains("going active") && (message.contains("Recording = YES") || message.contains("Category = Record"))) {
            return PrivacyDeviceTransition(
                device: .microphone,
                state: .on,
                pid: sessionPID,
                processPath: processPath,
                bundleID: bundleID,
                timestamp: timestamp
            )
        }
        if message.contains("Microphone in-use state changed: no -> yes") {
            return PrivacyDeviceTransition(
                device: .microphone,
                state: .on,
                pid: 0,
                processPath: "",
                bundleID: nil,
                timestamp: timestamp
            )
        }
        if message.contains("stopping recording")
            || (message.contains("going inactive") && message.contains("Category = Record"))
            || message.contains("Microphone in-use state changed: yes -> no") {
            return PrivacyDeviceTransition(
                device: .microphone,
                state: .off,
                pid: sessionPID,
                processPath: processPath,
                bundleID: bundleID,
                timestamp: timestamp
            )
        }
        return nil
    }

    private func pid(from json: [String: Any]) -> pid_t {
        if let value = json["processID"] as? Int {
            return pid_t(value)
        }
        if let value = json["processID"] as? NSNumber {
            return pid_t(truncating: value)
        }
        return 0
    }

    private func pid(fromSessionMessage message: String) -> pid_t? {
        guard let range = message.range(of: "PID = ") else { return nil }
        let digits = message[range.upperBound...].prefix(while: \.isNumber)
        guard let value = Int32(digits) else { return nil }
        return pid_t(value)
    }

    private func bundleID(from message: String) -> String? {
        guard let range = message.range(of: "BundleID = ") else { return nil }
        let remainder = message[range.upperBound...]
        let value = remainder.prefix { $0 != "," && $0 != ">" }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func date(from timestamp: String) -> Date {
        timestampFormatter.date(from: timestamp) ?? Date()
    }

}
