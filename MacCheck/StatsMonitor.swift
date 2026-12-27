import AppKit
import Darwin
import Foundation

enum AppImpactLevel: String {
    case low = "Low"
    case moderate = "Moderate"
    case heavy = "Heavy"
}

struct AppImpact: Identifiable, @unchecked Sendable {
    var id: pid_t { pid }
    let pid: pid_t
    let name: String
    let cpuPercent: Double
    let ramMB: Double
    let impact: AppImpactLevel
    let tip: String?
    let icon: NSImage?
}

struct SystemSample {
    var cpuUsage: Double?
    var usedMemoryGB: Double
    var totalMemoryGB: Double
    var topProcessName: String
    var topProcessPID: pid_t
    var topProcessPath: String
    var topProcessCPU: Double
}

/// Samples host CPU, physical memory, and the busiest process.
/// CPU and per-process figures are deltas, so the first sample establishes a baseline.
nonisolated final class StatsMonitor: @unchecked Sendable {
    private struct CPUTicks {
        var user: UInt64
        var system: UInt64
        var idle: UInt64
        var nice: UInt64

        var busy: UInt64 { user + system + nice }
        var total: UInt64 { busy + idle }
    }

    private var previousCPUTicks: CPUTicks?
    private var previousProcessTime: [pid_t: UInt64] = [:]
    private var previousSampleDate: Date?
    private var previousAppTimes: [pid_t: UInt64] = [:]
    private var previousAppSampleDate: Date?
    private var openAppsScanID = 0
    private let iconCache = AppIconCache()

    func sample() -> SystemSample {
        let now = Date()
        let elapsed = previousSampleDate.map { now.timeIntervalSince($0) } ?? 0
        let cpu = readCPUUsage()
        let memory = readMemoryGB()
        let processTimes = currentProcessTimes()
        let top = busiestProcess(processTimes: processTimes, elapsed: elapsed)
        previousProcessTime = processTimes
        previousSampleDate = now

        return SystemSample(
            cpuUsage: cpu,
            usedMemoryGB: memory.used,
            totalMemoryGB: memory.total,
            topProcessName: top?.name ?? "—",
            topProcessPID: top?.pid ?? 0,
            topProcessPath: top.map { processPath(pid: $0.pid) } ?? "",
            topProcessCPU: top?.percent ?? 0
        )
    }

    func refreshOpenApps(totalRAMGB: Double) async -> [AppImpact] {
        openAppsScanID += 1
        let scanID = openAppsScanID
        let previousTimes = previousAppTimes
        let elapsed = previousAppSampleDate.map { Date().timeIntervalSince($0) } ?? 0
        let iconCache = iconCache

        let result = await Task.detached(priority: .utility) {
            OpenAppsScanner.scan(
                previousTimes: previousTimes,
                elapsed: elapsed,
                totalRAMGB: totalRAMGB,
                iconCache: iconCache
            )
        }.value

        guard scanID == openAppsScanID else { return result.apps }
        previousAppTimes = result.times
        previousAppSampleDate = Date()
        return result.apps
    }

    private func readCPUUsage() -> Double? {
        var processorCount: natural_t = 0
        var processorInfo: processor_info_array_t?
        var processorInfoCount: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &processorCount,
            &processorInfo,
            &processorInfoCount
        )
        guard result == KERN_SUCCESS, let processorInfo, processorCount > 0 else {
            return nil
        }
        defer {
            let byteCount = vm_size_t(processorInfoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: processorInfo)), byteCount)
        }

        var user: UInt64 = 0
        var system: UInt64 = 0
        var idle: UInt64 = 0
        var nice: UInt64 = 0
        let statesPerCPU = Int(CPU_STATE_MAX)

        for index in 0..<Int(processorCount) {
            let base = index * statesPerCPU
            user += UInt64(processorInfo[base + Int(CPU_STATE_USER)])
            system += UInt64(processorInfo[base + Int(CPU_STATE_SYSTEM)])
            idle += UInt64(processorInfo[base + Int(CPU_STATE_IDLE)])
            nice += UInt64(processorInfo[base + Int(CPU_STATE_NICE)])
        }

        let snapshot = CPUTicks(user: user, system: system, idle: idle, nice: nice)
        defer { previousCPUTicks = snapshot }
        guard let previous = previousCPUTicks,
              snapshot.total >= previous.total,
              snapshot.busy >= previous.busy else {
            return nil
        }

        let totalDelta = snapshot.total - previous.total
        guard totalDelta > 0 else { return nil }
        let busyDelta = snapshot.busy - previous.busy
        return min(100, Double(busyDelta) / Double(totalDelta) * 100)
    }

    private func readMemoryGB() -> (used: Double, total: Double) {
        let gigabyte = 1024.0 * 1024.0 * 1024.0
        let totalBytes = Double(ProcessInfo.processInfo.physicalMemory)
        let total = totalBytes / gigabyte

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer -> kern_return_t in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return (0, total)
        }

        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS, pageSize > 0 else {
            return (0, total)
        }

        // Activity Monitor "Memory Used" is anonymous app pages + wired + compressed.
        let internalPages = UInt64(stats.internal_page_count)
        let purgeablePages = UInt64(stats.purgeable_count)
        let appPages = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        let usedPages = appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        let used = Double(usedPages * UInt64(pageSize)) / gigabyte
        return (used, total)
    }

    private func currentProcessTimes() -> [pid_t: UInt64] {
        var current: [pid_t: UInt64] = [:]
        for pid in runningPIDs() {
            if let cpuNanoseconds = processCPUNanoseconds(pid: pid) {
                current[pid] = cpuNanoseconds
            }
        }
        return current
    }

    private func busiestProcess(processTimes: [pid_t: UInt64], elapsed: TimeInterval) -> (name: String, pid: pid_t, percent: Double)? {
        var bestPID: pid_t = 0
        var bestDelta: UInt64 = 0

        let ownPID = ProcessInfo.processInfo.processIdentifier
        for (pid, cpuNanoseconds) in processTimes {
            guard pid != ownPID else { continue }
            guard elapsed > 0, let previous = previousProcessTime[pid], cpuNanoseconds >= previous else { continue }
            let delta = cpuNanoseconds - previous
            if delta > bestDelta {
                bestDelta = delta
                bestPID = pid
            }
        }

        guard bestPID > 0, elapsed > 0, bestDelta > 0 else { return nil }
        return (processName(pid: bestPID), bestPID, cpuPercent(deltaNanoseconds: bestDelta, elapsed: elapsed))
    }

    private func cpuPercent(deltaNanoseconds: UInt64, elapsed: TimeInterval) -> Double {
        OpenAppsScanner.cpuPercent(deltaNanoseconds: deltaNanoseconds, elapsed: elapsed)
    }

    private func runningPIDs() -> [pid_t] {
        let bufferSize = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard bufferSize > 0 else { return [] }
        let count = Int(bufferSize) / MemoryLayout<pid_t>.stride
        var pids = [pid_t](repeating: 0, count: count)
        let written = pids.withUnsafeMutableBufferPointer { buffer in
            proc_listpids(UInt32(PROC_ALL_PIDS), 0, buffer.baseAddress, bufferSize)
        }
        guard written > 0 else { return [] }
        let filled = Int(written) / MemoryLayout<pid_t>.stride
        return pids.prefix(filled).filter { $0 > 0 }
    }

    private func processCPUNanoseconds(pid: pid_t) -> UInt64? {
        guard let info = processTaskInfo(pid: pid) else { return nil }
        return info.pti_total_user &+ info.pti_total_system
    }

    private func processTaskInfo(pid: pid_t) -> proc_taskinfo? {
        OpenAppsScanner.processTaskInfo(pid: pid)
    }

    private func processName(pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "pid \(pid)" }
        return utf8String(from: buffer)
    }

    private func processPath(pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "" }
        return utf8String(from: buffer)
    }
}

nonisolated private final class AppIconCache: @unchecked Sendable {
    private let lock = NSLock()
    private var icons: [String: NSImage] = [:]

    func icon(for app: NSRunningApplication) -> NSImage? {
        let key = app.bundleIdentifier ?? "pid:\(app.processIdentifier)"
        lock.lock()
        if let cached = icons[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        guard let image = app.icon else { return nil }
        lock.lock()
        icons[key] = image
        lock.unlock()
        return image
    }
}

nonisolated private enum OpenAppsScanner {
    static func scan(
        previousTimes: [pid_t: UInt64],
        elapsed: TimeInterval,
        totalRAMGB: Double,
        iconCache: AppIconCache
    ) -> (apps: [AppImpact], times: [pid_t: UInt64]) {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        var times: [pid_t: UInt64] = [:]
        let impacts = running.compactMap { app -> AppImpact? in
            let pid = app.processIdentifier
            guard pid > 0, let info = processTaskInfo(pid: pid) else { return nil }

            let current = info.pti_total_user &+ info.pti_total_system
            times[pid] = current

            let cpu: Double
            if elapsed > 0, let previous = previousTimes[pid], current >= previous {
                cpu = cpuPercent(deltaNanoseconds: current - previous, elapsed: elapsed)
            } else {
                cpu = 0
            }

            let ramMB = Double(info.pti_resident_size) / (1024.0 * 1024.0)
            let name = app.localizedName ?? "pid \(pid)"
            let impact = impactLevel(cpu: cpu, ramMB: ramMB, totalRAMGB: totalRAMGB)
            return AppImpact(
                pid: pid,
                name: name,
                cpuPercent: cpu,
                ramMB: ramMB,
                impact: impact,
                tip: optimizationTip(name: name, cpu: cpu, ramMB: ramMB, impact: impact),
                icon: iconCache.icon(for: app)
            )
        }

        let sorted = impacts.sorted { lhs, rhs in
            impactScore(lhs) > impactScore(rhs)
        }
        return (sorted, times)
    }

    static func cpuPercent(deltaNanoseconds: UInt64, elapsed: TimeInterval) -> Double {
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let percent = Double(deltaNanoseconds) / (elapsed * 1_000_000_000) / Double(cores) * 100
        return min(100, max(0, percent))
    }

    static func processTaskInfo(pid: pid_t) -> proc_taskinfo? {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.stride)
        let written = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size)
        guard written == size else { return nil }
        return info
    }

    private static func impactLevel(cpu: Double, ramMB: Double, totalRAMGB: Double) -> AppImpactLevel {
        let heavyRAM = max(1200, totalRAMGB * 1024 * 0.12)
        let moderateRAM = max(400, totalRAMGB * 1024 * 0.05)
        if cpu >= 20 || ramMB >= heavyRAM { return .heavy }
        if cpu >= 6 || ramMB >= moderateRAM { return .moderate }
        return .low
    }

    private static func impactScore(_ app: AppImpact) -> Double {
        app.cpuPercent * 2 + app.ramMB / 80
    }

    private static func optimizationTip(name: String, cpu: Double, ramMB: Double, impact: AppImpactLevel) -> String? {
        guard impact != .low else { return nil }
        let lowered = name.lowercased()
        let isBrowser = ["safari", "chrome", "firefox", "edge", "brave", "arc", "opera"].contains { lowered.contains($0) }

        if isBrowser && (cpu >= 6 || ramMB >= 400) {
            return "\(name) is using a lot of resources. Closing unused tabs or windows should make the Mac feel quicker."
        }
        if ramMB >= 1200 && cpu < 6 {
            return "\(name) is holding a large amount of memory. Quitting and reopening it can clear leftover cache or a slow leak."
        }
        if cpu >= 20 {
            return "\(name) is using a large share of the CPU, which can make other apps feel slow until it settles."
        }
        if ramMB >= 400 {
            return "\(name) is using more memory than usual. Quit it if you are not actively using it."
        }
        return "\(name) is moderately busy. Give it a moment, or quit it if you do not need it right now."
    }
}
