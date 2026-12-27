import Darwin
import Foundation
import IOKit
import IOKit.ps

struct NetworkBatterySample: Sendable {
    var downloadBytesPerSecond: Double
    var uploadBytesPerSecond: Double
    var batteryPercent: Double?
    var isCharging: Bool
    var isPluggedIn: Bool
    var wattage: Double
    var cycleCount: Int?
    var healthPercent: Double?
    var hasBattery: Bool
}

struct CleartextHTTPHit: Sendable {
    var pid: pid_t
    var processName: String
    var remoteEndpoint: String
}

/// Reads interface throughput, cleartext HTTP sockets, and battery telemetry.
nonisolated final class NetworkBatteryMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var previousBytes: [String: (inBytes: UInt32, outBytes: UInt32)] = [:]
    private var previousSampleDate: Date?

    func sample() -> NetworkBatterySample {
        let now = Date()
        let counters = interfaceByteCounters()
        lock.lock()
        let previous = previousBytes
        let previousDate = previousSampleDate
        previousBytes = counters
        previousSampleDate = now
        lock.unlock()

        var download: Double = 0
        var upload: Double = 0
        if let previousDate {
            let elapsed = now.timeIntervalSince(previousDate)
            if elapsed > 0.2 {
                var inDelta: UInt64 = 0
                var outDelta: UInt64 = 0
                for (name, current) in counters {
                    guard let old = previous[name] else { continue }
                    inDelta += wrappedDelta(current.inBytes, old.inBytes)
                    outDelta += wrappedDelta(current.outBytes, old.outBytes)
                }
                download = Double(inDelta) / elapsed
                upload = Double(outDelta) / elapsed
            }
        }

        let battery = readBattery()
        return NetworkBatterySample(
            downloadBytesPerSecond: download,
            uploadBytesPerSecond: upload,
            batteryPercent: battery.percent,
            isCharging: battery.isCharging,
            isPluggedIn: battery.isPluggedIn,
            wattage: battery.wattage,
            cycleCount: battery.cycleCount,
            healthPercent: battery.healthPercent,
            hasBattery: battery.hasBattery
        )
    }

    func scanCleartextHTTP() -> [CleartextHTTPHit] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        process.arguments = ["-iTCP", "-sTCP:ESTABLISHED", "-n", "-P"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return []
        }

        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [] }

        var hits: [CleartextHTTPHit] = []
        var seen = Set<String>()
        for line in text.split(separator: "\n").dropFirst() {
            guard let hit = parseCleartextHit(String(line)) else { continue }
            let key = "\(hit.processName)|\(hit.remoteEndpoint)"
            if seen.insert(key).inserted {
                hits.append(hit)
            }
        }
        return hits
    }

    static func formatSpeed(_ bytesPerSecond: Double) -> String {
        let kilobytes = max(0, bytesPerSecond) / 1024
        if kilobytes >= 1024 {
            return String(format: "%.1f MB/s", kilobytes / 1024)
        }
        if kilobytes >= 10 {
            return String(format: "%.0f KB/s", kilobytes)
        }
        return String(format: "%.1f KB/s", kilobytes)
    }

    private func interfaceByteCounters() -> [String: (inBytes: UInt32, outBytes: UInt32)] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [:] }
        defer { freeifaddrs(head) }

        var counters: [String: (inBytes: UInt32, outBytes: UInt32)] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK) else { continue }
            guard let data = current.pointee.ifa_data else { continue }

            let name = utf8InterfaceName(current.pointee.ifa_name.map { UnsafePointer($0) })
            guard name.hasPrefix("en") else { continue }

            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            counters[name] = (stats.ifi_ibytes, stats.ifi_obytes)
        }
        return counters
    }

    private func wrappedDelta(_ current: UInt32, _ previous: UInt32) -> UInt64 {
        if current >= previous {
            return UInt64(current - previous)
        }
        return UInt64(current) + UInt64(UInt32.max) - UInt64(previous) + 1
    }

    private func parseCleartextHit(_ line: String) -> CleartextHTTPHit? {
        let columns = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard columns.count >= 9, let pid = pid_t(columns[1]) else { return nil }
        guard let nameField = columns.last(where: { $0.contains("->") }) else { return nil }
        let parts = nameField.components(separatedBy: "->")
        guard parts.count == 2 else { return nil }
        let remote = parts[1]
        guard remotePort(remote) == 80 else { return nil }

        let processName = resolvedProcessName(pid: pid, fallback: columns[0])
        guard !isBrowser(processName), processName != "MacCheck" else { return nil }
        return CleartextHTTPHit(pid: pid, processName: processName, remoteEndpoint: remote)
    }

    private func remotePort(_ endpoint: String) -> Int? {
        guard let colon = endpoint.lastIndex(of: ":") else { return nil }
        let portText = endpoint[endpoint.index(after: colon)...]
        return Int(portText)
    }

    private func resolvedProcessName(pid: pid_t, fallback: String) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        if length > 0 {
            return utf8String(from: buffer)
        }
        return fallback
    }

    private func isBrowser(_ name: String) -> Bool {
        let lowered = name.lowercased()
        let browsers = [
            "safari",
            "google chrome",
            "chrome",
            "chromium",
            "firefox",
            "microsoft edge",
            "msedge",
            "brave",
            "arc",
            "opera",
            "vivaldi",
            "orion",
            "duckduckgo",
            "tor browser",
            "sigmaos",
            "zen"
        ]
        return browsers.contains { lowered == $0 || lowered.contains($0) }
    }

    private func readBattery() -> (
        percent: Double?,
        isCharging: Bool,
        isPluggedIn: Bool,
        wattage: Double,
        cycleCount: Int?,
        healthPercent: Double?,
        hasBattery: Bool
    ) {
        let power = powerSourceState()
        guard let registry = smartBatteryProperties() else {
            return (power.percent, power.isCharging, power.isPluggedIn, 0, nil, nil, power.hasBattery)
        }

        let voltage = doubleValue(registry["Voltage"]) ?? doubleValue(registry["AppleRawBatteryVoltage"]) ?? 0
        let amperage = doubleValue(registry["InstantAmperage"]) ?? doubleValue(registry["Amperage"]) ?? 0
        let wattage = amperage * voltage / 1_000_000

        let batteryData = registry["BatteryData"] as? [String: Any]
        let design = doubleValue(registry["DesignCapacity"]) ?? doubleValue(batteryData?["DesignCapacity"])
        let rawMax = doubleValue(registry["AppleRawMaxCapacity"])
            ?? doubleValue(batteryData?["AppleRawMaxCapacity"])
            ?? doubleValue(batteryData?["FullChargeCapacity"])
        let health: Double?
        if let design, design > 0, let rawMax, rawMax > 0 {
            health = min(100, (rawMax / design) * 100)
        } else {
            health = nil
        }

        let cycles = intValue(registry["CycleCount"]) ?? intValue(batteryData?["CycleCount"])
        let percent = power.percent
            ?? doubleValue(registry["CurrentCapacity"])
        let charging = power.isCharging || boolValue(registry["IsCharging"])
        let plugged = power.isPluggedIn || boolValue(registry["ExternalConnected"])

        return (percent, charging, plugged, wattage, cycles, health, true)
    }

    private func smartBatteryProperties() -> [String: Any]? {
        guard let matching = IOServiceMatching("AppleSmartBattery") else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var properties: Unmanaged<CFMutableDictionary>?
        let status = IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0)
        guard status == KERN_SUCCESS, let properties else { return nil }
        return properties.takeRetainedValue() as? [String: Any]
    }

    private func powerSourceState() -> (percent: Double?, isCharging: Bool, isPluggedIn: Bool, hasBattery: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return (nil, false, false, false)
        }

        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            let type = description[kIOPSTypeKey] as? String
            guard type == kIOPSInternalBatteryType else { continue }

            let current = doubleValue(description[kIOPSCurrentCapacityKey])
            let maxCapacity = doubleValue(description[kIOPSMaxCapacityKey]) ?? 100
            let percent = (current != nil && maxCapacity > 0) ? (current! / maxCapacity) * 100 : current
            let charging = boolValue(description[kIOPSIsChargingKey])
            let state = description[kIOPSPowerSourceStateKey] as? String
            let plugged = state == kIOPSACPowerValue
            return (percent, charging, plugged, true)
        }
        return (nil, false, false, false)
    }

    private func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        return nil
    }

    private func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let value = value as? Int { return value }
        return nil
    }

    private func boolValue(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }
}
