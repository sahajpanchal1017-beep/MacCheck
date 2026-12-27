import Foundation

struct SystemLogError: Identifiable, Equatable {
    let id: UUID
    var timestamp: String
    let subsystem: String
    let message: String
    let severity: EventSeverity
    var groupKey: String = ""
    var count: Int = 1
}

/// Streams unified-log errors and faults from `/usr/bin/log stream`.
nonisolated final class LogStreamService: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.sahajpanchal.MacCheck.logstream")
    private let authFailureThreshold = 3
    private let authFailureWindow: TimeInterval = 5 * 60

    private var process: Process?
    private var outputPipe: Pipe?
    private var buffer = Data()
    private var stopping = false
    private var ingestScheduled = false
    private var flushScheduled = false
    private var pendingErrors: [SystemLogError] = []
    private var authFailureDates: [Date] = []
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
            pendingErrors.removeAll(keepingCapacity: false)
            ingestScheduled = false
            flushScheduled = false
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
            "--predicate", "messageType == error OR messageType == fault"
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
            guard let entry = parseError(from: line) else { continue }
            record(entry)
        }
    }

    private func parseError(from data: Data) -> SystemLogError? {
        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let messageType = json["messageType"] as? String
        else {
            return nil
        }

        let normalizedType = messageType.lowercased()
        guard normalizedType == "error" || normalizedType == "fault" else {
            return nil
        }

        let timestamp = (json["timestamp"] as? String) ?? ""
        let subsystem = (json["subsystem"] as? String) ?? ""
        let message = (json["eventMessage"] as? String) ?? ""
        guard !message.isEmpty else { return nil }

        let processPath = (json["processImagePath"] as? String) ?? ""
        if isAuthenticationOrSudoFailure(subsystem: subsystem, message: message, processPath: processPath) {
            noteAuthFailure(at: date(from: timestamp))
        }

        return SystemLogError(
            id: UUID(),
            timestamp: timestamp,
            subsystem: subsystem,
            message: message,
            severity: normalizedType == "fault" ? .critical : .error
        )
    }

    private func record(_ entry: SystemLogError) {
        pendingErrors.append(entry)
        if pendingErrors.count > 80 {
            pendingErrors.removeFirst(pendingErrors.count - 50)
        }
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + 0.75) { [weak self] in
            self?.flushPendingErrors()
        }
    }

    private func flushPendingErrors() {
        flushScheduled = false
        let batch = pendingErrors
        pendingErrors.removeAll(keepingCapacity: true)
        guard !batch.isEmpty else { return }
        let coordinator = coordinator
        Task { @MainActor in
            coordinator?.recordSystemErrors(batch)
        }
    }

    private func noteAuthFailure(at date: Date) {
        authFailureDates.append(date)
        let cutoff = date.addingTimeInterval(-authFailureWindow)
        authFailureDates.removeAll { $0 < cutoff }
        guard authFailureDates.count >= authFailureThreshold else { return }

        let count = authFailureDates.count
        let coordinator = coordinator
        Task { @MainActor in
            coordinator?.recordAlert(
                id: "auth-failures",
                kind: .authFailure,
                title: "MacCheck Authentication Failures",
                body: "Repeated authentication or sudo failures detected (\(count) in the last 5 minutes)."
            )
        }
    }

    private func date(from timestamp: String) -> Date {
        timestampFormatter.date(from: timestamp) ?? Date()
    }

    private func isAuthenticationOrSudoFailure(subsystem: String, message: String, processPath: String) -> Bool {
        let processName = (processPath as NSString).lastPathComponent.lowercased()
        let haystack = "\(subsystem) \(message) \(processPath)".lowercased()
        let failureHints = [
            "fail",
            "incorrect",
            "invalid",
            "denied",
            "sorry",
            "not in the sudoers",
            "authentication error"
        ]

        if processName == "sudo" || haystack.contains("sudo") {
            return failureHints.contains { haystack.contains($0) }
        }

        let authPhrases = [
            "authentication failed",
            "authentication failure",
            "failed authentication",
            "auth failed",
            "incorrect password",
            "invalid password",
            "wrong password",
            "login failed",
            "pam_authenticate",
            "authorization failed",
            "unable to authenticate"
        ]
        return authPhrases.contains { haystack.contains($0) }
    }
}
