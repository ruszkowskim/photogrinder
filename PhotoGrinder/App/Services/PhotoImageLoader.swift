import Foundation
import Photos
import UIKit

/// Manages fast iCloud-aware image loading and sliding-window preheating using `PHCachingImageManager`.
@MainActor
final class PhotoImageLoader {
    private let cachingManager = PHCachingImageManager()
    private let preheatCalculator = PreheatWindowCalculator(lookahead: 8, lookbehind: 2)
    private var cachedAssetsByID: [String: PHAsset] = [:]

    init() {
        cachingManager.allowsCachingHighQualityImages = true
    }

    @discardableResult
    func requestThumbnail(
        for asset: PHAsset,
        targetSize: CGSize,
        completion: @escaping (UIImage?) -> Void
    ) -> PHImageRequestID {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true

        return cachingManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFill,
            options: options
        ) { image, _ in
            Task { @MainActor in
                completion(image)
            }
        }
    }

    @discardableResult
    func requestCardImage(
        for asset: PHAsset,
        targetSize: CGSize,
        onProgress: @escaping (Double) -> Void,
        onImage: @escaping (UIImage, Bool) -> Void
    ) -> PHImageRequestID {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.progressHandler = { progress, _, _, _ in
            Task { @MainActor in
                onProgress(progress)
            }
        }

        return cachingManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: .aspectFit,
            options: options
        ) { image, info in
            guard let image else { return }
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            Task { @MainActor in
                onImage(image, isDegraded)
            }
        }
    }

    func cancelRequest(_ requestID: PHImageRequestID) {
        guard requestID != PHInvalidImageRequestID else { return }
        cachingManager.cancelImageRequest(requestID)
    }

    func updatePreheat(
        remainingAssets: [PHAsset],
        recentlyDecidedAssets: [PHAsset],
        targetSize: CGSize
    ) {
        var lookup: [String: PHAsset] = cachedAssetsByID
        for asset in remainingAssets {
            lookup[asset.localIdentifier] = asset
        }
        for asset in recentlyDecidedAssets {
            lookup[asset.localIdentifier] = asset
        }

        let (newCachedIDs, diff) = preheatCalculator.computeDiff(
            previouslyCached: Set(cachedAssetsByID.keys),
            remainingIDs: remainingAssets.map(\.localIdentifier),
            recentlyDecidedIDs: recentlyDecidedAssets.map(\.localIdentifier)
        )

        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true

        let stopAssets = diff.toStop.compactMap { cachedAssetsByID[$0] }
        if !stopAssets.isEmpty {
            cachingManager.stopCachingImages(
                for: stopAssets,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            )
        }

        let startAssets = diff.toStart.compactMap { lookup[$0] }
        if !startAssets.isEmpty {
            cachingManager.startCachingImages(
                for: startAssets,
                targetSize: targetSize,
                contentMode: .aspectFit,
                options: options
            )
        }

        var updatedMap: [String: PHAsset] = [:]
        updatedMap.reserveCapacity(newCachedIDs.count)
        for id in newCachedIDs {
            if let asset = lookup[id] {
                updatedMap[id] = asset
            }
        }
        cachedAssetsByID = updatedMap
    }

    func stopAllCaching() {
        cachingManager.stopCachingImagesForAllAssets()
        cachedAssetsByID.removeAll()
    }
}
