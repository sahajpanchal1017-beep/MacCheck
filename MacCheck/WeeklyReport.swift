import AppKit
import Foundation
import UniformTypeIdentifiers

nonisolated struct DailySummary: Codable, Equatable, Sendable {
    var day: String
    var alertCount: Int
    var alertsBySource: [String: Int]
    var appSampleCounts: [String: Int]
    var appCPUTotals: [String: Double]
    var batterySampleCount: Int
    var batteryHealthSum: Double
    var batteryHealthMin: Double?
    var batteryHealthMax: Double?
    var latestBatteryHealth: Double?
    var latestCycleCount: Int?

    static func empty(day: String) -> DailySummary {
        DailySummary(
            day: day,
            alertCount: 0,
            alertsBySource: [:],
            appSampleCounts: [:],
            appCPUTotals: [:],
            batterySampleCount: 0,
            batteryHealthSum: 0,
            batteryHealthMin: nil,
            batteryHealthMax: nil,
            latestBatteryHealth: nil,
            latestCycleCount: nil
        )
    }
}

nonisolated struct WeeklyReport: Equatable, Sendable {
    var startDay: String
    var endDay: String
    var historyDayCount: Int
    var hasFullWeek: Bool
    var alertCount: Int
    var alertsBySource: [(source: String, count: Int)]
    var busiestApps: [(name: String, samples: Int, averageCPU: Double)]
    var latestBatteryHealth: Double?
    var averageBatteryHealth: Double?
    var minimumBatteryHealth: Double?
    var maximumBatteryHealth: Double?
    var latestCycleCount: Int?
    var hasBatterySamples: Bool

    static let empty = WeeklyReport(
        startDay: "",
        endDay: "",
        historyDayCount: 0,
        hasFullWeek: false,
        alertCount: 0,
        alertsBySource: [],
        busiestApps: [],
        latestBatteryHealth: nil,
        averageBatteryHealth: nil,
        minimumBatteryHealth: nil,
        maximumBatteryHealth: nil,
        latestCycleCount: nil,
        hasBatterySamples: false
    )

    var historyMessage: String? {
        guard !hasFullWeek else { return nil }
        if historyDayCount <= 0 {
            return "MacCheck has not recorded any history yet. A full weekly report needs 7 days."
        }
        let dayWord = historyDayCount == 1 ? "day" : "days"
        return "MacCheck has \(historyDayCount) \(dayWord) of history. A full weekly report needs 7 days."
    }

    static func == (lhs: WeeklyReport, rhs: WeeklyReport) -> Bool {
        lhs.startDay == rhs.startDay
            && lhs.endDay == rhs.endDay
            && lhs.historyDayCount == rhs.historyDayCount
            && lhs.hasFullWeek == rhs.hasFullWeek
            && lhs.alertCount == rhs.alertCount
            && lhs.alertsBySource.map(\.source) == rhs.alertsBySource.map(\.source)
            && lhs.alertsBySource.map(\.count) == rhs.alertsBySource.map(\.count)
            && lhs.busiestApps.map(\.name) == rhs.busiestApps.map(\.name)
            && lhs.busiestApps.map(\.samples) == rhs.busiestApps.map(\.samples)
            && lhs.latestBatteryHealth == rhs.latestBatteryHealth
            && lhs.averageBatteryHealth == rhs.averageBatteryHealth
            && lhs.minimumBatteryHealth == rhs.minimumBatteryHealth
            && lhs.maximumBatteryHealth == rhs.maximumBatteryHealth
            && lhs.latestCycleCount == rhs.latestCycleCount
            && lhs.hasBatterySamples == rhs.hasBatterySamples
    }
}

nonisolated enum WeeklyReportStore {
    static let retentionDays = 30

    static func load() -> [DailySummary] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([DailySummary].self, from: data)) ?? []
    }

    static func save(_ summaries: [DailySummary]) {
        let pruned = prune(summaries)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(pruned) else { return }
        let directory = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }

    static func prune(_ summaries: [DailySummary], now: Date = Date()) -> [DailySummary] {
        let cutoff = dayString(for: Calendar.current.date(byAdding: .day, value: -(retentionDays - 1), to: now) ?? now)
        return summaries
            .filter { $0.day >= cutoff }
            .sorted { $0.day < $1.day }
    }

    static func dayString(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("MacCheck/weekly-summaries.json", isDirectory: false)
    }
}

nonisolated enum WeeklyReportBuilder {
    static func report(from summaries: [DailySummary], now: Date = Date()) -> WeeklyReport {
        let calendar = Calendar.current
        let endDay = WeeklyReportStore.dayString(for: now)
        let startDate = calendar.date(byAdding: .day, value: -6, to: now) ?? now
        let startDay = WeeklyReportStore.dayString(for: startDate)
        let pruned = WeeklyReportStore.prune(summaries, now: now)
        let week = pruned.filter { $0.day >= startDay && $0.day <= endDay }

        let historyDayCount: Int
        if let first = pruned.first?.day, let firstDate = date(from: first) {
            let startOfFirst = calendar.startOfDay(for: firstDate)
            let startOfToday = calendar.startOfDay(for: now)
            historyDayCount = (calendar.dateComponents([.day], from: startOfFirst, to: startOfToday).day ?? 0) + 1
        } else {
            historyDayCount = 0
        }

        var alertCount = 0
        var alertsBySource: [String: Int] = [:]
        var appSampleCounts: [String: Int] = [:]
        var appCPUTotals: [String: Double] = [:]
        var batterySampleCount = 0
        var batteryHealthSum = 0.0
        var batteryHealthMin: Double?
        var batteryHealthMax: Double?
        var latestBatteryHealth: Double?
        var latestCycleCount: Int?

        for day in week {
            alertCount += day.alertCount
            for (source, count) in day.alertsBySource {
                alertsBySource[source, default: 0] += count
            }
            for (name, count) in day.appSampleCounts {
                appSampleCounts[name, default: 0] += count
            }
            for (name, total) in day.appCPUTotals {
                appCPUTotals[name, default: 0] += total
            }
            batterySampleCount += day.batterySampleCount
            batteryHealthSum += day.batteryHealthSum
            if let minHealth = day.batteryHealthMin {
                batteryHealthMin = min(batteryHealthMin ?? minHealth, minHealth)
            }
            if let maxHealth = day.batteryHealthMax {
                batteryHealthMax = max(batteryHealthMax ?? maxHealth, maxHealth)
            }
            if day.latestBatteryHealth != nil {
                latestBatteryHealth = day.latestBatteryHealth
            }
            if day.latestCycleCount != nil {
                latestCycleCount = day.latestCycleCount
            }
        }

        let rankedAlerts = alertsBySource
            .map { (source: $0.key, count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count == rhs.count {
                    return lhs.source.localizedStandardCompare(rhs.source) == .orderedAscending
                }
                return lhs.count > rhs.count
            }

        let busiestApps = appSampleCounts
            .map { name, samples in
                let average = samples > 0 ? (appCPUTotals[name] ?? 0) / Double(samples) : 0
                return (name: name, samples: samples, averageCPU: average)
            }
            .sorted { lhs, rhs in
                if lhs.samples == rhs.samples {
                    return lhs.averageCPU > rhs.averageCPU
                }
                return lhs.samples > rhs.samples
            }
            .prefix(5)

        return WeeklyReport(
            startDay: startDay,
            endDay: endDay,
            historyDayCount: historyDayCount,
            hasFullWeek: historyDayCount >= 7,
            alertCount: alertCount,
            alertsBySource: Array(rankedAlerts.prefix(6)),
            busiestApps: Array(busiestApps),
            latestBatteryHealth: latestBatteryHealth,
            averageBatteryHealth: batterySampleCount > 0 ? batteryHealthSum / Double(batterySampleCount) : nil,
            minimumBatteryHealth: batteryHealthMin,
            maximumBatteryHealth: batteryHealthMax,
            latestCycleCount: latestCycleCount,
            hasBatterySamples: batterySampleCount > 0
        )
    }

    private static func date(from day: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar.current
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone.current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: day)
    }
}

enum WeeklyReportPDF {
    static func data(for report: WeeklyReport) -> Data {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = NSMutableData()
        var mediaBox = page
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return Data()
        }

        context.beginPDFPage(nil)
        let text = reportText(report)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.black
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: page.insetBy(dx: 48, dy: 48), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attributed.length), path, nil)
        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    static func reportText(_ report: WeeklyReport) -> String {
        var lines: [String] = [
            "MacCheck Weekly Report",
            "\(report.startDay) to \(report.endDay)",
            ""
        ]
        if let message = report.historyMessage {
            lines.append(message)
            lines.append("")
        }

        lines.append("Alerts")
        lines.append("Total: \(report.alertCount)")
        if report.alertsBySource.isEmpty {
            lines.append("No alerts recorded in this period.")
        } else {
            for item in report.alertsBySource {
                lines.append("\(item.source): \(item.count)")
            }
        }
        lines.append("")

        lines.append("Busiest apps")
        if report.busiestApps.isEmpty {
            lines.append("No app activity recorded in this period.")
        } else {
            for app in report.busiestApps {
                lines.append("\(app.name): top process \(app.samples) times, average CPU \(Int(app.averageCPU.rounded()))%")
            }
        }
        lines.append("")

        lines.append("Battery health")
        if report.hasBatterySamples {
            if let latest = report.latestBatteryHealth {
                lines.append("Latest: \(Int(latest.rounded()))%")
            }
            if let average = report.averageBatteryHealth {
                lines.append("Average: \(Int(average.rounded()))%")
            }
            if let minimum = report.minimumBatteryHealth, let maximum = report.maximumBatteryHealth {
                lines.append("Range: \(Int(minimum.rounded()))% to \(Int(maximum.rounded()))%")
            }
            if let cycles = report.latestCycleCount {
                lines.append("Cycle count: \(cycles)")
            }
        } else {
            lines.append("No battery health samples were recorded in this period.")
        }
        return lines.joined(separator: "\n")
    }
}
