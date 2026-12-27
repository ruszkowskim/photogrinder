import Foundation

/// Quick-clean bucket categories that span across months.
public enum SmartBucketKind: Hashable, Codable, Sendable {
    case videos
    case screenshots
    case largePhotos
    case album(id: String, title: String)

    public var storageKey: String {
        switch self {
        case .videos:
            return "smart-videos"
        case .screenshots:
            return "smart-screenshots"
        case .largePhotos:
            return "smart-large-photos"
        case .album(let id, _):
            return "album-\(id)"
        }
    }

    public var title: String {
        switch self {
        case .videos:
            return "Videos"
        case .screenshots:
            return "Screenshots"
        case .largePhotos:
            return "Large Photos"
        case .album(_, let title):
            return title
        }
    }

    public var subtitle: String {
        switch self {
        case .videos:
            return "Largest first"
        case .screenshots:
            return "Quick clutter"
        case .largePhotos:
            return "High-res files"
        case .album:
            return "Album"
        }
    }

    public var systemImage: String {
        switch self {
        case .videos:
            return "video.fill"
        case .screenshots:
            return "camera.viewfinder"
        case .largePhotos:
            return "arrow.up.left.and.arrow.down.right"
        case .album:
            return "rectangle.stack.fill"
        }
    }

    public var accentName: String {
        switch self {
        case .videos:
            return "orange"
        case .screenshots:
            return "cyan"
        case .largePhotos:
            return "purple"
        case .album:
            return "teal"
        }
    }

    public var defaultsToLargestFirst: Bool {
        switch self {
        case .videos, .largePhotos:
            return true
        case .screenshots, .album:
            return false
        }
    }
}

/// UI-ready summary of a smart quick-clean collection.
public struct SmartBucket: Identifiable, Hashable, Sendable {
    public let kind: SmartBucketKind
    public let assetCount: Int
    public let coverAssetID: String?
    public var keptCount: Int
    public var trashedCount: Int

    public init(
        kind: SmartBucketKind,
        assetCount: Int,
        coverAssetID: String?,
        keptCount: Int = 0,
        trashedCount: Int = 0
    ) {
        self.kind = kind
        self.assetCount = assetCount
        self.coverAssetID = coverAssetID
        self.keptCount = keptCount
        self.trashedCount = trashedCount
    }

    public var id: String {
        kind.storageKey
    }

    public var title: String {
        kind.title
    }

    public var subtitle: String {
        kind.subtitle
    }

    public var reviewedCount: Int {
        min(assetCount, keptCount + trashedCount)
    }

    public var remainingCount: Int {
        max(0, assetCount - reviewedCount)
    }

    public var progress: Double {
        guard assetCount > 0 else { return 0 }
        return min(1.0, Double(reviewedCount) / Double(assetCount))
    }

    public var isCompleted: Bool {
        assetCount > 0 && remainingCount == 0
    }
}

/// Size metadata used to sort heavy videos and high-res photos largest-first.
public struct SizedAssetEntry: Equatable, Sendable {
    public let assetID: String
    public let byteSize: Int64
    public let pixelArea: Int
    public let creationDate: Date?

    public init(
        assetID: String,
        byteSize: Int64,
        pixelArea: Int,
        creationDate: Date?
    ) {
        self.assetID = assetID
        self.byteSize = byteSize
        self.pixelArea = pixelArea
        self.creationDate = creationDate
    }
}

/// Deterministic largest-first ranking helper for reclaiming iCloud space quickly.
public enum AssetSizeRanking {
    public static func sortLargestFirst(_ entries: [SizedAssetEntry]) -> [String] {
        entries.sorted { lhs, rhs in
            if lhs.byteSize != rhs.byteSize {
                return lhs.byteSize > rhs.byteSize
            }
            if lhs.pixelArea != rhs.pixelArea {
                return lhs.pixelArea > rhs.pixelArea
            }
            let leftDate = lhs.creationDate ?? .distantPast
            let rightDate = rhs.creationDate ?? .distantPast
            if leftDate != rightDate {
                return leftDate > rightDate
            }
            return lhs.assetID < rhs.assetID
        }.map(\.assetID)
    }
}
