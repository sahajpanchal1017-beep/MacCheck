import Foundation
import IOKit

nonisolated enum BluetoothBatteryKind: String, Sendable {
    case airPods = "AirPods"
    case mouse = "Mouse"
    case keyboard = "Keyboard"
}

nonisolated struct BluetoothBatteryDevice: Identifiable, Equatable, Sendable {
    var id: String { "\(kind.rawValue)-\(name)" }
    let name: String
    let kind: BluetoothBatteryKind
    let batteryPercent: Int?
    let leftPercent: Int?
    let rightPercent: Int?
    let casePercent: Int?

    var hasReportedValue: Bool {
        batteryPercent != nil || leftPercent != nil || rightPercent != nil || casePercent != nil
    }
}

nonisolated struct BluetoothBatterySnapshot: Equatable, Sendable {
    var devices: [BluetoothBatteryDevice]
    var statusMessage: String

    static let checking = BluetoothBatterySnapshot(
        devices: [],
        statusMessage: "Checking Bluetooth batteries…"
    )
}

/// Reads AirPods, mouse, and keyboard battery levels from system reports.
/// Does not use CoreBluetooth or IOBluetooth, so no Bluetooth permission prompt is needed.
nonisolated enum BluetoothBatteryScanner {
    static func scan() -> BluetoothBatterySnapshot {
        var devices = profilerDevices()
        merge(&devices, with: registryDevices())
        let visible = devices
            .filter(\.hasReportedValue)
            .sorted { lhs, rhs in
                if lhs.kind.rawValue == rhs.kind.rawValue {
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
                return lhs.kind.rawValue < rhs.kind.rawValue
            }

        if visible.isEmpty {
            return BluetoothBatterySnapshot(
                devices: [],
                statusMessage: "No AirPods, mouse, or keyboard is reporting a battery level."
            )
        }
        return BluetoothBatterySnapshot(
            devices: visible,
            statusMessage: "Battery levels update when the accessory reports them."
        )
    }

    private static func profilerDevices() -> [BluetoothBatteryDevice] {
        guard
            let output = run("/usr/sbin/system_profiler", ["SPBluetoothDataType", "-json"]),
            let data = output.data(using: .utf8),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let blocks = json["SPBluetoothDataType"] as? [[String: Any]]
        else {
            return []
        }

        var devices: [BluetoothBatteryDevice] = []
        for block in blocks {
            for section in ["device_connected", "device_not_connected"] {
                guard let entries = block[section] as? [[String: Any]] else { continue }
                for entry in entries {
                    for (name, rawInfo) in entry {
                        guard let info = rawInfo as? [String: Any] else { continue }
                        guard let kind = kind(name: name, minorType: info["device_minorType"] as? String) else { continue }
                        let device = BluetoothBatteryDevice(
                            name: name,
                            kind: kind,
                            batteryPercent: percent(info["device_batteryLevelMain"] ?? info["device_batteryLevel"]),
                            leftPercent: percent(info["device_batteryLevelLeft"]),
                            rightPercent: percent(info["device_batteryLevelRight"]),
                            casePercent: percent(info["device_batteryLevelCase"])
                        )
                        if device.hasReportedValue {
                            devices.append(device)
                        }
                    }
                }
            }
        }
        return devices
    }

    private static func registryDevices() -> [BluetoothBatteryDevice] {
        var devices: [BluetoothBatteryDevice] = []
        for className in ["IOHIDDevice", "AppleDeviceManagementHIDEventService", "BNBMouseDevice", "AppleBluetoothHIDKeyboard"] {
            devices.append(contentsOf: devicesMatching(className))
        }
        return devices
    }

    private static func devicesMatching(_ className: String) -> [BluetoothBatteryDevice] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var devices: [BluetoothBatteryDevice] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            guard let percent = intProperty(service, "BatteryPercent") else { continue }
            let name = stringProperty(service, "Product") ?? stringProperty(service, "ProductName") ?? className
            guard let kind = kind(
                name: name,
                minorType: nil,
                usagePage: intProperty(service, "PrimaryUsagePage"),
                usage: intProperty(service, "PrimaryUsage")
            ) else {
                continue
            }
            devices.append(
                BluetoothBatteryDevice(
                    name: name,
                    kind: kind,
                    batteryPercent: percent,
                    leftPercent: nil,
                    rightPercent: nil,
                    casePercent: nil
                )
            )
        }
        return devices
    }

    private static func merge(_ devices: inout [BluetoothBatteryDevice], with extras: [BluetoothBatteryDevice]) {
        for extra in extras {
            if let index = devices.firstIndex(where: { $0.name == extra.name && $0.kind == extra.kind }) {
                let current = devices[index]
                devices[index] = BluetoothBatteryDevice(
                    name: current.name,
                    kind: current.kind,
                    batteryPercent: current.batteryPercent ?? extra.batteryPercent,
                    leftPercent: current.leftPercent ?? extra.leftPercent,
                    rightPercent: current.rightPercent ?? extra.rightPercent,
                    casePercent: current.casePercent ?? extra.casePercent
                )
            } else {
                devices.append(extra)
            }
        }
    }

    private static func kind(
        name: String,
        minorType: String?,
        usagePage: Int? = nil,
        usage: Int? = nil
    ) -> BluetoothBatteryKind? {
        let loweredName = name.lowercased()
        let loweredType = (minorType ?? "").lowercased()

        if loweredName.contains("airpods") || loweredName.contains("beats") || loweredType.contains("headphone") || loweredType.contains("headset") {
            return .airPods
        }
        if loweredType.contains("mouse") || loweredName.contains("mouse") || (usagePage == 1 && usage == 2) {
            return .mouse
        }
        if loweredType.contains("keyboard") || loweredName.contains("keyboard") || (usagePage == 1 && (usage == 6 || usage == 7)) {
            return .keyboard
        }
        return nil
    }

    private static func percent(_ value: Any?) -> Int? {
        if let number = value as? Int {
            return clamped(number)
        }
        if let number = value as? NSNumber {
            return clamped(number.intValue)
        }
        guard let text = value as? String else { return nil }
        let digits = text.filter(\.isNumber)
        guard let number = Int(digits) else { return nil }
        return clamped(number)
    }

    private static func clamped(_ value: Int) -> Int? {
        guard (0...100).contains(value) else { return nil }
        return value
    }

    private static func stringProperty(_ service: io_service_t, _ key: String) -> String? {
        guard let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        let text = value as? String
        return (text?.isEmpty == false) ? text : nil
    }

    private static func intProperty(_ service: io_service_t, _ key: String) -> Int? {
        guard let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() else {
            return nil
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        if let number = value as? Int {
            return number
        }
        return nil
    }

    private static func run(_ path: String, _ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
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
