import Foundation
import IOKit

// MARK: - Storage & Junk Models

struct StorageCategory: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let bytes: UInt64
    let colorHex: String
}

struct StorageSnapshot: Equatable, Sendable {
    let totalBytes: UInt64
    let availableBytes: UInt64
    let usedBytes: UInt64
    let trashBytes: UInt64
    let trashAccessDenied: Bool
    let ssdHealthPercent: Int?
    let ssdTempCelsius: Double?
    let categories: [StorageCategory]
    let hasBreakdown: Bool

    static let empty = StorageSnapshot(
        totalBytes: 0, availableBytes: 0, usedBytes: 0, trashBytes: 0,
        trashAccessDenied: false, ssdHealthPercent: nil, ssdTempCelsius: nil,
        categories: [], hasBreakdown: false
    )
}

struct JunkCategory: Identifiable, Sendable {
    let id: String
    let name: String
    let subtitle: String
    let paths: [URL]
    var bytes: UInt64
    var isSelected: Bool
}

// MARK: - Storage & Safe Junk Service

final class StorageCleanerService: @unchecked Sendable {
    private let fm = FileManager.default

    /// Protected or separately-managed entries inside ~/Library/Caches that must not be swept by generic User App Caches.
    private static let protectedCachePrefixes = [
        "com.apple.",
        "CloudKit",
        "GeoServices",
        "FamilyCircle",
        "PassKit"
    ]

    private static let excludedCacheNames: Set<String> = [
        "Homebrew",
        "pip",
        "ms-playwright"
    ]

    static func isSafeCacheEntry(name: String) -> Bool {
        if name.isEmpty || name == "." || name == ".." { return false }
        if excludedCacheNames.contains(name) { return false }
        for prefix in protectedCachePrefixes where name.hasPrefix(prefix) {
            return false
        }
        return true
    }

    /// Instant volume capacity lookup (<0.1ms, zero directory traversal).
    func collectVolumeCapacity(preserving previous: StorageSnapshot) -> StorageSnapshot {
        let rootURL = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        let values = try? rootURL.resourceValues(forKeys: keys)
        let total = UInt64(values?.volumeTotalCapacity ?? 0)
        let available = UInt64(values?.volumeAvailableCapacityForImportantUsage ?? Int64(values?.volumeAvailableCapacity ?? 0))
        let used = total > available ? (total - available) : 0

        return StorageSnapshot(
            totalBytes: total,
            availableBytes: available,
            usedBytes: used,
            trashBytes: previous.trashBytes,
            trashAccessDenied: previous.trashAccessDenied,
            ssdHealthPercent: previous.ssdHealthPercent,
            ssdTempCelsius: previous.ssdTempCelsius,
            categories: previous.categories,
            hasBreakdown: previous.hasBreakdown
        )
    }

    /// Full directory breakdown + Trash sizing (only invoked when opening StorageDetailView).
    func collectStorageOverview() -> StorageSnapshot {
        let base = collectVolumeCapacity(preserving: .empty)
        let total = base.totalBytes
        let available = base.availableBytes
        let used = base.usedBytes

        let home = fm.homeDirectoryForCurrentUser
        let trashURL = home.appendingPathComponent(".Trash")
        let trashAccessDenied: Bool
        let trashBytes: UInt64
        do {
            let entries = try fm.contentsOfDirectory(at: trashURL, includingPropertiesForKeys: nil, options: [])
            trashAccessDenied = false
            trashBytes = entries.reduce(UInt64(0)) { $0 + directorySize($1, maxDepth: 12) }
        } catch {
            trashAccessDenied = true
            trashBytes = 0
        }

        let appsBytes = directorySize(URL(fileURLWithPath: "/Applications"), maxDepth: 3)
        let docsBytes = directorySize(home.appendingPathComponent("Documents"), maxDepth: 4)
            + directorySize(home.appendingPathComponent("Desktop"), maxDepth: 3)
        let downloadsBytes = directorySize(home.appendingPathComponent("Downloads"), maxDepth: 3)
        let mediaBytes = directorySize(home.appendingPathComponent("Movies"), maxDepth: 3)
            + directorySize(home.appendingPathComponent("Pictures"), maxDepth: 3)
            + directorySize(home.appendingPathComponent("Music"), maxDepth: 3)
        let devBytes = directorySize(home.appendingPathComponent("Library/Developer"), maxDepth: 3)

        let accounted = appsBytes + docsBytes + downloadsBytes + mediaBytes + devBytes
        let otherBytes = used > accounted ? (used - accounted) : 0

        let categories: [StorageCategory] = [
            StorageCategory(id: "apps", name: "Applications", bytes: appsBytes, colorHex: "#FF5A79"),
            StorageCategory(id: "docs", name: "Documents", bytes: docsBytes, colorHex: "#5B8CFF"),
            StorageCategory(id: "media", name: "Media", bytes: mediaBytes, colorHex: "#2EE59D"),
            StorageCategory(id: "downloads", name: "Downloads", bytes: downloadsBytes, colorHex: "#F5C542"),
            StorageCategory(id: "dev", name: "Developer", bytes: devBytes, colorHex: "#B56BFF"),
            StorageCategory(id: "other", name: "System & Other", bytes: otherBytes, colorHex: "#D8D6E8")
        ].filter { $0.bytes > 0 }

        let smart = readNVMeSMART()

        return StorageSnapshot(
            totalBytes: total,
            availableBytes: available,
            usedBytes: used,
            trashBytes: trashBytes,
            trashAccessDenied: trashAccessDenied,
            ssdHealthPercent: smart.health,
            ssdTempCelsius: smart.tempC,
            categories: categories,
            hasBreakdown: true
        )
    }

    func scanJunkCategories() -> [JunkCategory] {
        let home = fm.homeDirectoryForCurrentUser
        var items: [JunkCategory] = []

        // 1. User App Caches (excluding protected Apple system caches)
        let cachesDir = home.appendingPathComponent("Library/Caches")
        if let entries = try? fm.contentsOfDirectory(at: cachesDir, includingPropertiesForKeys: nil, options: []) {
            let safeEntries = entries.filter { Self.isSafeCacheEntry(name: $0.lastPathComponent) }
            let total = safeEntries.reduce(UInt64(0)) { $0 + directorySize($1) }
            items.append(JunkCategory(
                id: "user_caches",
                name: "User App Caches",
                subtitle: "~/Library/Caches (non-Apple)",
                paths: safeEntries,
                bytes: total,
                isSelected: true
            ))
        }

        // 2. User Logs
        let logsDir = home.appendingPathComponent("Library/Logs")
        if let entries = try? fm.contentsOfDirectory(at: logsDir, includingPropertiesForKeys: nil, options: []) {
            let total = entries.reduce(UInt64(0)) { $0 + directorySize($1) }
            items.append(JunkCategory(
                id: "user_logs",
                name: "Application Logs",
                subtitle: "~/Library/Logs",
                paths: entries,
                bytes: total,
                isSelected: true
            ))
        }

        // 3. Trash
        let trashDir = home.appendingPathComponent(".Trash")
        if let entries = try? fm.contentsOfDirectory(at: trashDir, includingPropertiesForKeys: nil, options: []) {
            let total = entries.reduce(UInt64(0)) { $0 + directorySize($1) }
            items.append(JunkCategory(
                id: "trash",
                name: "Trash",
                subtitle: "~/.Trash",
                paths: entries,
                bytes: total,
                isSelected: true
            ))
        }

        // 4. Optional Developer Caches (only shown if present on disk)
        let devTargets: [(id: String, name: String, relPath: String)] = [
            ("xcode_dd", "Xcode DerivedData", "Library/Developer/Xcode/DerivedData"),
            ("homebrew", "Homebrew Cache", "Library/Caches/Homebrew"),
            ("npm", "npm Cache", ".npm/_cacache"),
            ("pip", "pip Cache", "Library/Caches/pip")
        ]

        for target in devTargets {
            let url = home.appendingPathComponent(target.relPath)
            guard fm.fileExists(atPath: url.path) else { continue }
            let entries = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [])) ?? []
            let total = entries.reduce(UInt64(0)) { $0 + directorySize($1) }
            if total > 1_000_000 { // > 1 MB
                items.append(JunkCategory(
                    id: target.id,
                    name: target.name,
                    subtitle: "~/" + target.relPath,
                    paths: entries,
                    bytes: total,
                    isSelected: false // Opt-in for dev caches
                ))
            }
        }

        return items
    }

    func cleanCategories(_ categories: [JunkCategory]) -> UInt64 {
        var freed: UInt64 = 0
        for cat in categories where cat.isSelected {
            for url in cat.paths {
                let sz = directorySize(url)
                do {
                    try fm.removeItem(at: url)
                    freed += sz
                } catch {
                    // Skip locked/in-use files cleanly
                    continue
                }
            }
        }
        return freed
    }

    func emptyTrash() -> UInt64 {
        let trashDir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".Trash")
        guard let entries = try? fm.contentsOfDirectory(at: trashDir, includingPropertiesForKeys: nil, options: []) else {
            return 0
        }
        var freed: UInt64 = 0
        for url in entries {
            let sz = directorySize(url)
            if (try? fm.removeItem(at: url)) != nil {
                freed += sz
            }
        }
        return freed
    }

    // MARK: - Helpers

    func directorySize(_ url: URL, maxDepth: Int = 8) -> UInt64 {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let vals = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            return UInt64(vals?.totalFileAllocatedSize ?? vals?.fileSize ?? 0)
        }
        guard maxDepth > 0 else { return 0 }
        var total: UInt64 = 0
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
        let keySet = Set(keys)
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: nil
        ) else { return 0 }

        for case let fileURL as URL in enumerator {
            if enumerator.level > maxDepth {
                enumerator.skipDescendants()
                continue
            }
            guard let vals = try? fileURL.resourceValues(forKeys: keySet),
                  vals.isSymbolicLink != true,
                  vals.isRegularFile == true else { continue }
            total += UInt64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }

    private func readNVMeSMART() -> (health: Int?, tempC: Double?) {
        // shortcut: reads IOKit NVMe SMART properties if exposed by AppleANS; falls back cleanly to nil when sandboxed/restricted.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IONVMeBlockStorageDevice"))
        guard service != 0 else { return (nil, nil) }
        defer { IOObjectRelease(service) }
        if let props = IORegistryEntryCreateCFProperty(service, "SMART Data" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
            let pctUsed = props["Percentage Used"] as? Int
            let health = pctUsed.map { max(0, 100 - $0) }
            let temp = (props["Temperature"] as? Double)
            return (health, temp)
        }
        return (nil, nil)
    }
}
