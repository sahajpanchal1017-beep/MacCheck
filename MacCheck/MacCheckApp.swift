import SwiftUI
import Combine
import UserNotifications
import Security
import Darwin
import Charts
import AppKit
import UniformTypeIdentifiers

@MainActor
final class AppCoordinator: ObservableObject {
    @Published var cpuUsage: Double = 0.0
    @Published var usedMemoryGB: Double = 0.0
    @Published var totalMemoryGB: Double = 0.0
    @Published var topProcessName: String = "—"
    @Published var topProcessPID: pid_t = 0
    @Published var topProcessCPU: Double = 0.0
    @Published var topProcessSignature: String = "—"

    private var checkedSignaturePID: pid_t = 0
    private var checkedSignaturePath: String = ""
    @Published var thermalState: String = "Nominal"
    @Published var vitalSamples: [VitalSample] = []
    @Published var flightSamples: [FlightSample] = []
    @Published var openApps: [AppImpact] = []
    @Published var sleepAssertions: [SleepAssertion] = []
    @Published var securityChecks: [SecurityCheckItem] = [
        SecurityCheckItem(name: "FileVault", state: .unknown, explanation: "Checking FileVault…"),
        SecurityCheckItem(name: "Gatekeeper", state: .unknown, explanation: "Checking Gatekeeper…"),
        SecurityCheckItem(name: "SIP", state: .unknown, explanation: "Checking SIP…"),
        SecurityCheckItem(name: "Firewall", state: .unknown, explanation: "Checking the firewall…")
    ]
    @Published var eventLog: [EventLogEntry] = []
    @Published var systemErrors: [SystemLogError] = []
    @Published var hasActiveAlert: Bool = false
    @Published var ignoredAlertItems: [IgnoredAlertItem] = AlertIgnoreStore.items()
    var alertsTabVisible = false
    @Published var isScreenLocked: Bool = false
    @Published var lockStartTime: Date?
    @Published var peakLockedCPU: Double = 0
    @Published var lockedEventCount: Int = 0
    @Published var lockSessionSummary: String?

    var lockSummaryText: String? { lockSessionSummary }

    @Published var downloadSpeedText: String = "—"
    @Published var uploadSpeedText: String = "—"
    @Published var batterySummaryText: String = "—"
    @Published var hasBattery = true
    @Published var batteryPercent: Double?
    @Published var alertsMutedUntil: Date?
    @Published var storageSnapshot = StorageSnapshot.checking
    @Published var isStorageScanRunning = false
    @Published var privacyHistory: [PrivacyHistoryEntry] = []
    @Published var bluetoothBatterySnapshot = BluetoothBatterySnapshot.checking
    @Published var isBluetoothBatteryScanRunning = false
    @Published var weeklyReport = WeeklyReport.empty
    @Published var weeklyReportExportMessage: String?

    var cameraIsOn: Bool {
        privacyHistory.contains { $0.device == .camera && $0.isActive }
    }

    var microphoneIsOn: Bool {
        privacyHistory.contains { $0.device == .microphone && $0.isActive }
    }

    var areNonCriticalAlertsMuted: Bool {
        guard let alertsMutedUntil else { return false }
        return alertsMutedUntil > Date()
    }

    @AppStorage("cpuThreshold") private var cpuThreshold: Double = 85.0
    @AppStorage("ramThreshold") private var ramThreshold: Double = 85.0

    private let statsMonitor = StatsMonitor()
    private let networkBatteryMonitor = NetworkBatteryMonitor()
    private let securityWatcher = SecurityWatcher()
    private let hardwareFileGuard = HardwareFileGuard()
    private let logStreamService = LogStreamService()
    private let privacyWatcher = PrivacyWatcher()
    private let microphoneInputMonitor = MicrophoneInputMonitor()
    private var consecutiveHighCPUTicks = 0
    private var consecutiveHighRAMTicks = 0
    private var lastAlertTimes: [String: Date] = [:]
    private var timer: Timer?
    private var openAppsRefresh: Task<Void, Never>?
    private var networkBatteryRefresh: Task<Void, Never>?
    private var lastPortScan = Date.distantPast
    private var lastSecurityCheck = Date.distantPast
    private var securityCheckRefresh: Task<Void, Never>?
    private var lastStorageCheck = Date.distantPast
    private var storageRefresh: Task<Void, Never>?
    private var lastBluetoothBatteryCheck = Date.distantPast
    private var bluetoothBatteryRefresh: Task<Void, Never>?
    private var weeklySummaries: [DailySummary] = []
    private var weeklySummariesDirty = false
    private var lastWeeklyFlush = Date.distantPast
    private var sleepAssertionRefresh: Task<Void, Never>?
    private var lastFlightSampleDate = Date.distantPast
    private var highDrainStarted: Date?
    private var activityToken: NSObjectProtocol?
    private var lockedThermalWarning = false
    private var lockObservers: [NSObjectProtocol] = []
    private var didStartMonitoring = false
    private var pollInFlight = false
    var isPopoverVisible = false
    
    init() {
        startMonitoring()
    }
    
    func startMonitoring() {
        guard !didStartMonitoring else { return }
        didStartMonitoring = true
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            let weakSelf = self
            Task { @MainActor in weakSelf?.checkThermalState() }
        }
        
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "Continuous system and security telemetry"
        )

        let pollTimer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            let weakSelf = self
            Task { @MainActor in weakSelf?.pollSystem() }
        }
        pollTimer.tolerance = 0.2
        RunLoop.main.add(pollTimer, forMode: .common)
        timer = pollTimer

        securityWatcher.start(coordinator: self)
        hardwareFileGuard.start(coordinator: self)
        logStreamService.start(coordinator: self)
        privacyWatcher.start(coordinator: self)
        microphoneInputMonitor.start(coordinator: self)
        NotificationCenter.default.addObserver(forName: .macCheckSendTestAlert, object: nil, queue: .main) { [weak self] _ in
            let weakSelf = self
            Task { @MainActor in
                weakSelf?.recordAlert(
                    id: "test",
                    kind: .test,
                    title: "MacCheck Active",
                    body: "System monitoring and security alerts are running.",
                    severity: .info
                )
            }
        }
        loadPrivacyHistory()
        refreshSecurityCheckup()
        refreshStorageCheck()
        refreshBluetoothBatteries()
        loadWeeklyReport()
        observeLockState()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            let weakSelf = self
            Task { @MainActor in
                weakSelf?.hardwareFileGuard.stop()
                weakSelf?.logStreamService.stop()
                weakSelf?.privacyWatcher.stop()
                weakSelf?.microphoneInputMonitor.stop()
                weakSelf?.flushWeeklyReport()
                weakSelf?.timer?.invalidate()
                weakSelf?.timer = nil
                if let token = weakSelf?.activityToken {
                    ProcessInfo.processInfo.endActivity(token)
                    weakSelf?.activityToken = nil
                }
            }
        }
    }

    private func observeLockState() {
        let lockedNames = [
            Notification.Name("com.apple.screenIsLocked"),
            NSWorkspace.sessionDidResignActiveNotification
        ]
        let unlockedNames = [
            Notification.Name("com.apple.screenIsUnlocked"),
            NSWorkspace.sessionDidBecomeActiveNotification
        ]

        for name in lockedNames {
            let center: NotificationCenter = name == NSWorkspace.sessionDidResignActiveNotification
                ? NSWorkspace.shared.notificationCenter
                : DistributedNotificationCenter.default()
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                let weakSelf = self
                Task { @MainActor in weakSelf?.handleScreenLocked() }
            }
            lockObservers.append(observer)
        }

        for name in unlockedNames {
            let center: NotificationCenter = name == NSWorkspace.sessionDidBecomeActiveNotification
                ? NSWorkspace.shared.notificationCenter
                : DistributedNotificationCenter.default()
            let observer = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                let weakSelf = self
                Task { @MainActor in weakSelf?.handleScreenUnlocked() }
            }
            lockObservers.append(observer)
        }
    }

    private func handleScreenLocked() {
        guard !isScreenLocked else { return }
        isScreenLocked = true
        lockStartTime = Date()
        peakLockedCPU = cpuUsage
        lockedEventCount = 0
        lockedThermalWarning = false
        recordEvent(
            severity: .info,
            source: "Lock Screen",
            message: "Mac locked. Telemetry and security monitoring are still running."
        )
    }

    private func handleScreenUnlocked() {
        guard isScreenLocked else { return }
        isScreenLocked = false

        let started = lockStartTime ?? Date()
        let elapsed = max(0, Date().timeIntervalSince(started))
        let durationText: String
        if elapsed >= 3600 {
            let hours = Int(elapsed) / 3600
            let minutes = (Int(elapsed) % 3600) / 60
            durationText = minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        } else if elapsed >= 60 {
            durationText = "\(Int(elapsed / 60))m"
        } else {
            durationText = "\(Int(elapsed))s"
        }

        let summary = "Lock Session Summary (\(durationText)): Peak CPU \(Int(peakLockedCPU.rounded()))%, \(lockedEventCount) alerts"
        lockSessionSummary = summary
        recordAlert(
            id: "lock-session",
            kind: .lockSession,
            title: "Lock Screen",
            body: summary,
            severity: lockedEventCount > 0 || lockedThermalWarning ? .warning : .info
        )

        lockStartTime = nil
    }

    func dismissLockSessionSummary() {
        lockSessionSummary = nil
    }
    
    private func checkThermalState() {
        let state = ProcessInfo.processInfo.thermalState
        switch state {
        case .nominal: thermalState = "Nominal"
        case .fair: thermalState = "Fair"
        case .serious:
            thermalState = "Serious"
            if isScreenLocked { lockedThermalWarning = true }
            recordAlert(
                id: "thermal-serious",
                kind: .seriousThermal,
                title: "MacCheck Thermal Warning",
                body: "Mac temperature is elevated. Check heavy background apps.",
                severity: .warning
            )
        case .critical:
            thermalState = "Critical"
            if isScreenLocked { lockedThermalWarning = true }
            recordAlert(
                id: "thermal-critical",
                kind: .criticalThermal,
                title: "MacCheck Critical Heat Alert",
                body: "macOS is throttling performance due to heat.",
                severity: .critical
            )
        @unknown default: thermalState = "Unknown"
        }
    }
    
    private func pollSystem() {
        guard !pollInFlight else { return }
        pollInFlight = true
        checkThermalState()
        refreshNetworkAndBattery()
        refreshSecurityCheckup()
        refreshStorageCheck()
        refreshBluetoothBatteries()
        flushWeeklyReportIfNeeded()

        let monitor = statsMonitor
        Task { @MainActor in
            let sample = await Task.detached(priority: .utility) {
                monitor.sample()
            }.value
            self.applySystemSample(sample)
            self.pollInFlight = false
        }
    }

    private func applySystemSample(_ sample: SystemSample) {
        usedMemoryGB = sample.usedMemoryGB
        totalMemoryGB = sample.totalMemoryGB
        topProcessName = sample.topProcessName
        topProcessPID = sample.topProcessPID
        topProcessCPU = sample.topProcessCPU
        recordWeeklyTopProcess(name: sample.topProcessName, cpu: sample.topProcessCPU)
        refreshTopProcessSignature(pid: sample.topProcessPID, path: sample.topProcessPath)
        if isPopoverVisible {
            refreshOpenApps(totalRAMGB: sample.totalMemoryGB)
            refreshSleepAssertions()
        }

        guard let cpuUsage = sample.cpuUsage else { return }
        self.cpuUsage = cpuUsage
        if isScreenLocked {
            peakLockedCPU = max(peakLockedCPU, cpuUsage)
        }
        appendVitalSample(cpu: cpuUsage, ramGB: sample.usedMemoryGB, totalRAMGB: sample.totalMemoryGB)
        appendFlightSample(cpu: cpuUsage, ramGB: sample.usedMemoryGB, totalRAMGB: sample.totalMemoryGB)

        // 150 ticks at the 2-second poll interval is 5 minutes above the threshold.
        if cpuUsage > cpuThreshold {
            if consecutiveHighCPUTicks < 150 {
                consecutiveHighCPUTicks += 1
            }
            if consecutiveHighCPUTicks >= 150 {
                let process = topProcessPID > 0 ? topProcessName : "an unknown app"
                recordAlert(
                    id: "cpu",
                    kind: .sustainedCPU,
                    title: "MacCheck High CPU",
                    body: "CPU has stayed above \(Int(cpuThreshold))% for 5 minutes. Highest app: \(process).",
                    ignoreKey: process,
                    ignoreLabel: process
                )
            }
        } else {
            consecutiveHighCPUTicks = 0
        }

        let ramPercent = totalMemoryGB > 0 ? (usedMemoryGB / totalMemoryGB) * 100 : 0
        if ramPercent > ramThreshold {
            if consecutiveHighRAMTicks < 150 {
                consecutiveHighRAMTicks += 1
            }
            if consecutiveHighRAMTicks >= 150 {
                recordAlert(
                    id: "ram",
                    kind: .sustainedMemory,
                    title: "MacCheck High Memory",
                    body: "Memory has stayed above \(Int(ramThreshold))% for 5 minutes. The Mac may start slowing down as memory is compressed."
                )
            }
        } else {
            consecutiveHighRAMTicks = 0
        }
    }
    
    private func refreshNetworkAndBattery() {
        networkBatteryRefresh?.cancel()
        let shouldScanPorts = Date().timeIntervalSince(lastPortScan) >= 15
        if shouldScanPorts {
            lastPortScan = Date()
        }
        let monitor = networkBatteryMonitor
        networkBatteryRefresh = Task { @MainActor in
            let sample = await Task.detached(priority: .utility) {
                monitor.sample()
            }.value
            guard !Task.isCancelled else { return }
            applyNetworkBatterySample(sample)

            guard shouldScanPorts else { return }
            let hits = await Task.detached(priority: .utility) {
                monitor.scanCleartextHTTP()
            }.value
            guard !Task.isCancelled else { return }
            for hit in hits {
                recordAlert(
                    id: "http80-\(hit.processName)",
                    kind: .unencryptedHTTP,
                    title: "MacCheck Unencrypted HTTP",
                    body: "\(hit.processName) opened an unencrypted HTTP connection to \(hit.remoteEndpoint).",
                    ignoreKey: hit.processName,
                    ignoreLabel: hit.processName
                )
            }
        }
    }

    private func applyNetworkBatterySample(_ sample: NetworkBatterySample) {
        downloadSpeedText = NetworkBatteryMonitor.formatSpeed(sample.downloadBytesPerSecond)
        uploadSpeedText = NetworkBatteryMonitor.formatSpeed(sample.uploadBytesPerSecond)

        hasBattery = sample.hasBattery
        batteryPercent = sample.batteryPercent
        if sample.hasBattery {
            let watts = String(format: "%.1fW", abs(sample.wattage))
            let health = sample.healthPercent.map { "\(Int($0.rounded()))%" } ?? "—%"
            let cycles = sample.cycleCount.map(String.init) ?? "—"
            batterySummaryText = "\(watts) · \(health) · \(cycles)"
            recordWeeklyBattery(health: sample.healthPercent, cycles: sample.cycleCount)
        } else {
            batterySummaryText = "No battery"
        }

        let dischargeWatts = sample.wattage < 0 ? -sample.wattage : 0
        if !sample.isPluggedIn && dischargeWatts > 25 {
            if highDrainStarted == nil {
                highDrainStarted = Date()
            }
            if let started = highDrainStarted, Date().timeIntervalSince(started) >= 60 {
                recordAlert(
                    id: "battery-drain",
                    kind: .batteryDrain,
                    title: "MacCheck High Battery Drain",
                    body: String(format: "Battery drain has stayed above 25W for 60 seconds while unplugged (%.1fW).", dischargeWatts)
                )
            }
        } else {
            highDrainStarted = nil
        }
    }

    func refreshPopoverDetails() {
        refreshOpenApps(totalRAMGB: totalMemoryGB)
        refreshSleepAssertions()
        refreshSecurityCheckup()
        refreshStorageCheck()
        refreshBluetoothBatteries()
    }

    func loadWeeklyReport() {
        weeklySummaries = WeeklyReportStore.prune(WeeklyReportStore.load())
        WeeklyReportStore.save(weeklySummaries)
        weeklyReport = WeeklyReportBuilder.report(from: weeklySummaries)
        weeklySummariesDirty = false
        lastWeeklyFlush = Date()
    }

    func refreshWeeklyReport() {
        weeklyReport = WeeklyReportBuilder.report(from: weeklySummaries)
    }

    func exportWeeklyReportPDF() {
        flushWeeklyReport()
        refreshWeeklyReport()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "MacCheck Weekly Report.pdf"
        panel.title = "Export Weekly Report"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let data = WeeklyReportPDF.data(for: weeklyReport)
        do {
            try data.write(to: url, options: .atomic)
            weeklyReportExportMessage = "Saved \(url.lastPathComponent)."
        } catch {
            weeklyReportExportMessage = "MacCheck could not save the PDF."
        }
    }

    private func recordWeeklyAlert(source: String) {
        updateTodaySummary { summary in
            summary.alertCount += 1
            summary.alertsBySource[source, default: 0] += 1
        }
        flushWeeklyReport()
    }

    private func recordWeeklyTopProcess(name: String, cpu: Double) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "—" else { return }
        updateTodaySummary { summary in
            summary.appSampleCounts[trimmed, default: 0] += 1
            summary.appCPUTotals[trimmed, default: 0] += cpu
        }
    }

    private func recordWeeklyBattery(health: Double?, cycles: Int?) {
        guard health != nil || cycles != nil else { return }
        updateTodaySummary { summary in
            if let health {
                summary.batterySampleCount += 1
                summary.batteryHealthSum += health
                summary.batteryHealthMin = min(summary.batteryHealthMin ?? health, health)
                summary.batteryHealthMax = max(summary.batteryHealthMax ?? health, health)
                summary.latestBatteryHealth = health
            }
            if let cycles {
                summary.latestCycleCount = cycles
            }
        }
    }

    private func updateTodaySummary(_ update: (inout DailySummary) -> Void) {
        let day = WeeklyReportStore.dayString(for: Date())
        if let index = weeklySummaries.firstIndex(where: { $0.day == day }) {
            update(&weeklySummaries[index])
        } else {
            var summary = DailySummary.empty(day: day)
            update(&summary)
            weeklySummaries.append(summary)
        }
        weeklySummaries = WeeklyReportStore.prune(weeklySummaries)
        weeklySummariesDirty = true
        weeklyReport = WeeklyReportBuilder.report(from: weeklySummaries)
    }

    private func flushWeeklyReportIfNeeded() {
        guard weeklySummariesDirty else { return }
        guard Date().timeIntervalSince(lastWeeklyFlush) >= 60 else { return }
        flushWeeklyReport()
    }

    private func flushWeeklyReport() {
        weeklySummaries = WeeklyReportStore.prune(weeklySummaries)
        WeeklyReportStore.save(weeklySummaries)
        weeklySummariesDirty = false
        lastWeeklyFlush = Date()
        weeklyReport = WeeklyReportBuilder.report(from: weeklySummaries)
    }

    func refreshBluetoothBatteries(force: Bool = false) {
        let now = Date()
        let stale = now.timeIntervalSince(lastBluetoothBatteryCheck) >= 600
        guard force || stale || bluetoothBatterySnapshot.statusMessage.hasPrefix("Checking") else { return }
        guard !isBluetoothBatteryScanRunning else { return }
        lastBluetoothBatteryCheck = now
        isBluetoothBatteryScanRunning = true
        bluetoothBatteryRefresh = Task { @MainActor in
            let snapshot = await Task.detached(priority: .utility) {
                BluetoothBatteryScanner.scan()
            }.value
            bluetoothBatterySnapshot = snapshot
            isBluetoothBatteryScanRunning = false
        }
    }

    func refreshStorageCheck(force: Bool = false) {
        let now = Date()
        let stale = now.timeIntervalSince(lastStorageCheck) >= 600
        guard force || stale || storageSnapshot.statusMessage.hasPrefix("Checking") else { return }
        guard !isStorageScanRunning else { return }
        lastStorageCheck = now
        isStorageScanRunning = true
        storageRefresh = Task { @MainActor in
            let snapshot = await Task.detached(priority: .utility) {
                StorageScanner.scan()
            }.value
            storageSnapshot = snapshot
            isStorageScanRunning = false
            evaluateLowDiskAlert()
        }
    }

    func loadPrivacyHistory() {
        var entries = PrivacyHistoryStore.load()
        for index in entries.indices where entries[index].endedAt == nil {
            entries[index].offTimeUnknown = true
        }
        privacyHistory = entries
        PrivacyHistoryStore.save(privacyHistory)
    }

    func recheckMicrophoneClients() {
        microphoneInputMonitor.recheckSoon()
    }

    func updateSensorMicrophoneClients(_ clients: [PrivacySensorClient]) {
        microphoneInputMonitor.updateSensorClients(clients)
    }

    func recordPrivacyTransition(_ transition: PrivacyDeviceTransition) {
        let identity = PrivacyAppNamer.identity(
            pid: transition.pid,
            processPath: transition.processPath,
            bundleID: transition.bundleID,
            displayName: transition.displayName
        )
        let appName = identity.name
        let bundleID = identity.bundleID ?? transition.bundleID

        switch transition.state {
        case .on:
            if let index = privacyHistory.firstIndex(where: { entry in
                entry.device == transition.device && entry.isActive && (
                    matches(entry, name: appName, bundleID: bundleID, pid: transition.pid)
                        || (entry.appName == "Unknown app" && appName != "Unknown app")
                )
            }) {
                if privacyHistory[index].appName == "Unknown app", appName != "Unknown app" {
                    let current = privacyHistory[index]
                    privacyHistory[index] = PrivacyHistoryEntry(
                        id: current.id,
                        device: current.device,
                        appName: appName,
                        startedAt: current.startedAt,
                        endedAt: current.endedAt,
                        offTimeUnknown: current.offTimeUnknown,
                        bundleID: bundleID
                    )
                    PrivacyHistoryStore.save(privacyHistory)
                }
                return
            }
            evaluatePrivacyAccess(
                device: transition.device.rawValue,
                processName: appName,
                processPath: identity.appPath ?? transition.processPath,
                bundleID: bundleID,
                pid: transition.pid
            )
            privacyHistory.insert(
                PrivacyHistoryEntry(
                    id: UUID(),
                    device: transition.device,
                    appName: appName,
                    startedAt: transition.timestamp,
                    endedAt: nil,
                    offTimeUnknown: false,
                    bundleID: bundleID
                ),
                at: 0
            )
        case .off:
            guard let index = privacyHistory.firstIndex(where: { entry in
                entry.device == transition.device && entry.isActive && matches(entry, name: appName, bundleID: bundleID, pid: transition.pid)
            }) else {
                return
            }
            privacyHistory[index].endedAt = transition.timestamp
            privacyHistory[index].offTimeUnknown = false
        }

        if privacyHistory.count > 120 {
            privacyHistory = Array(privacyHistory.prefix(120))
        }
        PrivacyHistoryStore.save(privacyHistory)
    }

    private func matches(_ entry: PrivacyHistoryEntry, name: String, bundleID: String?, pid: pid_t) -> Bool {
        if let bundleID, let entryBundle = entry.bundleID {
            return bundleID == entryBundle
        }
        if name != "Unknown app", entry.appName != "Unknown app" {
            return entry.appName == name
        }
        if pid > 0, name == "Unknown app", entry.appName == "Unknown app" {
            return true
        }
        return entry.appName == name
    }

    func evaluateLowDiskAlert() {
        guard let freeBytes = storageSnapshot.freeBytes else { return }
        let thresholdGB = UserDefaults.standard.object(forKey: "lowDiskThresholdGB") as? Double ?? 10
        let thresholdBytes = Int64(thresholdGB * 1_000_000_000)
        guard freeBytes < thresholdBytes else { return }
        let freeText = ByteCountFormatter.string(fromByteCount: freeBytes, countStyle: .file)
        recordAlert(
            id: "low-disk",
            kind: .lowDisk,
            title: "MacCheck Low Disk Space",
            body: "Free space is \(freeText), below your \(Int(thresholdGB)) GB alert line.",
            severity: .warning
        )
    }

    func refreshSecurityCheckup() {
        let now = Date()
        guard now.timeIntervalSince(lastSecurityCheck) >= 600 || securityChecks.allSatisfy({ $0.explanation.hasPrefix("Checking") }) else {
            return
        }
        lastSecurityCheck = now
        securityCheckRefresh?.cancel()
        securityCheckRefresh = Task { @MainActor in
            let checks = await Task.detached(priority: .utility) {
                SecurityCheckupScanner.scan()
            }.value
            guard !Task.isCancelled else { return }
            securityChecks = checks
        }
    }

    private func refreshSleepAssertions() {
        sleepAssertionRefresh?.cancel()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        sleepAssertionRefresh = Task { @MainActor in
            let assertions = await Task.detached(priority: .utility) {
                SleepAssertionScanner.scan(excludingPID: ownPID)
            }.value
            guard !Task.isCancelled else { return }
            sleepAssertions = assertions
        }
    }

    private func refreshOpenApps(totalRAMGB: Double) {
        openAppsRefresh?.cancel()
        openAppsRefresh = Task { @MainActor in
            let apps = await statsMonitor.refreshOpenApps(totalRAMGB: totalRAMGB)
            guard !Task.isCancelled else { return }
            openApps = apps
        }
    }

    func forceQuitTopProcess(pid: pid_t, name: String) {
        quitApplication(pid: pid, name: name, force: true)
    }

    func quitApplication(pid: pid_t, name: String, force: Bool) {
        guard pid > 1, pid != ProcessInfo.processInfo.processIdentifier else { return }

        var terminated = false
        if let app = NSRunningApplication(processIdentifier: pid) {
            terminated = force ? app.forceTerminate() : app.terminate()
        }
        if !terminated && force {
            terminated = kill(pid, SIGKILL) == 0
        }

        let action = force ? "Force Quit" : "Quit"
        let result = terminated ? "requested" : "could not be completed"
        recordAlert(
            id: "quit-\(pid)",
            kind: .infoEvent,
            title: action,
            body: "\(name) \(result)."
        )
    }

    func recordSystemError(_ entry: SystemLogError) {
        recordSystemErrors([entry])
    }

    func recordSystemErrors(_ batch: [SystemLogError]) {
        guard !batch.isEmpty else { return }
        var errors = systemErrors
        for entry in batch.reversed() {
            let groupKey = "system-\(entry.subsystem)-\(entry.message)"
            if let index = errors.firstIndex(where: { $0.groupKey == groupKey }) {
                var existing = errors.remove(at: index)
                existing.count += 1
                existing.timestamp = entry.timestamp
                errors.insert(existing, at: 0)
            } else {
                var stored = entry
                stored.groupKey = groupKey
                stored.count = 1
                errors.insert(stored, at: 0)
            }
        }
        if errors.count > 50 {
            errors.removeLast(errors.count - 50)
        }
        systemErrors = errors

        if AlertPreferences.notificationsEnabled(for: .systemLogError), let latest = batch.last {
            recordAlert(
                id: "system-log",
                kind: .systemLogError,
                title: "MacCheck System Log",
                body: latest.message,
                severity: latest.severity,
                logInMainList: false
            )
        }
    }

    private func appendVitalSample(cpu: Double, ramGB: Double, totalRAMGB: Double) {
        let ramPercent = totalRAMGB > 0 ? (ramGB / totalRAMGB) * 100 : 0
        vitalSamples.append(VitalSample(cpu: cpu, ramGB: ramGB, ramPercent: ramPercent))
        if vitalSamples.count > 30 {
            vitalSamples.removeFirst(vitalSamples.count - 30)
        }
    }

    private func appendFlightSample(cpu: Double, ramGB: Double, totalRAMGB: Double) {
        let now = Date()
        guard now.timeIntervalSince(lastFlightSampleDate) >= 10 else { return }
        lastFlightSampleDate = now
        let ramPercent = totalRAMGB > 0 ? (ramGB / totalRAMGB) * 100 : 0
        let process = topProcessPID > 0 ? topProcessName : "—"
        flightSamples.append(
            FlightSample(
                date: now,
                cpu: cpu,
                ramPercent: ramPercent,
                thermalState: thermalState,
                topProcess: process
            )
        )
        let cutoff = now.addingTimeInterval(-3600)
        flightSamples.removeAll { $0.date < cutoff }
    }

    func recordEvent(severity: EventSeverity, source: String, message: String, timestamp: String? = nil, ejectPath: String? = nil) {
        recordAlert(
            id: "info-\(source)-\(message)",
            kind: .infoEvent,
            title: source,
            body: message,
            severity: severity,
            ejectPath: ejectPath,
            timestamp: timestamp
        )
    }

    func evaluatePrivacyAccess(device: String, processName: String, processPath: String, bundleID: String?, pid: pid_t = 0) {
        let appName = PrivacyAppNamer.reliableName(pid: pid, processPath: processPath, bundleID: bundleID)
        let resolvedName = appName == "Unknown app" ? (processName.isEmpty ? "Unknown app" : processName) : appName
        let lookedUpPath = processPath.isEmpty
            ? (bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path } ?? "")
            : processPath
        let signaturePath = signingPath(for: lookedUpPath)
        let signature: String
        if signaturePath.isEmpty {
            signature = resolvedName == "Unknown app" ? "Unsigned" : "Signed"
        } else {
            signature = ProcessSignature.status(forPath: signaturePath)
        }
        let unknownOrUnsigned = resolvedName == "Unknown app" || signature == "Unsigned"
        let body = "\(device) started by \(resolvedName)."

        if unknownOrUnsigned {
            recordAlert(
                id: "privacy-\(device)-\(resolvedName)",
                kind: .unknownPrivacy,
                title: "MacCheck Privacy Alert",
                body: body,
                ignoreKey: resolvedName,
                ignoreLabel: resolvedName
            )
        }
    }

    func ignoreAlertItem(key: String, label: String) {
        AlertIgnoreStore.ignore(key: key, label: label)
        ignoredAlertItems = AlertIgnoreStore.items()
    }

    func restoreIgnoredAlertItem(key: String) {
        AlertIgnoreStore.restore(key: key)
        ignoredAlertItems = AlertIgnoreStore.items()
    }

    func markAlertsRead() {
        hasActiveAlert = false
    }

    private func signingPath(for processPath: String) -> String {
        guard !processPath.isEmpty else { return "" }
        var url = URL(fileURLWithPath: processPath)
        while url.path != "/" {
            if url.pathExtension == "app" {
                return url.path
            }
            url.deleteLastPathComponent()
        }
        return processPath
    }

    private func refreshTopProcessSignature(pid: pid_t, path: String) {
        guard pid > 0 else {
            topProcessSignature = "—"
            checkedSignaturePID = 0
            checkedSignaturePath = ""
            return
        }
        guard pid != checkedSignaturePID || path != checkedSignaturePath else { return }
        checkedSignaturePID = pid
        checkedSignaturePath = path
        topProcessSignature = ProcessSignature.status(forPath: path)
    }

    func triggerAlert(id: String, title: String, body: String, cooldownMinutes: Int, severity: EventSeverity = .warning, ejectPath: String? = nil) {
        recordAlert(
            id: id,
            kind: kind(forAlertID: id),
            title: title,
            body: body,
            severity: severity,
            ejectPath: ejectPath
        )
        _ = cooldownMinutes
    }

    func recordAlert(
        id: String,
        kind: AlertKind,
        title: String,
        body: String,
        severity: EventSeverity = .warning,
        ejectPath: String? = nil,
        ignoreKey: String? = nil,
        ignoreLabel: String? = nil,
        timestamp: String? = nil,
        logInMainList: Bool = true
    ) {
        if let ignoreKey, AlertIgnoreStore.isIgnored(ignoreKey) {
            return
        }

        if logInMainList {
            upsertEvent(
                groupKey: id,
                severity: severity,
                source: title,
                message: body,
                ejectPath: ejectPath,
                ignoreKey: ignoreKey,
                ignoreLabel: ignoreLabel ?? ignoreKey,
                timestamp: timestamp
            )
        }

        if kind.isImportant, isScreenLocked, countsTowardLockSummary(id) {
            lockedEventCount += 1
            if id.hasPrefix("thermal") {
                lockedThermalWarning = true
            }
        }

        let shouldNotify = AlertPreferences.notificationsEnabled(for: kind)
        guard shouldNotify else { return }

        let now = Date()
        if kind != .test, let last = lastAlertTimes[id], now.timeIntervalSince(last) < 3600 {
            return
        }
        lastAlertTimes[id] = now

        if kind.isImportant || shouldNotify {
            recordWeeklyAlert(source: title)
        }
        if (kind.isImportant || shouldNotify), !alertsTabVisible, kind != .test {
            hasActiveAlert = true
        }
        postNotification(title: title, body: body, severity: severity)
    }

    private func upsertEvent(
        groupKey: String,
        severity: EventSeverity,
        source: String,
        message: String,
        ejectPath: String?,
        ignoreKey: String?,
        ignoreLabel: String?,
        timestamp: String?
    ) {
        let stamp = timestamp ?? Date().formatted(date: .omitted, time: .shortened)
        if let index = eventLog.firstIndex(where: { $0.groupKey == groupKey }) {
            var existing = eventLog.remove(at: index)
            existing.count += 1
            existing.timestamp = stamp
            existing.message = message
            existing.severity = severity
            existing.ejectPath = ejectPath
            eventLog.insert(existing, at: 0)
        } else {
            eventLog.insert(
                EventLogEntry(
                    timestamp: stamp,
                    severity: severity,
                    source: source,
                    message: message,
                    ejectPath: ejectPath,
                    groupKey: groupKey,
                    count: 1,
                    ignoreKey: ignoreKey,
                    ignoreLabel: ignoreLabel
                ),
                at: 0
            )
        }
        if eventLog.count > 300 {
            eventLog.removeLast(eventLog.count - 300)
        }
    }

    private func kind(forAlertID id: String) -> AlertKind {
        if id.hasPrefix("launchagent-") || id.hasPrefix("launchdaemon-") { return .launchItem }
        if id.hasPrefix("unsigned-file-") { return .unsignedInstaller }
        if id.hasPrefix("privacy-") { return .unknownPrivacy }
        if id == "thermal" || id == "thermal-critical" { return .criticalThermal }
        if id == "thermal-serious" { return .seriousThermal }
        if id == "low-disk" { return .lowDisk }
        if id == "cpu" { return .sustainedCPU }
        if id == "ram" { return .sustainedMemory }
        if id.hasPrefix("usb-") || id.hasPrefix("volume-") { return .usbVolume }
        if id.hasPrefix("http80-") { return .unencryptedHTTP }
        if id.hasPrefix("crash-") { return .crashReport }
        if id == "battery-drain" { return .batteryDrain }
        if id == "auth-failures" { return .authFailure }
        if id == "test" { return .test }
        return .infoEvent
    }

    func enableFocusMute() {
        alertsMutedUntil = Date().addingTimeInterval(30 * 60)
        recordEvent(
            severity: .info,
            source: "Focus Boost",
            message: "Non-critical alerts are muted for 30 minutes."
        )
    }

    func focusBoostCandidates() -> [AppImpact] {
        let excluded = ["xcode", "finder", "maccheck"]
        return openApps
            .filter { $0.ramMB > 500 }
            .filter { app in
                let name = app.name.lowercased()
                return !excluded.contains { name == $0 || name.contains($0) }
            }
            .sorted { $0.ramMB > $1.ramMB }
            .prefix(3)
            .map { $0 }
    }

    private func postNotification(title: String, body: String, severity: EventSeverity) {
        if severity != .critical && areNonCriticalAlertsMuted {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func countsTowardLockSummary(_ id: String) -> Bool {
        id == "cpu"
            || id == "thermal"
            || id == "auth-failures"
            || id.hasPrefix("launchagent-")
            || id.hasPrefix("crash-")
            || id.hasPrefix("http80-")
            || id == "battery-drain"
            || id.hasPrefix("usb-")
            || id.hasPrefix("volume-")
            || id.hasPrefix("unsigned-file-")
            || id.hasPrefix("privacy-")
    }

    func ejectMountedVolume(at path: String) {
        _ = hardwareFileGuard.ejectVolume(at: path)
    }
}

enum ProcessSignature {
    static func status(forPath path: String) -> String {
        guard !path.isEmpty else { return "Unsigned" }

        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &staticCode)
        guard createStatus == errSecSuccess, let staticCode else {
            return "Unsigned"
        }

        let validity = SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSBasicValidateOnly), nil)
        guard validity == errSecSuccess else {
            return "Unsigned"
        }

        var appleRequirement: SecRequirement?
        let requirementStatus = SecRequirementCreateWithString("anchor apple" as CFString, [], &appleRequirement)
        if requirementStatus == errSecSuccess,
           let appleRequirement,
           SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSBasicValidateOnly), appleRequirement) == errSecSuccess {
            return "Apple-signed"
        }

        if hasSigningCertificate(staticCode) {
            return "Third-party signed"
        }
        return "Unsigned"
    }

    private static func hasSigningCertificate(_ staticCode: SecStaticCode) -> Bool {
        var info: CFDictionary?
        let status = SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        guard status == errSecSuccess, let info = info as? [String: Any] else { return false }
        if let certificates = info[kSecCodeInfoCertificates as String] as? [Any], !certificates.isEmpty {
            return true
        }
        if let team = info[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty {
            return true
        }
        return false
    }
}

enum EventSeverity: String, CaseIterable, Identifiable {
    case info = "Info"
    case warning = "Warning"
    case error = "Error"
    case critical = "Critical"

    var id: String { rawValue }
}

struct VitalSample: Identifiable {
    let id = UUID()
    let cpu: Double
    let ramGB: Double
    let ramPercent: Double
}

struct FlightSample: Identifiable {
    let id = UUID()
    let date: Date
    let cpu: Double
    let ramPercent: Double
    let thermalState: String
    let topProcess: String
}

struct EventLogEntry: Identifiable {
    let id = UUID()
    var timestamp: String
    var severity: EventSeverity
    var source: String
    var message: String
    var ejectPath: String? = nil
    var groupKey: String = ""
    var count: Int = 1
    var ignoreKey: String? = nil
    var ignoreLabel: String? = nil
}

struct MenuBarPopoverView: View {
    private let popoverWidth: CGFloat = 640
    private let popoverHeight: CGFloat = 400
    private let sidebarWidth: CGFloat = 140
    @ObservedObject var monitor: AppCoordinator
    @EnvironmentObject private var theme: AppearanceTheme
    @State private var selectedTab: PopoverTab = .home
    @State private var showingSettings = false
    @State private var showingFlightRecorder = false
    @State private var homeDetail: HomeDetail?
    @State private var showingBoostConfirm = false
    @State private var selectedBoostPIDs: Set<pid_t> = []
    @State private var isAppeared = false
    @State private var lastSwipeTime: Date = .distantPast
    @StateObject private var swipeController = TabSwipeController()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.popoverVisible) private var popoverVisible

    var body: some View {
        Group {
            if popoverVisible {
                popoverBody
            } else {
                Color.clear
            }
        }
        .frame(width: popoverWidth, height: popoverHeight)
        .onAppear {
            setPopoverActive(popoverVisible)
        }
        .onChange(of: popoverVisible) { _, visible in
            setPopoverActive(visible)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macCheckPopoverDidShow)) { _ in
            setPopoverActive(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macCheckPopoverDidClose)) { _ in
            setPopoverActive(false)
        }
        .onDisappear {
            setPopoverActive(false)
        }
    }

    private var popoverBody: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(theme.textColor.opacity(0.08))
                .frame(width: 1)
            content
        }
        .frame(width: popoverWidth, height: popoverHeight)
        .background(popoverBackground)
        .foregroundStyle(theme.textColor)
        .tint(theme.accentColor)
        .environment(\.colorScheme, theme.prefersDarkChrome ? .dark : .light)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .modifier(OpenEffectModifier(effect: theme.openEffect, isAppeared: isAppeared))
        .overlay {
            if showingBoostConfirm {
                boostConfirmation
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.title3)
                    .foregroundStyle(theme.accentColor)
                    .shadow(color: theme.accentColor.opacity(0.55), radius: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MacCheck")
                        .font(.headline)
                    HStack(spacing: 5) {
                        PulsingStatusDot()
                        Text("Watching")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 16)
            .padding(.bottom, 10)

            ForEach(PopoverTab.allCases, id: \.self) { tab in
                Button {
                    showingSettings = false
                    showingFlightRecorder = false
                    homeDetail = nil
                    selectTab(tab)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: tab.icon)
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 16)
                        Text(tab.title)
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(selectedTab == tab && !showingSettings ? theme.contrastingLabel(on: theme.accentColor) : theme.textColor)
                    .background {
                        if selectedTab == tab && !showingSettings {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [theme.accentColor, theme.accentColor.opacity(0.78)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .shadow(color: theme.accentColor.opacity(0.45), radius: 8, y: 2)
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 8)
            }

            Spacer(minLength: 8)

            sidebarUtilityButton(title: "Settings", icon: "gearshape.fill", highlighted: showingSettings) {
                showingFlightRecorder = false
                homeDetail = nil
                showingSettings = true
            }

            sidebarUtilityButton(title: "Quit", icon: "power", highlighted: false) {
                NSApplication.shared.terminate(nil)
            }
            .padding(.bottom, 12)
        }
        .frame(width: sidebarWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(theme.accentColor.opacity(theme.prefersDarkChrome ? 0.08 : 0.05))
    }

    private func sidebarUtilityButton(title: String, icon: String, highlighted: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                Text(title)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(highlighted ? theme.accentColor : theme.textColor)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }

    private var content: some View {
        Group {
            if showingFlightRecorder {
                scrollingContent {
                    FlightRecorderView(samples: monitor.flightSamples) {
                        showingFlightRecorder = false
                    }
                }
            } else if showingSettings {
                SettingsView(
                    showsBackButton: true,
                    onBack: {
                        showingSettings = false
                    },
                    onPreviewOpen: replayOpenEffect
                )
                .padding(16)
            } else if let homeDetail {
                scrollingContent {
                    HomeDetailView(monitor: monitor, detail: homeDetail) {
                        self.homeDetail = nil
                    } onShowLastHour: {
                        showingFlightRecorder = true
                    }
                }
            } else {
                switch selectedTab {
                case .home:
                    HomeDashboardView(monitor: monitor) { detail in
                        homeDetail = detail
                    } onOpenApps: {
                        selectTab(.apps)
                    } onOpenMore: {
                        selectTab(.more)
                    }
                    .padding(16)
                case .apps:
                    scrollingContent {
                        OpenAppsTab(monitor: monitor) {
                            selectedBoostPIDs = Set(monitor.focusBoostCandidates().map(\.pid))
                            showingBoostConfirm = true
                        }
                    }
                case .alerts:
                    scrollingContent {
                        EventLogTab(monitor: monitor)
                    }
                case .more:
                    scrollingContent {
                        MoreTab(monitor: monitor)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func scrollingContent<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .top)
        }
        .defaultScrollAnchor(.top)
    }

    private var boostConfirmation: some View {
        ZStack {
            theme.backgroundColor.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture {
                    showingBoostConfirm = false
                }

            VStack(alignment: .leading, spacing: 10) {
                Text("Focus Boost")
                    .font(.headline)
                Text("Quit high-memory apps and mute non-critical alerts for 30 minutes.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)

                if monitor.focusBoostCandidates().isEmpty {
                    Text("No non-essential apps are using more than 500 MB.")
                        .font(.caption)
                } else {
                    ForEach(monitor.focusBoostCandidates()) { app in
                        Toggle(isOn: boostSelection(for: app.pid)) {
                            HStack {
                                Text(app.name)
                                    .lineLimit(1)
                                Spacer()
                                Text("\(Int(app.ramMB.rounded())) MB")
                                    .foregroundStyle(theme.secondaryTextColor)
                            }
                            .font(.caption)
                        }
                        .toggleStyle(.checkbox)
                    }
                }

                HStack {
                    Button("Cancel") {
                        showingBoostConfirm = false
                    }
                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
                    Spacer()
                    Button("Quit & Mute") {
                        for app in monitor.focusBoostCandidates() where selectedBoostPIDs.contains(app.pid) {
                            monitor.quitApplication(pid: app.pid, name: app.name, force: false)
                        }
                        monitor.enableFocusMute()
                        showingBoostConfirm = false
                    }
                    .buttonStyle(IslandPillButtonStyle(role: .primary))
                }
            }
            .padding(14)
            .frame(maxWidth: 300)
            .liquidGlassCard()
        }
    }

    private func boostSelection(for pid: pid_t) -> Binding<Bool> {
        Binding(
            get: { selectedBoostPIDs.contains(pid) },
            set: { isOn in
                if isOn {
                    selectedBoostPIDs.insert(pid)
                } else {
                    selectedBoostPIDs.remove(pid)
                }
            }
        )
    }

    private var selectedTabIndex: Int {
        PopoverTab.allCases.firstIndex(of: selectedTab) ?? 0
    }

    private var popoverBackground: some View {
        ZStack {
            if theme.surfaceStyle == .glass {
                if #available(macOS 26.0, *) {
                    Rectangle()
                        .fill(.clear)
                        .glassEffect(.regular, in: Rectangle())
                } else {
                    Rectangle().fill(.ultraThinMaterial)
                }
            }
            theme.backgroundColor.opacity(theme.backgroundOpacity)
            RadialGradient(
                colors: [theme.accentColor.opacity(theme.prefersDarkChrome ? 0.28 : 0.16), .clear],
                center: .topLeading,
                startRadius: 8,
                endRadius: 280
            )
            RadialGradient(
                colors: [theme.goodColor.opacity(theme.prefersDarkChrome ? 0.12 : 0.08), .clear],
                center: .bottomTrailing,
                startRadius: 10,
                endRadius: 240
            )
        }
    }

    private func selectTab(_ tab: PopoverTab) {
        guard tab != selectedTab else { return }
        withAnimation(islandSpring) {
            selectedTab = tab
        }
    }

    private func handleDiscreteSwipe(_ direction: Int) {
        guard !showingSettings, !showingFlightRecorder, homeDetail == nil else { return }
        let now = Date()
        guard now.timeIntervalSince(lastSwipeTime) >= 0.30 else { return }
        lastSwipeTime = now
        let nextIndex = min(PopoverTab.allCases.count - 1, max(0, selectedTabIndex + direction))
        guard nextIndex != selectedTabIndex else { return }
        withAnimation(islandSpring) {
            selectedTab = PopoverTab.allCases[nextIndex]
        }
    }

    private var islandSpring: Animation? {
        reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.82)
    }

    private func setPopoverActive(_ active: Bool) {
        monitor.isPopoverVisible = active
        if active {
            swipeController.onSwipe = { direction in
                handleDiscreteSwipe(direction)
            }
            swipeController.start()
            replayOpenEffect()
            monitor.refreshPopoverDetails()
        } else {
            isAppeared = false
            swipeController.stop()
        }
    }

    private func replayOpenEffect() {
        isAppeared = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            withAnimation(openAnimation) {
                isAppeared = true
            }
        }
    }

    private var openAnimation: Animation? {
        if reduceMotion {
            return nil
        }
        switch theme.openEffect {
        case .none:
            return nil
        case .dynamicSpring:
            return .spring(response: 0.36, dampingFraction: 0.72)
        case .fluidBlur:
            return .easeOut(duration: 0.25)
        case .elasticNotch:
            return .interpolatingSpring(stiffness: 260, damping: 20)
        }
    }
}

struct LiquidGlassCard: ViewModifier {
    var cornerRadius: CGFloat?
    var interactive: Bool = true
    @EnvironmentObject private var theme: AppearanceTheme

    func body(content: Content) -> some View {
        let radius = cornerRadius ?? CGFloat(theme.cardCornerRadius)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let decorated = content
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [
                            theme.cardColor.opacity(theme.surfaceStyle == .glass ? 0.62 : 0.98),
                            theme.cardColor.opacity(theme.surfaceStyle == .glass ? 0.42 : 0.86)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            theme.textColor.opacity(0.22),
                            theme.accentColor.opacity(0.28),
                            theme.textColor.opacity(0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            }
            .shadow(color: theme.accentColor.opacity(theme.prefersDarkChrome ? 0.16 : 0.08), radius: 10, y: 4)

        if theme.surfaceStyle == .glass {
            if #available(macOS 26.0, *) {
                decorated
                    .glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
            } else {
                decorated
                    .background(.ultraThinMaterial, in: shape)
            }
        } else {
            decorated
        }
    }
}

enum PillButtonRole {
    case primary
    case secondary
    case destructive
}

struct IslandPillButtonStyle: ButtonStyle {
    var role: PillButtonRole = .secondary
    @EnvironmentObject private var theme: AppearanceTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let fill = fillColor
        configuration.label
            .font(.caption.weight(.semibold))
            .foregroundStyle(role == .secondary ? theme.textColor : theme.contrastingLabel(on: fill))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [fill, fill.opacity(role == .secondary ? 0.82 : 0.78)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .shadow(color: fill.opacity(role == .secondary ? 0 : 0.35), radius: 6, y: 2)
            }
            .opacity(configuration.isPressed && !reduceMotion ? 0.72 : 1)
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.96 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78), value: configuration.isPressed)
    }

    private var fillColor: Color {
        switch role {
        case .primary: return theme.accentColor
        case .secondary: return theme.textColor.opacity(0.12)
        case .destructive: return theme.criticalColor
        }
    }
}

extension View {
    func liquidGlassCard(cornerRadius: CGFloat? = nil, interactive: Bool = true) -> some View {
        modifier(LiquidGlassCard(cornerRadius: cornerRadius, interactive: interactive))
    }
}

private struct OpenEffectModifier: ViewModifier {
    let effect: OpenEffect
    let isAppeared: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if reduceMotion {
            content.opacity(isAppeared ? 1 : 0)
        } else {
            animated(content)
        }
    }

    @ViewBuilder
    private func animated(_ content: Content) -> some View {
        switch effect {
        case .none:
            content
        case .dynamicSpring:
            content
                .scaleEffect(x: isAppeared ? 1.0 : 0.82, y: isAppeared ? 1.0 : 0.65, anchor: .top)
                .opacity(isAppeared ? 1 : 0)
        case .fluidBlur:
            content
                .scaleEffect(isAppeared ? 1.0 : 0.92, anchor: .top)
                .blur(radius: isAppeared ? 0 : 8)
                .opacity(isAppeared ? 1 : 0)
        case .elasticNotch:
            content
                .scaleEffect(x: isAppeared ? 1.0 : 0.4, y: isAppeared ? 1.0 : 0.2, anchor: .top)
        }
    }
}

private struct PulsingStatusDot: View {
    @State private var pulsing = false
    @EnvironmentObject private var theme: AppearanceTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.popoverVisible) private var popoverVisible

    var body: some View {
        Circle()
            .fill(theme.goodColor)
            .frame(width: 7, height: 7)
            .scaleEffect(reduceMotion || !popoverVisible ? 1 : (pulsing ? 1.28 : 0.86))
            .opacity(reduceMotion || !popoverVisible ? 1 : (pulsing ? 0.45 : 1))
            .shadow(color: theme.goodColor.opacity(pulsing && !reduceMotion && popoverVisible ? 0.85 : 0.35), radius: pulsing && !reduceMotion && popoverVisible ? 6 : 2)
            .onAppear {
                startPulseIfNeeded()
            }
            .onChange(of: popoverVisible) { _, _ in
                startPulseIfNeeded()
            }
    }

    private func startPulseIfNeeded() {
        guard popoverVisible, !reduceMotion else {
            pulsing = false
            return
        }
        pulsing = false
        withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
            pulsing = true
        }
    }
}

private struct PopoverVisibleKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var popoverVisible: Bool {
        get { self[PopoverVisibleKey.self] }
        set { self[PopoverVisibleKey.self] = newValue }
    }
}

private struct HoverScaleButtonStyle: ButtonStyle {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : (hovering ? 1.04 : 1)))
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: hovering)
            .onHover { hovering = $0 }
    }
}

private struct HoverScaleRow: ViewModifier {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(reduceMotion ? 1 : (hovering ? 1.015 : 1))
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.75), value: hovering)
            .onHover { hovering = $0 }
    }
}

private enum PopoverTab: String, CaseIterable {
    case home
    case apps
    case alerts
    case more

    var title: String {
        switch self {
        case .home: return "Home"
        case .apps: return "Apps"
        case .alerts: return "Alerts"
        case .more: return "More"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .apps: return "square.grid.2x2.fill"
        case .alerts: return "bell.fill"
        case .more: return "ellipsis.circle.fill"
        }
    }
}

private enum HomeDetail: String, Identifiable {
    case cpu
    case memory
    case battery
    case storage

    var id: String { rawValue }
}

private struct HomeDashboardView: View {
    @ObservedObject var monitor: AppCoordinator
    var onOpenDetail: (HomeDetail) -> Void
    var onOpenApps: () -> Void
    var onOpenMore: () -> Void
    @EnvironmentObject private var theme: AppearanceTheme
    @AppStorage("cpuThreshold") private var cpuThreshold: Double = 85.0
    @AppStorage("ramThreshold") private var ramThreshold: Double = 85.0
    @AppStorage("lowDiskThresholdGB") private var lowDiskThresholdGB: Double = 10

    var body: some View {
        VStack(alignment: .leading, spacing: max(theme.spacing.stack, 12)) {
            statusBanner
            HStack(alignment: .top, spacing: max(theme.spacing.stack, 12)) {
                metricTile(title: "CPU", value: "\(Int(monitor.cpuUsage.rounded()))%", progress: monitor.cpuUsage / 100, icon: "cpu", detail: .cpu, tint: cpuTint)
                metricTile(title: "Memory", value: memoryValue, progress: memoryProgress, icon: "memorychip", detail: .memory, tint: memoryTint)
                if monitor.hasBattery {
                    metricTile(title: "Battery", value: batteryValue, progress: (monitor.batteryPercent ?? 0) / 100, icon: "battery.100", detail: .battery, tint: theme.accentColor)
                } else {
                    metricTile(title: "Storage", value: storageValue, progress: storageProgress, icon: "internaldrive", detail: .storage, tint: storageTint)
                }
            }
            if let alert = latestAlert {
                HStack(spacing: 8) {
                    Image(systemName: "bell.badge.fill")
                        .foregroundStyle(theme.warningColor)
                    Text(alert)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var statusBanner: some View {
        let status = homeStatus
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: status.icon)
                .font(.title2)
                .foregroundStyle(status.tint)
                .frame(width: 36, height: 36)
                .background(status.tint.opacity(0.16), in: Circle())
                .shadow(color: status.tint.opacity(0.35), radius: 8)
            VStack(alignment: .leading, spacing: 8) {
                Text(status.title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(status.tint)
                Text(status.detail)
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
                Button(status.actionTitle, action: status.action)
                    .buttonStyle(IslandPillButtonStyle(role: .primary))
            }
        }
        .padding(max(theme.spacing.cardPadding, 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(status.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous))
        .liquidGlassCard()
    }

    private func metricTile(title: String, value: String, progress: Double, icon: String, detail: HomeDetail, tint: Color) -> some View {
        Button {
            onOpenDetail(detail)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                        .frame(width: 24, height: 24)
                        .background(tint.opacity(0.16), in: Circle())
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.secondaryTextColor)
                    Spacer(minLength: 0)
                }
                HStack(alignment: .center, spacing: 10) {
                    MetricRing(progress: progress, tint: tint)
                    Text(value)
                        .font(.title2.monospacedDigit().weight(.bold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Text("See details")
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryTextColor)
            }
            .padding(max(theme.spacing.cardPadding, 12))
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
            .liquidGlassCard()
        }
        .buttonStyle(.plain)
        .modifier(HoverScaleRow())
    }

    private var memoryProgress: Double {
        monitor.totalMemoryGB > 0 ? min(1, max(0, monitor.usedMemoryGB / monitor.totalMemoryGB)) : 0
    }

    private var memoryValue: String {
        "\(Int((memoryProgress * 100).rounded()))%"
    }

    private var storageProgress: Double {
        monitor.storageSnapshot.usedFraction ?? 0
    }

    private var batteryValue: String {
        if let percent = monitor.batteryPercent {
            return "\(Int(percent.rounded()))%"
        }
        return "—"
    }

    private var storageValue: String {
        guard let free = monitor.storageSnapshot.freeBytes else { return "—" }
        return ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
    }

    private var cpuTint: Color {
        monitor.cpuUsage >= cpuThreshold ? theme.warningColor : theme.accentColor
    }

    private var memoryTint: Color {
        let percent = monitor.totalMemoryGB > 0 ? (monitor.usedMemoryGB / monitor.totalMemoryGB) * 100 : 0
        return percent >= ramThreshold ? theme.warningColor : theme.accentColor
    }

    private var storageTint: Color {
        guard let free = monitor.storageSnapshot.freeBytes else { return theme.accentColor }
        return free < Int64(lowDiskThresholdGB * 1_000_000_000) ? theme.warningColor : theme.accentColor
    }

    private var latestAlert: String? {
        guard let entry = monitor.eventLog.first(where: { $0.severity != .info }) ?? monitor.eventLog.first else {
            return nil
        }
        return "Latest alert: \(entry.message)"
    }

    private var homeStatus: (title: String, detail: String, actionTitle: String, tint: Color, icon: String, action: () -> Void) {
        let ramPercent = monitor.totalMemoryGB > 0 ? (monitor.usedMemoryGB / monitor.totalMemoryGB) * 100 : 0
        let topProcess = monitor.topProcessPID > 0 ? monitor.topProcessName : "a background app"

        if monitor.thermalState == "Critical" {
            return ("Mac is overheating", "Temperature is critical. Close heavy apps and give the Mac a few minutes to cool.", "See CPU details", theme.criticalColor, "thermometer.sun.fill", { onOpenDetail(.cpu) })
        }
        if monitor.thermalState == "Serious" {
            return ("Mac is running hot", "\(topProcess) is using the most processor time right now.", "See CPU details", theme.warningColor, "thermometer.medium", { onOpenDetail(.cpu) })
        }
        if monitor.cpuUsage >= cpuThreshold {
            return ("CPU is busy", "Processor use is above your alert line. \(topProcess) is the busiest app.", "Open Apps", theme.warningColor, "cpu", onOpenApps)
        }
        if ramPercent >= ramThreshold {
            return ("Memory is under pressure", "A lot of memory is in use, which can make apps feel slower.", "Open Apps", theme.warningColor, "memorychip", onOpenApps)
        }
        if !monitor.hasBattery, let free = monitor.storageSnapshot.freeBytes, free < Int64(lowDiskThresholdGB * 1_000_000_000) {
            return ("Storage is running low", "Free disk space is below your alert line.", "Review storage", theme.warningColor, "internaldrive", onOpenMore)
        }
        return ("All good", "CPU, memory, and temperature look comfortable.", "See last hour", theme.goodColor, "checkmark.circle.fill", { onOpenDetail(.cpu) })
    }
}

private struct MetricRing: View {
    let progress: Double
    let tint: Color
    @EnvironmentObject private var theme: AppearanceTheme

    var body: some View {
        ZStack {
            Circle()
                .stroke(theme.textColor.opacity(0.12), lineWidth: 5)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .shadow(color: tint.opacity(0.45), radius: 4)
        }
        .frame(width: 34, height: 34)
    }
}

private struct HomeDetailView: View {
    @ObservedObject var monitor: AppCoordinator
    let detail: HomeDetail
    var onBack: () -> Void
    var onShowLastHour: () -> Void
    @EnvironmentObject private var theme: AppearanceTheme
    @State private var showDetails = false
    @State private var showForceQuitConfirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: max(theme.spacing.stack, 12)) {
            HStack {
                Button("Back", action: onBack)
                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
                Spacer()
                Text(title)
                    .font(.headline)
                Spacer()
                Button("Last hour", action: onShowLastHour)
                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
            }

            detailChart
            networkAndThermal
            topProcessSection
        }
        .alert("Force Quit \(monitor.topProcessName)?", isPresented: $showForceQuitConfirm) {
            Button("Force Quit", role: .destructive) {
                monitor.forceQuitTopProcess(pid: monitor.topProcessPID, name: monitor.topProcessName)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This immediately terminates \(monitor.topProcessName). Unsaved work in that app will be lost.")
        }
    }

    private var title: String {
        switch detail {
        case .cpu: return "CPU"
        case .memory: return "Memory"
        case .battery: return "Battery"
        case .storage: return "Storage"
        }
    }

    @ViewBuilder
    private var detailChart: some View {
        switch detail {
        case .cpu:
            SparklineChart(title: "CPU", values: monitor.vitalSamples.map(\.cpu), domain: 0...100, color: theme.accentColor)
            Text("CPU is at \(Int(monitor.cpuUsage.rounded()))%.")
                .font(.subheadline)
        case .memory:
            SparklineChart(title: "Memory", values: monitor.vitalSamples.map(\.ramPercent), domain: 0...100, color: theme.accentColor)
            Text(String(format: "Memory is using %.1f of %.0f GB.", monitor.usedMemoryGB, monitor.totalMemoryGB))
                .font(.subheadline)
        case .battery:
            Text(monitor.batterySummaryText)
                .font(.title3.monospacedDigit())
            Text("This is the Mac battery charge, health, and cycle count.")
                .font(.caption)
                .foregroundStyle(theme.secondaryTextColor)
        case .storage:
            if let free = monitor.storageSnapshot.freeBytes, let used = monitor.storageSnapshot.usedBytes {
                Text("\(ByteCountFormatter.string(fromByteCount: free, countStyle: .file)) free")
                    .font(.title3)
                Text("\(ByteCountFormatter.string(fromByteCount: used, countStyle: .file)) used")
                    .font(.subheadline)
                    .foregroundStyle(theme.secondaryTextColor)
            } else {
                Text(monitor.storageSnapshot.statusMessage)
                    .font(.subheadline)
            }
        }
    }

    private var networkAndThermal: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Network")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
            Text("Download \(monitor.downloadSpeedText) · Upload \(monitor.uploadSpeedText)")
                .font(.subheadline.monospacedDigit())
            Text("Temperature: \(plainThermal)")
                .font(.subheadline)
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private var topProcessSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Busiest app")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
            Text(monitor.topProcessPID > 0 ? monitor.topProcessName : "None")
                .font(.subheadline.weight(.semibold))
            Button(showDetails ? "Hide details" : "Show details") {
                showDetails.toggle()
            }
            .buttonStyle(IslandPillButtonStyle(role: .secondary))
            if showDetails {
                Text(monitor.topProcessPID > 0 ? "Process ID \(monitor.topProcessPID)" : "No process ID")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
                Text(monitor.topProcessSignature)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
            }
            Button("Force Quit") {
                showForceQuitConfirm = true
            }
            .buttonStyle(IslandPillButtonStyle(role: .destructive))
            .disabled(monitor.topProcessPID <= 1 || monitor.topProcessPID == ProcessInfo.processInfo.processIdentifier)
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private var plainThermal: String {
        switch monitor.thermalState {
        case "Nominal": return "Normal"
        case "Fair": return "Warm"
        case "Serious": return "Hot"
        case "Critical": return "Overheating"
        default: return monitor.thermalState
        }
    }
}

private enum MoreDestination: String, Identifiable {
    case storage
    case privacy
    case bluetooth
    case weekly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .storage: return "Storage"
        case .privacy: return "Camera and mic history"
        case .bluetooth: return "Bluetooth batteries"
        case .weekly: return "Weekly report"
        }
    }

    var subtitle: String {
        switch self {
        case .storage: return "Disk space and the largest items in Downloads"
        case .privacy: return "When the camera or microphone turned on and off"
        case .bluetooth: return "AirPods, mouse, and keyboard battery levels"
        case .weekly: return "Alerts, busy apps, and battery health"
        }
    }

    var icon: String {
        switch self {
        case .storage: return "internaldrive.fill"
        case .privacy: return "video.fill"
        case .bluetooth: return "wave.3.right"
        case .weekly: return "chart.bar.fill"
        }
    }
}

struct MoreTab: View {
    @ObservedObject var monitor: AppCoordinator
    @EnvironmentObject private var theme: AppearanceTheme
    @AppStorage("lowDiskThresholdGB") private var lowDiskThresholdGB: Double = 10
    @State private var destination: MoreDestination?

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.stack) {
            if let destination {
                Button("Back") {
                    self.destination = nil
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))

                switch destination {
                case .storage:
                    storageCard
                    downloadsCard
                case .privacy:
                    privacyHistoryCard
                case .bluetooth:
                    bluetoothBatteryCard
                case .weekly:
                    weeklyReportCard
                }
            } else {
                ForEach([MoreDestination.storage, .privacy, .bluetooth, .weekly]) { item in
                    Button {
                        destination = item
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.icon)
                                .font(.title3)
                                .foregroundStyle(theme.accentColor)
                                .frame(width: 34, height: 34)
                                .background(theme.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(theme.textColor)
                                Text(item.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(theme.secondaryTextColor)
                            }
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(theme.secondaryTextColor)
                        }
                        .padding(theme.spacing.cardPadding)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .liquidGlassCard()
                    }
                    .buttonStyle(.plain)
                    .modifier(HoverScaleRow())
                }
                Text("More tools will appear here. MacCheck never deletes files.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            monitor.refreshStorageCheck()
            monitor.refreshBluetoothBatteries()
            monitor.refreshWeeklyReport()
        }
        .onChange(of: lowDiskThresholdGB) { _, _ in
            monitor.evaluateLowDiskAlert()
        }
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Storage")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(monitor.isStorageScanRunning ? "Scanning…" : "Refresh") {
                    monitor.refreshStorageCheck(force: true)
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                .disabled(monitor.isStorageScanRunning)
            }

            if let used = monitor.storageSnapshot.usedBytes,
               let free = monitor.storageSnapshot.freeBytes,
               let total = monitor.storageSnapshot.totalBytes {
                storageRow(label: "Used", value: formatBytes(used))
                storageRow(label: "Free", value: formatBytes(free), valueColor: freeSpaceColor(free))
                storageRow(label: "Total", value: formatBytes(total))
                if let fraction = monitor.storageSnapshot.usedFraction {
                    ProgressView(value: fraction)
                        .tint(freeSpaceColor(free))
                    Text("\(Int((fraction * 100).rounded()))% used")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                }
            } else {
                Text(monitor.storageSnapshot.statusMessage)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Low-space alert below \(Int(lowDiskThresholdGB)) GB free")
                .font(.caption)
            Slider(value: $lowDiskThresholdGB, in: 1...100, step: 1)
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private var downloadsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Largest in Downloads")
                .font(.subheadline.weight(.semibold))

            switch monitor.storageSnapshot.downloadsAccess {
            case .denied, .missing, .unavailable:
                Text(monitor.storageSnapshot.statusMessage)
                    .font(.caption)
                    .foregroundStyle(theme.warningColor)
                    .fixedSize(horizontal: false, vertical: true)
            case .available:
                if monitor.storageSnapshot.largestDownloads.isEmpty {
                    Text(monitor.isStorageScanRunning ? "Scanning Downloads…" : "Downloads is empty.")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                } else {
                    ForEach(monitor.storageSnapshot.largestDownloads) { item in
                        HStack(alignment: .center, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(item.isDirectory ? "Folder" : "File") · \(formatBytes(item.byteCount))")
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryTextColor)
                            }
                            Spacer(minLength: 8)
                            Button("Reveal") {
                                revealInFinder(item.path)
                            }
                            .buttonStyle(IslandPillButtonStyle(role: .secondary))
                        }
                    }
                    if monitor.storageSnapshot.downloadsScanIncomplete {
                        Text("Some folder sizes are partial because Downloads is very large.")
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryTextColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private var privacyHistoryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Camera & Mic History")
                .font(.subheadline.weight(.semibold))
            HStack {
                privacyStatusPill(title: "Camera", isOn: monitor.cameraIsOn)
                privacyStatusPill(title: "Mic", isOn: monitor.microphoneIsOn)
            }
            Text("App names appear only when MacCheck can identify the client reliably.")
                .font(.caption2)
                .foregroundStyle(theme.secondaryTextColor)
                .fixedSize(horizontal: false, vertical: true)

            if monitor.privacyHistory.isEmpty {
                Text("No camera or microphone activity recorded yet.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
            } else {
                ForEach(monitor.privacyHistory) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(entry.device.rawValue)
                                .font(.caption.weight(.semibold))
                            Spacer()
                            if let icon = PrivacyAppNamer.icon(for: entry) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .frame(width: 14, height: 14)
                            }
                            Text(entry.appName)
                                .font(.caption)
                                .foregroundStyle(theme.secondaryTextColor)
                                .lineLimit(1)
                        }
                        Text(timelineText(for: entry))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private var bluetoothBatteryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Bluetooth Batteries")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button(monitor.isBluetoothBatteryScanRunning ? "Scanning…" : "Refresh") {
                    monitor.refreshBluetoothBatteries(force: true)
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                .disabled(monitor.isBluetoothBatteryScanRunning)
            }

            if monitor.bluetoothBatterySnapshot.devices.isEmpty {
                Text(monitor.bluetoothBatterySnapshot.statusMessage)
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(monitor.bluetoothBatterySnapshot.devices) { device in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(device.name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(device.kind.rawValue)
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryTextColor)
                        }
                        bluetoothBatteryValues(device)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    @ViewBuilder
    private func bluetoothBatteryValues(_ device: BluetoothBatteryDevice) -> some View {
        HStack(spacing: 10) {
            if let left = device.leftPercent {
                batteryChip(label: "Left", percent: left)
            }
            if let right = device.rightPercent {
                batteryChip(label: "Right", percent: right)
            }
            if let casePercent = device.casePercent {
                batteryChip(label: "Case", percent: casePercent)
            }
            if let battery = device.batteryPercent, device.leftPercent == nil, device.rightPercent == nil {
                batteryChip(label: "Battery", percent: battery)
            }
        }
    }

    private func batteryChip(label: String, percent: Int) -> some View {
        Text("\(label) \(percent)%")
            .font(.caption2.monospacedDigit().weight(.semibold))
            .foregroundStyle(batteryColor(percent))
    }

    private func batteryColor(_ percent: Int) -> Color {
        if percent <= 20 {
            return theme.criticalColor
        }
        if percent <= 40 {
            return theme.warningColor
        }
        return theme.goodColor
    }

    private var weeklyReportCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Weekly Report")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("Export PDF") {
                    monitor.exportWeeklyReportPDF()
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
            }

            Text("\(monitor.weeklyReport.startDay) to \(monitor.weeklyReport.endDay)")
                .font(.caption)
                .foregroundStyle(theme.secondaryTextColor)

            if let message = monitor.weeklyReport.historyMessage {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(theme.warningColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Alerts: \(monitor.weeklyReport.alertCount)")
                .font(.caption.weight(.semibold))
            if monitor.weeklyReport.alertsBySource.isEmpty {
                Text("No alerts recorded in this period.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
            } else {
                ForEach(monitor.weeklyReport.alertsBySource, id: \.source) { item in
                    weeklyRow(label: item.source, value: "\(item.count)")
                }
            }

            Text("Busiest apps")
                .font(.caption.weight(.semibold))
            if monitor.weeklyReport.busiestApps.isEmpty {
                Text("No app activity recorded in this period.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
            } else {
                ForEach(monitor.weeklyReport.busiestApps, id: \.name) { app in
                    weeklyRow(
                        label: app.name,
                        value: "\(app.samples)× · \(Int(app.averageCPU.rounded()))% CPU"
                    )
                }
            }

            Text("Battery health")
                .font(.caption.weight(.semibold))
            if monitor.weeklyReport.hasBatterySamples {
                if let latest = monitor.weeklyReport.latestBatteryHealth {
                    weeklyRow(label: "Latest", value: "\(Int(latest.rounded()))%")
                }
                if let average = monitor.weeklyReport.averageBatteryHealth {
                    weeklyRow(label: "Average", value: "\(Int(average.rounded()))%")
                }
                if let minimum = monitor.weeklyReport.minimumBatteryHealth,
                   let maximum = monitor.weeklyReport.maximumBatteryHealth {
                    weeklyRow(label: "Range", value: "\(Int(minimum.rounded()))%–\(Int(maximum.rounded()))%")
                }
                if let cycles = monitor.weeklyReport.latestCycleCount {
                    weeklyRow(label: "Cycles", value: "\(cycles)")
                }
            } else {
                Text("No battery health samples were recorded in this period.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
            }

            if let exportMessage = monitor.weeklyReportExportMessage {
                Text(exportMessage)
                    .font(.caption2)
                    .foregroundStyle(theme.secondaryTextColor)
            }
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private func weeklyRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(theme.secondaryTextColor)
                .lineLimit(1)
            Spacer()
            Text(value)
                .font(.caption.monospacedDigit())
        }
    }

    private func privacyStatusPill(title: String, isOn: Bool) -> some View {
        Text("\(title) \(isOn ? "On" : "Off")")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background((isOn ? theme.warningColor : theme.goodColor).opacity(0.18), in: Capsule())
            .foregroundStyle(isOn ? theme.warningColor : theme.goodColor)
    }

    private func timelineText(for entry: PrivacyHistoryEntry) -> String {
        let start = entry.startedAt.formatted(date: .abbreviated, time: .shortened)
        if entry.isActive {
            return "On \(start) · still on"
        }
        if entry.offTimeUnknown || entry.endedAt == nil {
            return "On \(start) · Off time unknown"
        }
        let end = entry.endedAt?.formatted(date: .omitted, time: .shortened) ?? ""
        return "On \(start) · Off \(end)"
    }

    private func storageRow(label: String, value: String, valueColor: Color? = nil) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(theme.secondaryTextColor)
            Spacer()
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(valueColor ?? theme.textColor)
        }
    }

    private func freeSpaceColor(_ freeBytes: Int64) -> Color {
        let thresholdBytes = Int64(lowDiskThresholdGB * 1_000_000_000)
        if freeBytes < thresholdBytes {
            return theme.criticalColor
        }
        if freeBytes < thresholdBytes * 2 {
            return theme.warningColor
        }
        return theme.goodColor
    }

    private func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }
}

@MainActor
final class TabSwipeController: ObservableObject {
    var onSwipe: ((Int) -> Void)?

    private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        let deltaX = event.scrollingDeltaX
        let deltaY = event.scrollingDeltaY
        if abs(deltaX) <= abs(deltaY) {
            return event
        }
        if event.momentumPhase != [] {
            return event
        }
        guard abs(deltaX) > 18 else { return event }
        onSwipe?(deltaX < 0 ? 1 : -1)
        return nil
    }
}

struct VitalsTab: View {
    @ObservedObject var monitor: AppCoordinator
    var onShowLastHour: () -> Void = {}
    @EnvironmentObject private var theme: AppearanceTheme
    @State private var showForceQuitConfirm = false
    @State private var pendingQuitPID: pid_t = 0
    @State private var pendingQuitName = ""

    private var canForceQuit: Bool {
        monitor.topProcessPID > 1 && monitor.topProcessPID != ProcessInfo.processInfo.processIdentifier
    }

    @AppStorage("cpuThreshold") private var cpuThreshold: Double = 85.0
    @AppStorage("ramThreshold") private var ramThreshold: Double = 85.0

    var body: some View {
        vitalsCards
        .alert("Force Quit \(pendingQuitName)?", isPresented: $showForceQuitConfirm) {
            Button("Force Quit", role: .destructive) {
                monitor.forceQuitTopProcess(pid: pendingQuitPID, name: pendingQuitName)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This immediately terminates PID \(pendingQuitPID). Unsaved work in that process will be lost.")
        }
    }

    private var vitalsCards: some View {
        VStack(alignment: .leading, spacing: theme.spacing.stack) {
            if let summary = monitor.lockSessionSummary {
                LockSessionSummaryCard(summary: summary) {
                    monitor.dismissLockSessionSummary()
                }
            }
            ForEach(groupedVitalsCards) { group in
                switch group {
                case .single(let card):
                    vitalsCard(card)
                case .pair(let first, let second):
                    HStack(alignment: .top, spacing: theme.spacing.stack) {
                        vitalsCard(first)
                        vitalsCard(second)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
    }

    private var groupedVitalsCards: [VitalsLayoutGroup] {
        let cards = theme.visibleVitalsCards
        var groups: [VitalsLayoutGroup] = []
        var index = 0
        while index < cards.count {
            let current = cards[index]
            if index + 1 < cards.count {
                let next = cards[index + 1]
                let isNetworkBattery = (current == .network && next == .battery) || (current == .battery && next == .network)
                if isNetworkBattery {
                    groups.append(.pair(current, next))
                    index += 2
                    continue
                }
            }
            groups.append(.single(current))
            index += 1
        }
        return groups
    }

    @ViewBuilder
    private func vitalsCard(_ card: VitalsCardID) -> some View {
        switch card {
        case .health:
            HealthSummaryCard(summary: healthSummary)
        case .cpu:
            cpuCard
        case .memory:
            memoryCard
        case .network:
            networkCard
        case .battery:
            batteryCard
        case .topProcess:
            topProcessCard
        }
    }

    private var cpuCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("CPU")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int(monitor.cpuUsage))%")
                    .font(.headline.monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.snappy, value: monitor.cpuUsage)
                Button("Last hour", action: onShowLastHour)
                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
            }
            SparklineChart(
                title: "CPU",
                values: monitor.vitalSamples.map(\.cpu),
                domain: 0...100,
                color: theme.accentColor
            )
        }
        .padding(theme.spacing.cardPadding)
        .liquidGlassCard()
    }

    private var memoryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Memory")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int((monitor.usedMemoryGB / max(monitor.totalMemoryGB, 1)) * 100))% · \(String(format: "%.1f", monitor.usedMemoryGB))/\(String(format: "%.0f", monitor.totalMemoryGB)) GB")
                    .font(.subheadline.monospacedDigit())
                    .contentTransition(.numericText())
                    .animation(.snappy, value: monitor.usedMemoryGB)
            }
            SparklineChart(
                title: "RAM",
                values: monitor.vitalSamples.map(\.ramPercent),
                domain: 0...100,
                color: theme.chartSecondaryColor
            )
        }
        .padding(theme.spacing.cardPadding)
        .liquidGlassCard()
    }

    private var networkCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Network")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
            Text("↓ \(monitor.downloadSpeedText)")
                .font(.caption.monospacedDigit())
                .contentTransition(.numericText())
            Text("↑ \(monitor.uploadSpeedText)")
                .font(.caption.monospacedDigit())
                .contentTransition(.numericText())
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private var batteryCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Battery")
                .font(.caption.weight(.semibold))
                .foregroundStyle(theme.secondaryTextColor)
            Text(monitor.batterySummaryText)
                .font(.caption.monospacedDigit())
                .lineLimit(2)
                .minimumScaleFactor(0.8)
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private var topProcessCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Top Process:")
                Spacer()
                Text(monitor.topProcessPID > 0 ? "\(monitor.topProcessName) (\(monitor.topProcessPID))" : "—")
                    .bold()
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            HStack {
                Text(monitor.topProcessSignature)
                    .font(.caption)
                    .foregroundStyle(signatureColor)
                Spacer()
                Button("Force Quit") {
                    pendingQuitPID = monitor.topProcessPID
                    pendingQuitName = monitor.topProcessName
                    showForceQuitConfirm = true
                }
                .buttonStyle(IslandPillButtonStyle(role: .destructive))
                .disabled(!canForceQuit)
            }
            HStack {
                Text("Thermal State:")
                Spacer()
                Text(monitor.thermalState)
                    .bold()
                    .foregroundStyle(thermalColor)
            }
        }
        .padding(theme.spacing.cardPadding)
        .liquidGlassCard()
    }

    private var signatureColor: Color {
        switch monitor.topProcessSignature {
        case "Apple-signed": return theme.goodColor
        case "Third-party signed": return theme.secondaryTextColor
        case "Unsigned": return theme.warningColor
        default: return theme.secondaryTextColor
        }
    }

    private var thermalColor: Color {
        switch monitor.thermalState {
        case "Critical": return theme.criticalColor
        case "Serious", "Fair": return theme.warningColor
        default: return theme.goodColor
        }
    }

    private var healthSummary: HealthSummary {
        let ramPercent = monitor.totalMemoryGB > 0 ? (monitor.usedMemoryGB / monitor.totalMemoryGB) * 100 : 0
        let topProcess = monitor.topProcessPID > 0 ? monitor.topProcessName : "a background process"

        if monitor.thermalState == "Critical" {
            return HealthSummary(
                title: "Mac is overheating",
                detail: "Temperature is critical, so macOS may slow the Mac down to cool off. Close heavy apps and give it a few minutes.",
                icon: "thermometer.sun.fill",
                tint: theme.criticalColor
            )
        }
        if monitor.thermalState == "Serious" {
            return HealthSummary(
                title: "Mac is running hot",
                detail: "Heat is high enough that performance may dip. \(topProcess) is currently the busiest process.",
                icon: "thermometer.medium",
                tint: theme.warningColor
            )
        }
        if monitor.cpuUsage >= cpuThreshold {
            return HealthSummary(
                title: "CPU is causing slowdowns",
                detail: "Processor use is at \(Int(monitor.cpuUsage))%, above your \(Int(cpuThreshold))% alert line. \(topProcess) is using the most CPU right now.",
                icon: "cpu",
                tint: theme.warningColor
            )
        }
        if ramPercent >= ramThreshold {
            return HealthSummary(
                title: "Memory is under pressure",
                detail: String(format: "About %.1f of %.1f GB of memory is in use. macOS may compress memory, which can make apps feel slower.", monitor.usedMemoryGB, monitor.totalMemoryGB),
                icon: "memorychip",
                tint: theme.warningColor
            )
        }
        if monitor.thermalState == "Fair" || monitor.cpuUsage >= 70 || ramPercent >= max(50, ramThreshold - 10) {
            return HealthSummary(
                title: "Mac is working hard",
                detail: "CPU, memory, or temperature is elevated, but the Mac is still in a usable range. Watch \(topProcess) if things start to feel slow.",
                icon: "gauge.with.dots.needle.67percent",
                tint: theme.warningColor
            )
        }
        return HealthSummary(
            title: "Mac is running smoothly",
            detail: "CPU, memory, and temperature are all in a comfortable range. Nothing here looks like it is slowing the Mac down.",
            icon: "checkmark.circle.fill",
            tint: theme.goodColor
        )
    }
}

private enum VitalsLayoutGroup: Identifiable {
    case single(VitalsCardID)
    case pair(VitalsCardID, VitalsCardID)

    var id: String {
        switch self {
        case .single(let card):
            return card.rawValue
        case .pair(let first, let second):
            return "\(first.rawValue)-\(second.rawValue)"
        }
    }
}

struct LockSessionSummaryCard: View {
    let summary: String
    let onDismiss: () -> Void
    @EnvironmentObject private var theme: AppearanceTheme

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "lock.open.fill")
                .foregroundStyle(theme.secondaryTextColor)
            Text(summary)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Dismiss", action: onDismiss)
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }
}

struct HealthSummary {
    let title: String
    let detail: String
    let icon: String
    let tint: Color
}

struct HealthSummaryCard: View {
    let summary: HealthSummary
    @EnvironmentObject private var theme: AppearanceTheme

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: summary.icon)
                .font(.title2)
                .foregroundStyle(summary.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(summary.title)
                    .font(.subheadline.weight(.semibold))
                Text(summary.detail)
                    .font(.caption)
                    .lineLimit(3)
                    .truncationMode(.tail)
            }
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
        .overlay {
            RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
                .fill(summary.tint.opacity(0.12))
                .allowsHitTesting(false)
        }
    }
}

struct SleepAssertionsSection: View {
    let assertions: [SleepAssertion]
    @EnvironmentObject private var theme: AppearanceTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Keeping Your Mac Awake")
                .font(.subheadline.weight(.semibold))

            if assertions.isEmpty {
                Text("Nothing is keeping your Mac awake.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
            } else {
                ForEach(assertions) { assertion in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(assertion.processName)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(assertion.heldFor)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(theme.secondaryTextColor)
                        }
                        Text(assertion.reason)
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryTextColor)
                            .lineLimit(2)
                    }
                }
            }
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }
}

struct OpenAppsTab: View {
    @ObservedObject var monitor: AppCoordinator
    var onBoost: () -> Void = {}
    @EnvironmentObject private var theme: AppearanceTheme
    @State private var showForceQuitConfirm = false
    @State private var pendingPID: pid_t = 0
    @State private var pendingName = ""
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.stack) {
            HStack {
                Text("Apps")
                    .font(.headline)
                Spacer()
                Button(monitor.areNonCriticalAlertsMuted ? "Boost on" : "Boost") {
                    onBoost()
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
            }

            SleepAssertionsSection(assertions: monitor.sleepAssertions)

            HStack {
                Text("Apps are sorted by current CPU and memory impact.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
                Spacer()
                Button(showDetails ? "Hide details" : "Show details") {
                    showDetails.toggle()
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
            }

            if monitor.openApps.isEmpty {
                Text("No user-facing apps are open.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
            } else {
                LazyVStack(spacing: theme.spacing.stack) {
                    ForEach(monitor.openApps) { app in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                if let icon = app.icon {
                                    Image(nsImage: icon)
                                        .resizable()
                                        .frame(width: 18, height: 18)
                                }
                                Text(app.name)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text(app.impact.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(badgeColor(app.impact).opacity(0.18), in: Capsule())
                                    .foregroundStyle(badgeColor(app.impact))
                            }
                            HStack(spacing: 10) {
                                Text("CPU \(app.cpuPercent, format: .number.precision(.fractionLength(1)))%")
                                Text("RAM \(app.ramMB, format: .number.precision(.fractionLength(0))) MB")
                            }
                            .font(.caption)
                            .foregroundStyle(theme.secondaryTextColor)
                            .contentTransition(.numericText())
                            .animation(.snappy, value: app.cpuPercent)
                            if let tip = app.tip {
                                Text(tip)
                                    .font(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if showDetails {
                                Text("Process ID \(app.pid)")
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryTextColor)
                            }
                            HStack {
                                Button("Quit") {
                                    monitor.quitApplication(pid: app.pid, name: app.name, force: false)
                                }
                                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                                .disabled(app.pid == ProcessInfo.processInfo.processIdentifier)

                                Button("Force Quit") {
                                    pendingPID = app.pid
                                    pendingName = app.name
                                    showForceQuitConfirm = true
                                }
                                .buttonStyle(IslandPillButtonStyle(role: .destructive))
                                .disabled(app.pid == ProcessInfo.processInfo.processIdentifier)
                            }
                        }
                        .padding(theme.spacing.cardPadding)
                        .liquidGlassCard()
                        .modifier(HoverScaleRow())
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .alert("Force Quit \(pendingName)?", isPresented: $showForceQuitConfirm) {
            Button("Force Quit", role: .destructive) {
                monitor.quitApplication(pid: pendingPID, name: pendingName, force: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This immediately terminates \(pendingName). Unsaved work in that app will be lost.")
        }
    }

    private func badgeColor(_ impact: AppImpactLevel) -> Color {
        switch impact {
        case .low: return theme.goodColor
        case .moderate: return theme.warningColor
        case .heavy: return theme.criticalColor
        }
    }
}

struct FlightRecorderView: View {
    let samples: [FlightSample]
    let onBack: () -> Void
    @EnvironmentObject private var theme: AppearanceTheme
    @State private var hoveredSample: FlightSample?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    onBack()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                Spacer()
                Text("Last hour")
                    .font(.subheadline.weight(.semibold))
            }

            if samples.count < 2 {
                Text("Collecting the last hour of samples…")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                Chart {
                    ForEach(samples) { sample in
                        LineMark(
                            x: .value("Time", sample.date),
                            y: .value("CPU", sample.cpu)
                        )
                        .foregroundStyle(theme.accentColor)
                        .interpolationMethod(.catmullRom)

                        LineMark(
                            x: .value("Time", sample.date),
                            y: .value("Memory", sample.ramPercent)
                        )
                        .foregroundStyle(theme.chartSecondaryColor)
                        .interpolationMethod(.catmullRom)
                    }
                    if let hoveredSample {
                        RuleMark(x: .value("Time", hoveredSample.date))
                            .foregroundStyle(theme.textColor.opacity(0.35))
                    }
                }
                .chartYScale(domain: 0...100)
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4))
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    hoveredSample = sample(at: location, proxy: proxy, geometry: geometry)
                                case .ended:
                                    hoveredSample = nil
                                }
                            }
                    }
                }
                .frame(height: 160)

                HStack(spacing: 12) {
                    Label("CPU", systemImage: "circle.fill")
                        .foregroundStyle(theme.accentColor)
                    Label("Memory", systemImage: "circle.fill")
                        .foregroundStyle(theme.chartSecondaryColor)
                }
                .font(.caption2)

                if let hoveredSample {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hoveredSample.date.formatted(date: .omitted, time: .standard))
                            .font(.caption.weight(.semibold))
                        Text("CPU \(Int(hoveredSample.cpu.rounded()))% · Memory \(Int(hoveredSample.ramPercent.rounded()))% · \(hoveredSample.thermalState)")
                            .font(.caption)
                        Text("Top process: \(hoveredSample.topProcess)")
                            .font(.caption)
                    }
                } else {
                    Text("Hover the chart to see the top process at that moment.")
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                }
            }
        }
    }

    private func sample(at location: CGPoint, proxy: ChartProxy, geometry: GeometryProxy) -> FlightSample? {
        guard let plotAnchor = proxy.plotFrame else { return nil }
        let plotFrame = geometry[plotAnchor]
        let x = location.x - plotFrame.origin.x
        guard let date: Date = proxy.value(atX: x) else { return nil }
        return samples.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
    }
}

struct SparklineChart: View {
    let title: String
    let values: [Double]
    let domain: ClosedRange<Double>
    let color: Color
    @EnvironmentObject private var theme: AppearanceTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if values.count < 2 {
                RoundedRectangle(cornerRadius: 6)
                    .fill(color.opacity(0.08))
                    .frame(height: 34)
                    .overlay {
                        Text("Collecting samples…")
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryTextColor)
                    }
            } else {
                Chart(Array(values.enumerated()), id: \.offset) { index, value in
                    AreaMark(
                        x: .value("Sample", index),
                        yStart: .value("Baseline", domain.lowerBound),
                        yEnd: .value(title, value)
                    )
                    .foregroundStyle(color.opacity(0.28))
                    .interpolationMethod(.catmullRom)

                    LineMark(
                        x: .value("Sample", index),
                        y: .value(title, value)
                    )
                    .foregroundStyle(color)
                    .interpolationMethod(.catmullRom)
                }
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .chartYScale(domain: domain)
                .chartLegend(.hidden)
                .drawingGroup()
                .frame(height: 34)
            }
        }
    }
}

struct SecurityCheckupCard: View {
    let checks: [SecurityCheckItem]
    @EnvironmentObject private var theme: AppearanceTheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Security Checkup")
                .font(.subheadline.weight(.semibold))
            ForEach(checks) { check in
                HStack(alignment: .top, spacing: 8) {
                    Text(check.name)
                        .font(.caption.weight(.semibold))
                        .frame(width: 72, alignment: .leading)
                    Text(check.state.rawValue)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(color(for: check.state))
                        .frame(width: 58, alignment: .leading)
                    Text(check.explanation)
                        .font(.caption)
                        .foregroundStyle(theme.secondaryTextColor)
                        .lineLimit(1)
                }
            }
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private func color(for state: SecurityCheckState) -> Color {
        switch state {
        case .on: return theme.goodColor
        case .off: return theme.warningColor
        case .unknown: return theme.secondaryTextColor
        }
    }
}

struct EventLogTab: View {
    @ObservedObject var monitor: AppCoordinator
    @EnvironmentObject private var theme: AppearanceTheme
    @State private var searchText = ""
    @State private var severityFilter: EventSeverity?
    @State private var showDetails = false

    private var filteredEvents: [EventLogEntry] {
        monitor.eventLog.filter { entry in
            let matchesSeverity = severityFilter == nil || entry.severity == severityFilter
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard matchesSeverity else { return false }
            guard !query.isEmpty else { return true }
            return entry.source.localizedCaseInsensitiveContains(query)
                || entry.message.localizedCaseInsensitiveContains(query)
                || entry.severity.rawValue.localizedCaseInsensitiveContains(query)
                || entry.timestamp.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: theme.spacing.stack) {
            if let summary = monitor.lockSessionSummary {
                LockSessionSummaryCard(summary: summary) {
                    monitor.dismissLockSessionSummary()
                }
            }

            SecurityCheckupCard(checks: monitor.securityChecks)

            HStack {
                TextField("Search events", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                Button(showDetails ? "Hide details" : "Show details") {
                    showDetails.toggle()
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
            }

            HStack {
                Picker("Severity", selection: $severityFilter) {
                    Text("All").tag(Optional<EventSeverity>.none)
                    ForEach(EventSeverity.allCases) { severity in
                        Text(severity.rawValue).tag(Optional(severity))
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 140)

                Spacer()

                Button("Export") {
                    exportCSV()
                }
                .buttonStyle(IslandPillButtonStyle(role: .secondary))
                .disabled(filteredEvents.isEmpty)
            }

            if showDetails {
                systemLogDetails
            }

            if filteredEvents.isEmpty {
                Text(monitor.eventLog.isEmpty ? "No events yet." : "No events match this search.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                LazyVStack(spacing: theme.spacing.stack) {
                    ForEach(filteredEvents) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(entry.severity.rawValue)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(color(for: entry.severity))
                                Text(entry.timestamp)
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryTextColor)
                                Spacer()
                            }
                            HStack(alignment: .firstTextBaseline) {
                                Text(entry.message)
                                    .font(.caption)
                                    .lineLimit(3)
                                if entry.count > 1 {
                                    Text("×\(entry.count)")
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(theme.secondaryTextColor)
                                }
                            }
                            if showDetails {
                                Text(entry.source)
                                    .font(.caption2)
                                    .foregroundStyle(theme.secondaryTextColor)
                            }
                            HStack {
                                if let ejectPath = entry.ejectPath {
                                    Button("Eject") {
                                        monitor.ejectMountedVolume(at: ejectPath)
                                    }
                                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
                                }
                                if let ignoreKey = entry.ignoreKey {
                                    Button("Ignore this app/item") {
                                        monitor.ignoreAlertItem(key: ignoreKey, label: entry.ignoreLabel ?? ignoreKey)
                                    }
                                    .buttonStyle(IslandPillButtonStyle(role: .secondary))
                                }
                            }
                        }
                        .padding(theme.spacing.cardPadding)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .liquidGlassCard()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .onAppear {
            monitor.alertsTabVisible = true
            monitor.markAlertsRead()
            monitor.refreshSecurityCheckup()
        }
        .onDisappear {
            monitor.alertsTabVisible = false
        }
    }

    private var systemLogDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("System log errors")
                .font(.subheadline.weight(.semibold))
            if monitor.systemErrors.isEmpty {
                Text("No system log errors recorded.")
                    .font(.caption)
                    .foregroundStyle(theme.secondaryTextColor)
            } else {
                ForEach(monitor.systemErrors) { error in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(error.timestamp)
                                .font(.caption2)
                                .foregroundStyle(theme.secondaryTextColor)
                            Spacer()
                            if error.count > 1 {
                                Text("×\(error.count)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(theme.secondaryTextColor)
                            }
                        }
                        Text(error.message)
                            .font(.caption)
                            .lineLimit(3)
                        Text(error.subsystem.isEmpty ? "system" : error.subsystem)
                            .font(.caption2)
                            .foregroundStyle(theme.secondaryTextColor)
                    }
                }
            }
        }
        .padding(theme.spacing.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassCard()
    }

    private func color(for severity: EventSeverity) -> Color {
        switch severity {
        case .info: return theme.secondaryTextColor
        case .warning: return theme.warningColor
        case .error: return theme.criticalColor
        case .critical: return theme.criticalColor
        }
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "MacCheck-EventLog.csv"
        panel.title = "Export Event Log"

        NSApplication.shared.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        var rows = ["timestamp,severity,source,message,count"]
        for entry in filteredEvents {
            rows.append([
                csvEscape(entry.timestamp),
                csvEscape(entry.severity.rawValue),
                csvEscape(entry.source),
                csvEscape(entry.message),
                csvEscape("\(entry.count)")
            ].joined(separator: ","))
        }

        try? rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private func csvEscape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return value
    }
}
