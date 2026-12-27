import CoreLocation
import Foundation
import Photos

/// Lightweight display metadata extracted from a `PHAsset`.
struct PhotoAssetMetadata: Equatable {
    let localIdentifier: String
    let creationDate: Date?
    let pixelWidth: Int
    let pixelHeight: Int
    let isFavorite: Bool
    let isScreenshot: Bool
    let isLivePhoto: Bool
    let isHDR: Bool
    let isPortraitDepth: Bool
    let locationCoordinate: CLLocationCoordinate2D?

    init(asset: PHAsset) {
        self.localIdentifier = asset.localIdentifier
        self.creationDate = asset.creationDate
        self.pixelWidth = asset.pixelWidth
        self.pixelHeight = asset.pixelHeight
        self.isFavorite = asset.isFavorite
        self.isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
        self.isLivePhoto = asset.mediaSubtypes.contains(.photoLive)
        self.isHDR = asset.mediaSubtypes.contains(.photoHDR)
        self.isPortraitDepth = asset.mediaSubtypes.contains(.photoDepthEffect)
        self.locationCoordinate = asset.location?.coordinate
    }

    var resolutionLabel: String {
        "\(pixelWidth) × \(pixelHeight)"
    }

    var badges: [String] {
        var result: [String] = []
        if isFavorite { result.append("Favorite") }
        if isScreenshot { result.append("Screenshot") }
        if isLivePhoto { result.append("Live") }
        if isHDR { result.append("HDR") }
        if isPortraitDepth { result.append("Portrait") }
        return result
    }

    static func == (lhs: PhotoAssetMetadata, rhs: PhotoAssetMetadata) -> Bool {
        lhs.localIdentifier == rhs.localIdentifier
            && lhs.creationDate == rhs.creationDate
            && lhs.pixelWidth == rhs.pixelWidth
            && lhs.pixelHeight == rhs.pixelHeight
            && lhs.isFavorite == rhs.isFavorite
            && lhs.isScreenshot == rhs.isScreenshot
            && lhs.isLivePhoto == rhs.isLivePhoto
            && lhs.isHDR == rhs.isHDR
            && lhs.isPortraitDepth == rhs.isPortraitDepth
    }
}
