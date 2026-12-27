import Foundation

struct SleepAssertion: Identifiable, Sendable {
    var id: String { "\(pid)-\(assertionID)" }
    let pid: pid_t
    let processName: String
    let assertionID: String
    let heldFor: String
    let reason: String
}

/// Parses `pmset -g assertions` for processes that are keeping the Mac awake.
nonisolated enum SleepAssertionScanner {
    static func scan(excludingPID: pid_t) -> [SleepAssertion] {
        guard let output = runPmset() else { return [] }
        return parse(output, excludingPID: excludingPID)
    }

    static func parse(_ output: String, excludingPID: pid_t) -> [SleepAssertion] {
        let pattern = #"pid (\d+)\(([^)]+)\): \[([^\]]+)\] (\d+:\d+:\d+) (\S+) named: \"(.*)\""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        var assertions: [SleepAssertion] = []
        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
            let text = String(line)
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            guard let match = regex.firstMatch(in: text, range: range), match.numberOfRanges == 7 else {
                continue
            }

            let pid = pid_t(substring(text, match.range(at: 1))) ?? 0
            let processName = substring(text, match.range(at: 2))
            let assertionID = substring(text, match.range(at: 3))
            let heldFor = substring(text, match.range(at: 4))
            let type = substring(text, match.range(at: 5))
            let named = substring(text, match.range(at: 6))

            guard pid > 0, pid != excludingPID else { continue }
            guard processName.caseInsensitiveCompare("MacCheck") != .orderedSame else { continue }
            guard blocksSleep(type) else { continue }

            assertions.append(
                SleepAssertion(
                    pid: pid,
                    processName: processName,
                    assertionID: assertionID,
                    heldFor: heldFor,
                    reason: named.isEmpty ? type : named
                )
            )
        }
        return assertions
    }

    private static func blocksSleep(_ type: String) -> Bool {
        let sleepTypes: Set<String> = [
            "PreventUserIdleSystemSleep",
            "PreventSystemSleep",
            "NoIdleSleepAssertion",
            "PreventUserIdleDisplaySleep",
            "InternalPreventDisplaySleep"
        ]
        return sleepTypes.contains(type)
    }

    private static func substring(_ text: String, _ range: NSRange) -> String {
        guard let swiftRange = Range(range, in: text) else { return "" }
        return String(text[swiftRange])
    }

    private static func runPmset() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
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
