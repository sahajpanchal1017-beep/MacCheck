import Darwin
import Foundation

enum DownloadsAccess: String, Sendable {
    case available
    case denied
    case missing
    case unavailable
}

struct StorageItem: Identifiable, Equatable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let byteCount: Int64
    let isDirectory: Bool
}

struct StorageSnapshot: Equatable, Sendable {
    var totalBytes: Int64?
    var freeBytes: Int64?
    var usedBytes: Int64?
    var downloadsAccess: DownloadsAccess
    var largestDownloads: [StorageItem]
    var downloadsScanIncomplete: Bool
    var statusMessage: String

    static let checking = StorageSnapshot(
        totalBytes: nil,
        freeBytes: nil,
        usedBytes: nil,
        downloadsAccess: .unavailable,
        largestDownloads: [],
        downloadsScanIncomplete: false,
        statusMessage: "Checking storage…"
    )

    var usedFraction: Double? {
        guard let totalBytes, totalBytes > 0, let usedBytes else { return nil }
        return min(1, max(0, Double(usedBytes) / Double(totalBytes)))
    }
}

/// Reads boot-volume capacity and the largest Downloads items. Never deletes files.
nonisolated enum StorageScanner {
    private static let largestCount = 10
    private static let fileVisitBudget = 12_000

    static func scan() -> StorageSnapshot {
        let disk = diskSpace()
        let downloads = largestDownloads()
        return StorageSnapshot(
            totalBytes: disk.total,
            freeBytes: disk.free,
            usedBytes: disk.used,
            downloadsAccess: downloads.access,
            largestDownloads: downloads.items,
            downloadsScanIncomplete: downloads.incomplete,
            statusMessage: statusMessage(disk: disk, downloads: downloads)
        )
    }

    private static func diskSpace() -> (total: Int64?, free: Int64?, used: Int64?) {
        let root = URL(fileURLWithPath: "/", isDirectory: true)
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]
        guard let values = try? root.resourceValues(forKeys: keys) else {
            return (nil, nil, nil)
        }

        let total = values.volumeTotalCapacity.map(Int64.init)
        let importantFree = values.volumeAvailableCapacityForImportantUsage
        let available = values.volumeAvailableCapacity.map(Int64.init)
        let free = importantFree ?? available
        let used: Int64?
        if let total, let available {
            used = max(0, total - available)
        } else if let total, let free {
            used = max(0, total - free)
        } else {
            used = nil
        }
        return (total, free, used)
    }

    private static func largestDownloads() -> (access: DownloadsAccess, items: [StorageItem], incomplete: Bool) {
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads", isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: downloads.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return (.missing, [], false)
        }

        let children: [URL]
        do {
            children = try FileManager.default.contentsOfDirectory(
                at: downloads,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey,
                    .fileSizeKey,
                    .totalFileAllocatedSizeKey
                ],
                options: []
            )
        } catch {
            return (access(for: error), [], false)
        }

        var budget = fileVisitBudget
        var incomplete = false
        var items: [StorageItem] = []
        items.reserveCapacity(children.count)

        for child in children {
            let values = try? child.resourceValues(forKeys: [
                .isDirectoryKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .totalFileAllocatedSizeKey
            ])
            if values?.isSymbolicLink == true {
                continue
            }
            let isDirectory = values?.isDirectory == true
            let size: Int64
            if isDirectory {
                let measured = directorySize(child, remainingBudget: &budget)
                size = measured.bytes
                incomplete = incomplete || measured.incomplete
            } else {
                size = fileSize(from: values)
            }
            items.append(
                StorageItem(
                    name: child.lastPathComponent,
                    path: child.path,
                    byteCount: size,
                    isDirectory: isDirectory
                )
            )
        }

        let largest = items.sorted { lhs, rhs in
            if lhs.byteCount == rhs.byteCount {
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            return lhs.byteCount > rhs.byteCount
        }
        .prefix(largestCount)

        return (.available, Array(largest), incomplete)
    }

    private static func directorySize(_ url: URL, remainingBudget: inout Int) -> (bytes: Int64, incomplete: Bool) {
        guard remainingBudget > 0 else { return (0, true) }
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .totalFileAllocatedSizeKey
            ],
            options: [.skipsPackageDescendants]
        ) else {
            return (0, true)
        }

        var total: Int64 = 0
        var incomplete = false
        for case let fileURL as URL in enumerator {
            remainingBudget -= 1
            if remainingBudget <= 0 {
                incomplete = true
                break
            }
            let values = try? fileURL.resourceValues(forKeys: [
                .isRegularFileKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .totalFileAllocatedSizeKey
            ])
            if values?.isSymbolicLink == true {
                enumerator.skipDescendants()
                continue
            }
            guard values?.isRegularFile == true else { continue }
            total += fileSize(from: values)
        }
        return (total, incomplete)
    }

    private static func fileSize(from values: URLResourceValues?) -> Int64 {
        if let allocated = values?.totalFileAllocatedSize {
            return Int64(allocated)
        }
        if let size = values?.fileSize {
            return Int64(size)
        }
        return 0
    }

    private static func access(for error: Error) -> DownloadsAccess {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain,
           nsError.code == NSFileReadNoPermissionError || nsError.code == NSFileWriteNoPermissionError {
            return .denied
        }
        if nsError.domain == NSPOSIXErrorDomain, nsError.code == Int(EPERM) || nsError.code == Int(EACCES) {
            return .denied
        }
        if nsError.domain == NSCocoaErrorDomain, nsError.code == NSFileReadNoSuchFileError {
            return .missing
        }
        return .unavailable
    }

    private static func statusMessage(
        disk: (total: Int64?, free: Int64?, used: Int64?),
        downloads: (access: DownloadsAccess, items: [StorageItem], incomplete: Bool)
    ) -> String {
        if disk.total == nil {
            return "MacCheck could not read disk space."
        }
        switch downloads.access {
        case .denied:
            return "Downloads access was denied. Allow MacCheck in System Settings › Privacy & Security › Files and Folders."
        case .missing:
            return "The Downloads folder could not be found."
        case .unavailable:
            return "MacCheck could not list Downloads."
        case .available:
            if downloads.incomplete {
                return "Downloads sizes are partial because the folder is very large."
            }
            return "Storage check finished. MacCheck never deletes files."
        }
    }
}
