import CoreGraphics
import Foundation
import Observation
import OSLog
import Photos
import UIKit
import Vision

private struct ScannedFeatureItem: @unchecked Sendable {
    let candidate: SimilarCandidate
    let visionObservation: VNFeaturePrintObservation?
    let perceptualVector: [Float]
}

/// On-device Apple Vision scanner that extracts feature prints, sharpness scores, and clusters similar photos.
@MainActor
@Observable
final class SimilarPhotoScanner {
    var isScanning = false
    var hasScanned = false
    var scannedCount = 0
    var analyzedCount = 0
    var totalCount = 0
    var sensitivity: SimilaritySensitivity = .balanced
    var groups: [SimilarPhotoGroup] = []
    var errorMessage: String?

    private let logger = Logger(subsystem: "com.photogrinder.app", category: "SimilarScanner")
    private var scannedItems: [ScannedFeatureItem] = []
    private var scanTask: Task<Void, Never>?

    var progress: Double {
        guard totalCount > 0 else { return 0 }
        return min(1.0, Double(scannedCount) / Double(totalCount))
    }

    var totalStagedDuplicatesCount: Int {
        groups.reduce(0) { $0 + $1.trashCount }
    }

    func scan(items: [(asset: PHAsset, yearMonth: YearMonth)]) {
        cancel()

        isScanning = true
        hasScanned = false
        scannedCount = 0
        analyzedCount = 0
        totalCount = items.count
        groups = []
        scannedItems = []
        errorMessage = nil

        guard !items.isEmpty else {
            isScanning = false
            hasScanned = true
            return
        }

        let workInput: [(assetID: String, yearMonth: YearMonth, creationDate: Date?, pixelArea: Int, isFavorite: Bool)] = items.map {
            (
                assetID: $0.asset.localIdentifier,
                yearMonth: $0.yearMonth,
                creationDate: $0.asset.creationDate,
                pixelArea: $0.asset.pixelWidth * $0.asset.pixelHeight,
                isFavorite: $0.asset.isFavorite
            )
        }

        scanTask = Task { [weak self] in
            guard let self else { return }
            let batchSize = 4
            var collected: [ScannedFeatureItem] = []
            collected.reserveCapacity(workInput.count)

            for start in stride(from: 0, to: workInput.count, by: batchSize) {
                if Task.isCancelled { return }
                let end = min(workInput.count, start + batchSize)
                let batch = Array(workInput[start..<end])

                let batchResults = await withTaskGroup(of: ScannedFeatureItem?.self) { group in
                    for item in batch {
                        group.addTask {
                            await Task.detached(priority: .userInitiated) {
                                Self.extractFeatureItem(
                                    assetID: item.assetID,
                                    yearMonth: item.yearMonth,
                                    creationDate: item.creationDate,
                                    pixelArea: item.pixelArea,
                                    isFavorite: item.isFavorite
                                )
                            }.value
                        }
                    }

                    var results: [ScannedFeatureItem] = []
                    for await result in group {
                        if let result {
                            results.append(result)
                        }
                    }
                    return results
                }

                if Task.isCancelled { return }
                collected.append(contentsOf: batchResults)
                self.scannedCount = end
            }

            if Task.isCancelled { return }
            self.scannedItems = collected
            self.analyzedCount = collected.count
            if collected.isEmpty && !workInput.isEmpty {
                self.errorMessage = "Could not load photo thumbnails for analysis. If photos are stored in iCloud, check your connection and try again."
            }
            self.isScanning = false
            self.hasScanned = true
            self.recluster()
        }
    }

    func cancel() {
        scanTask?.cancel()
        scanTask = nil
        isScanning = false
    }

    func recluster() {
        guard scannedItems.count >= 2 else {
            groups = []
            return
        }

        let candidates = scannedItems.map(\.candidate)
        let items = scannedItems
        let threshold = sensitivity.threshold
        let timeWindow: TimeInterval? = scannedItems.count > 300 ? 24 * 3600 : nil

        groups = SimilarPhotoClusterer.cluster(
            candidates: candidates,
            threshold: threshold,
            maxTimeWindow: timeWindow
        ) { i, j in
            if let obsI = items[i].visionObservation,
               let obsJ = items[j].visionObservation {
                var distance: Float = 0
                do {
                    try obsI.computeDistance(&distance, to: obsJ)
                    return distance
                } catch {
                    return nil
                }
            }
            return PerceptualDescriptor.distance(items[i].perceptualVector, items[j].perceptualVector)
        }

        let usedVision = items.allSatisfy { $0.visionObservation != nil }
        logger.info("Reclustered \(items.count) photos (engine: \(usedVision ? "Vision" : "Perceptual"), threshold: \(threshold)) -> \(self.groups.count) groups")
    }

    func toggleKeep(assetID: String, inGroup groupID: String) {
        guard let idx = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[idx].toggleSelection(assetID: assetID)
    }

    func keepOnlyBest(inGroup groupID: String) {
        guard let idx = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[idx].keepOnlyBest()
    }

    func keepAll(inGroup groupID: String) {
        guard let idx = groups.firstIndex(where: { $0.id == groupID }) else { return }
        groups[idx].keepAll()
    }

    func removeGroup(groupID: String) {
        groups.removeAll { $0.id == groupID }
    }

    func clearAllGroups() {
        groups.removeAll()
    }

    nonisolated private static func extractFeatureItem(
        assetID: String,
        yearMonth: YearMonth,
        creationDate: Date?,
        pixelArea: Int,
        isFavorite: Bool
    ) -> ScannedFeatureItem? {
        if Task.isCancelled { return nil }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else {
            return nil
        }

        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = true

        var fetchedImage: UIImage?
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 256, height: 256),
            contentMode: .aspectFit,
            options: options
        ) { image, _ in
            fetchedImage = image
        }

        let cgImage: CGImage? = fetchedImage?.cgImage ?? fetchedImage.flatMap { uiImage in
            let renderer = UIGraphicsImageRenderer(size: uiImage.size)
            return renderer.image { _ in uiImage.draw(at: .zero) }.cgImage
        }
        guard let cgImage else { return nil }
        if Task.isCancelled { return nil }

        let sharpness = computeSharpness(cgImage: cgImage)
        let perceptualVector = computePerceptualVector(cgImage: cgImage)
        var visionObservation: VNFeaturePrintObservation?

        #if !targetEnvironment(simulator)
        let request = VNGenerateImageFeaturePrintRequest()
        request.revision = VNGenerateImageFeaturePrintRequestRevision2
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        if (try? handler.perform([request])) != nil,
           let obs = request.results?.first as? VNFeaturePrintObservation,
           isValidVisionObservation(obs) {
            visionObservation = obs
        }
        #endif

        let candidate = SimilarCandidate(
            assetID: assetID,
            yearMonth: yearMonth,
            creationDate: creationDate,
            pixelArea: pixelArea,
            isFavorite: isFavorite,
            sharpnessScore: sharpness
        )
        return ScannedFeatureItem(
            candidate: candidate,
            visionObservation: visionObservation,
            perceptualVector: perceptualVector
        )
    }

    nonisolated private static func isValidVisionObservation(_ observation: VNFeaturePrintObservation) -> Bool {
        guard observation.elementCount > 0 else { return false }
        return observation.data.contains { $0 != 0 }
    }

    nonisolated private static func computePerceptualVector(cgImage: CGImage) -> [Float] {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let rgbSpace = CGColorSpaceCreateDeviceRGB()
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: rgbSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard rendered else { return [] }
        return PerceptualDescriptor.normalizedVector(fromRGBABytes: pixels, width: side, height: side)
    }

    nonisolated private static func computeSharpness(cgImage: CGImage) -> Double {
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side)
        let graySpace = CGColorSpaceCreateDeviceGray()
        let rendered = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(
                data: buffer.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side,
                space: graySpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else {
                return false
            }
            ctx.interpolationQuality = .low
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard rendered else { return 0 }

        var sum = 0.0
        var sumSq = 0.0
        var count = 0.0

        for y in 1..<(side - 1) {
            let row = y * side
            for x in 1..<(side - 1) {
                let idx = row + x
                let center = Int(pixels[idx])
                let lap = Double(
                    4 * center
                    - Int(pixels[idx - 1])
                    - Int(pixels[idx + 1])
                    - Int(pixels[idx - side])
                    - Int(pixels[idx + side])
                )
                sum += lap
                sumSq += lap * lap
                count += 1
            }
        }

        guard count > 0 else { return 0 }
        let mean = sum / count
        let variance = max(0.0, (sumSq / count) - (mean * mean))
        return min(200.0, sqrt(variance) * 2.5)
    }
}
