import Foundation

/// Controls how tightly visual feature prints must match to be grouped as similar photos.
public enum SimilaritySensitivity: String, CaseIterable, Identifiable, Codable, Sendable {
    case strict
    case balanced
    case broad

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .strict:
            return "Duplicates"
        case .balanced:
            return "Similar"
        case .broad:
            return "Same Scene"
        }
    }

    public var threshold: Float {
        switch self {
        case .strict:
            return 0.38
        case .balanced:
            return 0.55
        case .broad:
            return 0.72
        }
    }
}

/// Lightweight photo metadata used for ranking and grouping similar shots.
public struct SimilarCandidate: Equatable, Hashable, Sendable {
    public let assetID: String
    public let yearMonth: YearMonth
    public let creationDate: Date?
    public let pixelArea: Int
    public let isFavorite: Bool
    public let sharpnessScore: Double

    public init(
        assetID: String,
        yearMonth: YearMonth,
        creationDate: Date?,
        pixelArea: Int,
        isFavorite: Bool,
        sharpnessScore: Double
    ) {
        self.assetID = assetID
        self.yearMonth = yearMonth
        self.creationDate = creationDate
        self.pixelArea = pixelArea
        self.isFavorite = isFavorite
        self.sharpnessScore = sharpnessScore
    }
}

/// A cluster of visually similar photos with a recommended best shot and keep/trash selections.
public struct SimilarPhotoGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let yearMonth: YearMonth
    public let candidates: [SimilarCandidate]
    public let bestAssetID: String
    public var selectedKeepIDs: Set<String>

    public init(
        yearMonth: YearMonth,
        candidates: [SimilarCandidate],
        bestAssetID: String,
        selectedKeepIDs: Set<String>
    ) {
        self.id = bestAssetID
        self.yearMonth = yearMonth
        self.candidates = candidates
        self.bestAssetID = bestAssetID
        self.selectedKeepIDs = selectedKeepIDs
    }

    public var assetIDs: [String] {
        candidates.map(\.assetID)
    }

    public var stagedTrashIDs: [String] {
        candidates.map(\.assetID).filter { !selectedKeepIDs.contains($0) }
    }

    public var trashCount: Int {
        stagedTrashIDs.count
    }

    public var keepCount: Int {
        selectedKeepIDs.count
    }

    public mutating func toggleSelection(assetID: String) {
        guard candidates.contains(where: { $0.assetID == assetID }) else { return }
        if selectedKeepIDs.contains(assetID) {
            selectedKeepIDs.remove(assetID)
        } else {
            selectedKeepIDs.insert(assetID)
        }
    }

    public mutating func keepOnlyBest() {
        var keep: Set<String> = [bestAssetID]
        for candidate in candidates where candidate.isFavorite {
            keep.insert(candidate.assetID)
        }
        selectedKeepIDs = keep
    }

    public mutating func keepAll() {
        selectedKeepIDs = Set(assetIDs)
    }

    public func decisionsByMonth() -> [YearMonth: [String: SwipeDecision]] {
        var result: [YearMonth: [String: SwipeDecision]] = [:]
        for candidate in candidates {
            let decision: SwipeDecision = selectedKeepIDs.contains(candidate.assetID) ? .keep : .trash
            result[candidate.yearMonth, default: [:]][candidate.assetID] = decision
        }
        return result
    }
}

/// Scores and ranks candidates so the sharpest / favorite / highest-res photo floats to the top.
public enum BestShotScorer {
    public static func score(_ candidate: SimilarCandidate) -> Double {
        let favoriteBonus = candidate.isFavorite ? 1000.0 : 0.0
        let sharpnessBonus = min(200.0, max(0.0, candidate.sharpnessScore))
        let resolutionBonus = min(50.0, Double(max(0, candidate.pixelArea)) / 1_000_000.0)
        return favoriteBonus + sharpnessBonus + resolutionBonus
    }

    public static func rank(_ candidates: [SimilarCandidate]) -> [SimilarCandidate] {
        candidates.sorted { lhs, rhs in
            let leftScore = score(lhs)
            let rightScore = score(rhs)
            if leftScore != rightScore {
                return leftScore > rightScore
            }
            let leftDate = lhs.creationDate ?? .distantPast
            let rightDate = rhs.creationDate ?? .distantPast
            if leftDate != rightDate {
                return leftDate > rightDate
            }
            return lhs.assetID < rhs.assetID
        }
    }
}

/// Clusters visually similar candidates using Disjoint Set Union over pairwise visual distances.
public enum SimilarPhotoClusterer {
    public static func cluster(
        candidates: [SimilarCandidate],
        threshold: Float,
        maxTimeWindow: TimeInterval? = nil,
        distance: (Int, Int) -> Float?
    ) -> [SimilarPhotoGroup] {
        guard candidates.count >= 2 else { return [] }

        var parent = Array(0..<candidates.count)

        func find(_ x: Int) -> Int {
            var root = x
            while parent[root] != root {
                root = parent[root]
            }
            var curr = x
            while parent[curr] != root {
                let next = parent[curr]
                parent[curr] = root
                curr = next
            }
            return root
        }

        func union(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb {
                parent[rb] = ra
            }
        }

        for i in 0..<candidates.count {
            for j in (i + 1)..<candidates.count {
                if let window = maxTimeWindow,
                   let d1 = candidates[i].creationDate,
                   let d2 = candidates[j].creationDate,
                   abs(d1.timeIntervalSince(d2)) > window {
                    continue
                }
                if let dist = distance(i, j), dist <= threshold {
                    union(i, j)
                }
            }
        }

        var components: [Int: [SimilarCandidate]] = [:]
        for idx in 0..<candidates.count {
            components[find(idx), default: []].append(candidates[idx])
        }

        var groups: [SimilarPhotoGroup] = []
        for members in components.values where members.count >= 2 {
            let ranked = BestShotScorer.rank(members)
            let bestID = ranked[0].assetID
            var initialKeep: Set<String> = [bestID]
            for member in ranked where member.isFavorite {
                initialKeep.insert(member.assetID)
            }
            groups.append(
                SimilarPhotoGroup(
                    yearMonth: ranked[0].yearMonth,
                    candidates: ranked,
                    bestAssetID: bestID,
                    selectedKeepIDs: initialKeep
                )
            )
        }

        return groups.sorted { lhs, rhs in
            let leftDate = lhs.candidates.first?.creationDate ?? .distantPast
            let rightDate = rhs.candidates.first?.creationDate ?? .distantPast
            if leftDate != rightDate {
                return leftDate > rightDate
            }
            return lhs.id < rhs.id
        }
    }
}

/// Pure CoreGraphics-compatible perceptual RGB descriptor used as a fallback when Vision ML is unavailable (e.g., iOS Simulator without GPU/Espresso).
public enum PerceptualDescriptor {
    public static func normalizedVector(fromRGBABytes bytes: [UInt8], width: Int, height: Int) -> [Float] {
        let pixelCount = width * height
        guard pixelCount > 0, bytes.count >= pixelCount * 4 else { return [] }

        var vector = [Float](repeating: 0, count: pixelCount * 3)
        var meanR: Float = 0
        var meanG: Float = 0
        var meanB: Float = 0

        for idx in 0..<pixelCount {
            let offset = idx * 4
            let r = Float(bytes[offset]) / 255.0
            let g = Float(bytes[offset + 1]) / 255.0
            let b = Float(bytes[offset + 2]) / 255.0
            vector[idx * 3] = r
            vector[idx * 3 + 1] = g
            vector[idx * 3 + 2] = b
            meanR += r
            meanG += g
            meanB += b
        }

        let invCount = 1.0 / Float(pixelCount)
        meanR *= invCount
        meanG *= invCount
        meanB *= invCount

        var normSq: Float = 0
        for idx in 0..<pixelCount {
            let r = vector[idx * 3] - meanR
            let g = vector[idx * 3 + 1] - meanG
            let b = vector[idx * 3 + 2] - meanB
            vector[idx * 3] = r
            vector[idx * 3 + 1] = g
            vector[idx * 3 + 2] = b
            normSq += r * r + g * g + b * b
        }

        let norm = sqrt(normSq)
        guard norm > 1e-6 else {
            return []
        }
        let invNorm = 1.0 / norm
        for i in vector.indices {
            vector[i] *= invNorm
        }
        return vector
    }

    public static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 2.0 }
        var sumSq: Float = 0
        for i in a.indices {
            let diff = a[i] - b[i]
            sumSq += diff * diff
        }
        return sqrt(sumSq)
    }
}
