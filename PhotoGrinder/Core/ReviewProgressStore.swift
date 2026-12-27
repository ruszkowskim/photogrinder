import Foundation

/// Per-month decision sets stored on disk.
public struct MonthProgressRecord: Codable, Equatable, Sendable {
    public var keptIDs: Set<String>
    public var trashedIDs: Set<String>

    public init(keptIDs: Set<String> = [], trashedIDs: Set<String> = []) {
        self.keptIDs = keptIDs
        self.trashedIDs = trashedIDs
    }

    public var isEmpty: Bool {
        keptIDs.isEmpty && trashedIDs.isEmpty
    }
}

/// Persisted triage state and cumulative cleanup metrics.
public struct PersistedReviewState: Codable, Equatable, Sendable {
    public var months: [String: MonthProgressRecord]
    public var totalDeletedPhotos: Int
    public var totalBytesFreed: Int64

    public init(
        months: [String: MonthProgressRecord] = [:],
        totalDeletedPhotos: Int = 0,
        totalBytesFreed: Int64 = 0
    ) {
        self.months = months
        self.totalDeletedPhotos = totalDeletedPhotos
        self.totalBytesFreed = totalBytesFreed
    }
}

/// JSON-backed persistence store for swipe decisions and deletion totals.
public final class ReviewProgressStore {
    public let fileURL: URL
    public private(set) var state: PersistedReviewState

    public init(fileURL: URL = ReviewProgressStore.defaultFileURL()) {
        self.fileURL = fileURL
        self.state = PersistedReviewState()
        load()
    }

    public static func defaultFileURL() -> URL {
        let baseDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return baseDir
            .appendingPathComponent("PhotoGrinder", isDirectory: true)
            .appendingPathComponent("review_progress.json", isDirectory: false)
    }

    public func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            state = PersistedReviewState()
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            state = try JSONDecoder().decode(PersistedReviewState.self, from: data)
        } catch {
            state = PersistedReviewState()
        }
    }

    public func save() {
        do {
            let dir = fileURL.deletingLastPathComponent()
            if !FileManager.default.fileExists(atPath: dir.path) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(state)
            try data.write(to: fileURL, options: [.atomic])
        } catch {
            // Persistence failure should not crash an active swipe session.
        }
    }

    public func decisions(for yearMonth: YearMonth) -> [String: SwipeDecision] {
        decisions(forKey: yearMonth.storageKey)
    }

    public func decisions(forKey key: String) -> [String: SwipeDecision] {
        guard let record = state.months[key] else { return [:] }
        var result: [String: SwipeDecision] = [:]
        result.reserveCapacity(record.keptIDs.count + record.trashedIDs.count)
        for id in record.keptIDs {
            result[id] = .keep
        }
        for id in record.trashedIDs {
            result[id] = .trash
        }
        return result
    }

    public func update(yearMonth: YearMonth, decisions: [String: SwipeDecision]) {
        update(key: yearMonth.storageKey, decisions: decisions)
    }

    public func update(key: String, decisions: [String: SwipeDecision]) {
        var kept: Set<String> = []
        var trashed: Set<String> = []
        for (id, decision) in decisions {
            switch decision {
            case .keep:
                kept.insert(id)
            case .trash:
                trashed.insert(id)
            }
        }
        let record = MonthProgressRecord(keptIDs: kept, trashedIDs: trashed)
        if record.isEmpty {
            state.months.removeValue(forKey: key)
        } else {
            state.months[key] = record
        }
        save()
    }

    public func reconcile(yearMonth: YearMonth, validAssetIDs: Set<String>) {
        reconcile(key: yearMonth.storageKey, validAssetIDs: validAssetIDs)
    }

    public func reconcile(key: String, validAssetIDs: Set<String>) {
        guard var record = state.months[key] else { return }
        let newKept = record.keptIDs.intersection(validAssetIDs)
        let newTrashed = record.trashedIDs.intersection(validAssetIDs)
        guard newKept != record.keptIDs || newTrashed != record.trashedIDs else { return }

        record.keptIDs = newKept
        record.trashedIDs = newTrashed
        if record.isEmpty {
            state.months.removeValue(forKey: key)
        } else {
            state.months[key] = record
        }
        save()
    }

    public func allStagedTrashIDs() -> [String] {
        let sortedKeys = state.months.keys.sorted(by: >)
        var seen: Set<String> = []
        var result: [String] = []
        for key in sortedKeys {
            guard let record = state.months[key], !record.trashedIDs.isEmpty else { continue }
            for id in record.trashedIDs.sorted() where seen.insert(id).inserted {
                result.append(id)
            }
        }
        return result
    }

    public var totalStagedTrashCount: Int {
        var uniqueIDs: Set<String> = []
        for record in state.months.values {
            uniqueIDs.formUnion(record.trashedIDs)
        }
        return uniqueIDs.count
    }

    public func stagedTrashCount(for yearMonth: YearMonth) -> Int {
        stagedTrashCount(forKey: yearMonth.storageKey)
    }

    public func stagedTrashCount(forKey key: String) -> Int {
        state.months[key]?.trashedIDs.count ?? 0
    }

    public func keptCount(for yearMonth: YearMonth) -> Int {
        keptCount(forKey: yearMonth.storageKey)
    }

    public func keptCount(forKey key: String) -> Int {
        state.months[key]?.keptIDs.count ?? 0
    }

    public func recordConfirmedDeletion(assetIDs: Set<String>, bytesFreed: Int64) {
        guard !assetIDs.isEmpty else { return }
        var removedUnique: Set<String> = []
        for key in Array(state.months.keys) {
            guard var record = state.months[key] else { continue }
            removedUnique.formUnion(record.trashedIDs.intersection(assetIDs))
            record.trashedIDs.subtract(assetIDs)
            record.keptIDs.subtract(assetIDs)
            if record.isEmpty {
                state.months.removeValue(forKey: key)
            } else {
                state.months[key] = record
            }
        }
        state.totalDeletedPhotos += max(removedUnique.count, assetIDs.count)
        state.totalBytesFreed += max(0, bytesFreed)
        save()
    }

    public func rescueFromTrash(assetID: String) {
        var changed = false
        for key in Array(state.months.keys) {
            guard var record = state.months[key] else { continue }
            if record.trashedIDs.remove(assetID) != nil {
                record.keptIDs.insert(assetID)
                state.months[key] = record
                changed = true
            }
        }
        if changed {
            save()
        }
    }

    public func reset(yearMonth: YearMonth) {
        reset(key: yearMonth.storageKey)
    }

    public func reset(key: String) {
        guard state.months.removeValue(forKey: key) != nil else { return }
        save()
    }
}
