import Foundation
import Testing
@testable import PhotoGrinderCore

struct SimilarPhotoClustererTests {
    private let dec2022 = YearMonth(year: 2022, month: 12)
    private let nov2022 = YearMonth(year: 2022, month: 11)

    private func candidate(
        _ id: String,
        month: YearMonth? = nil,
        date: Date? = Date(timeIntervalSince1970: 1_700_000_000),
        pixelArea: Int = 12_000_000,
        isFavorite: Bool = false,
        sharpness: Double = 50.0
    ) -> SimilarCandidate {
        SimilarCandidate(
            assetID: id,
            yearMonth: month ?? dec2022,
            creationDate: date,
            pixelArea: pixelArea,
            isFavorite: isFavorite,
            sharpnessScore: sharpness
        )
    }

    @Test func emptyAndSingleCandidateProduceNoGroups() {
        let emptyGroups = SimilarPhotoClusterer.cluster(
            candidates: [],
            threshold: SimilaritySensitivity.balanced.threshold,
            distance: { _, _ in nil }
        )
        #expect(emptyGroups.isEmpty)

        let singleGroups = SimilarPhotoClusterer.cluster(
            candidates: [candidate("only")],
            threshold: SimilaritySensitivity.balanced.threshold,
            distance: { _, _ in 0.0 }
        )
        #expect(singleGroups.isEmpty)
    }

    @Test func clustersSimilarPhotosAndExcludesUnrelated() {
        let items = [
            candidate("a1", sharpness: 40),
            candidate("a2", sharpness: 95),
            candidate("unique", sharpness: 150)
        ]

        let groups = SimilarPhotoClusterer.cluster(
            candidates: items,
            threshold: 0.55
        ) { i, j in
            let ids = Set([items[i].assetID, items[j].assetID])
            return ids == ["a1", "a2"] ? 0.25 : 0.92
        }

        #expect(groups.count == 1)
        #expect(groups[0].bestAssetID == "a2")
        #expect(groups[0].selectedKeepIDs == ["a2"])
        #expect(groups[0].stagedTrashIDs == ["a1"])
    }

    @Test func bestShotPrefersFavoriteThenSharpnessThenResolution() {
        let items = [
            candidate("low-res", pixelArea: 2_000_000, isFavorite: false, sharpness: 80),
            candidate("hi-res-sharp", pixelArea: 48_000_000, isFavorite: false, sharpness: 120),
            candidate("fav-soft", pixelArea: 8_000_000, isFavorite: true, sharpness: 20)
        ]

        let ranked = BestShotScorer.rank(items)
        #expect(ranked.map(\.assetID) == ["fav-soft", "hi-res-sharp", "low-res"])
    }

    @Test func multipleFavoritesInClusterAllKeptByDefault() {
        let items = [
            candidate("f1", isFavorite: true, sharpness: 60),
            candidate("f2", isFavorite: true, sharpness: 90),
            candidate("non-fav", isFavorite: false, sharpness: 110)
        ]

        let groups = SimilarPhotoClusterer.cluster(
            candidates: items,
            threshold: 0.55,
            distance: { _, _ in 0.2 }
        )

        #expect(groups.count == 1)
        #expect(groups[0].bestAssetID == "f2")
        #expect(groups[0].selectedKeepIDs == ["f1", "f2"])
        #expect(groups[0].stagedTrashIDs == ["non-fav"])
    }

    @Test func timeWindowSkipsDistantPairs() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let twoDaysLater = t0.addingTimeInterval(48 * 3600)
        let items = [
            candidate("day1", date: t0, sharpness: 50),
            candidate("day3", date: twoDaysLater, sharpness: 90)
        ]

        let groups = SimilarPhotoClusterer.cluster(
            candidates: items,
            threshold: 0.55,
            maxTimeWindow: 24 * 3600,
            distance: { _, _ in 0.1 }
        )

        #expect(groups.isEmpty)
    }

    @Test func toggleSelectionKeepAllAndKeepOnlyBest() {
        let items = [
            candidate("p1", month: dec2022, sharpness: 100),
            candidate("p2", month: nov2022, sharpness: 50)
        ]

        var group = SimilarPhotoClusterer.cluster(
            candidates: items,
            threshold: 0.55,
            distance: { _, _ in 0.2 }
        )[0]

        #expect(group.keepCount == 1)
        #expect(group.trashCount == 1)

        group.toggleSelection(assetID: "p2")
        #expect(group.selectedKeepIDs == ["p1", "p2"])
        #expect(group.trashCount == 0)

        group.keepOnlyBest()
        #expect(group.selectedKeepIDs == ["p1"])

        group.keepAll()
        #expect(group.selectedKeepIDs == ["p1", "p2"])

        group.toggleSelection(assetID: "p1")
        let decisions = group.decisionsByMonth()
        #expect(decisions[dec2022]?["p1"] == .trash)
        #expect(decisions[nov2022]?["p2"] == .keep)
    }

    @Test func reclusteringWithStricterThresholdSplitsLooseGroups() {
        let items = [
            candidate("x1", sharpness: 80),
            candidate("x2", sharpness: 70),
            candidate("x3", sharpness: 60)
        ]

        let pairDistance: (Int, Int) -> Float? = { i, j in
            let ids = Set([items[i].assetID, items[j].assetID])
            if ids == ["x1", "x2"] { return 0.30 }
            if ids == ["x2", "x3"] { return 0.65 }
            return 0.85
        }

        let broad = SimilarPhotoClusterer.cluster(
            candidates: items,
            threshold: SimilaritySensitivity.broad.threshold,
            distance: pairDistance
        )
        #expect(broad.count == 1)
        #expect(broad[0].candidates.count == 3)

        let strict = SimilarPhotoClusterer.cluster(
            candidates: items,
            threshold: SimilaritySensitivity.strict.threshold,
            distance: pairDistance
        )
        #expect(strict.count == 1)
        #expect(strict[0].candidates.map(\.assetID) == ["x1", "x2"])
    }

    @Test func perceptualDescriptorIdenticalAndSlightlyShiftedAreClose() {
        var bytesA = [UInt8]()
        var bytesB = [UInt8]()
        for y in 0..<16 {
            for x in 0..<16 {
                let r = UInt8(min(255, x * 16))
                let g = UInt8(min(255, y * 16))
                let b: UInt8 = 90
                bytesA.append(contentsOf: [r, g, b, 255])
                bytesB.append(contentsOf: [UInt8(min(255, Int(r) + 12)), UInt8(min(255, Int(g) + 8)), UInt8(b + 5), 255])
            }
        }

        let vecA = PerceptualDescriptor.normalizedVector(fromRGBABytes: bytesA, width: 16, height: 16)
        let vecB = PerceptualDescriptor.normalizedVector(fromRGBABytes: bytesB, width: 16, height: 16)

        #expect(PerceptualDescriptor.distance(vecA, vecA) < 0.0001)
        #expect(PerceptualDescriptor.distance(vecA, vecB) < 0.35)
    }

    @Test func perceptualDescriptorUnrelatedImagesAreFarApart() {
        var bytesA = [UInt8]()
        var bytesB = [UInt8]()
        for y in 0..<16 {
            for x in 0..<16 {
                bytesA.append(contentsOf: [UInt8(x * 16), 20, 20, 255])
                bytesB.append(contentsOf: [20, 20, UInt8((15 - y) * 16), 255])
            }
        }

        let vecA = PerceptualDescriptor.normalizedVector(fromRGBABytes: bytesA, width: 16, height: 16)
        let vecB = PerceptualDescriptor.normalizedVector(fromRGBABytes: bytesB, width: 16, height: 16)

        #expect(PerceptualDescriptor.distance(vecA, vecB) > 0.9)
    }

    @Test func perceptualDescriptorBlankOrSolidImagesDoNotFalseMatch() {
        let zeroBytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
        let solidBytes = [UInt8](repeating: 128, count: 16 * 16 * 4)

        let zeroVec = PerceptualDescriptor.normalizedVector(fromRGBABytes: zeroBytes, width: 16, height: 16)
        let solidVec = PerceptualDescriptor.normalizedVector(fromRGBABytes: solidBytes, width: 16, height: 16)

        #expect(zeroVec.isEmpty)
        #expect(solidVec.isEmpty)
        #expect(PerceptualDescriptor.distance(zeroVec, zeroVec) == 2.0)
        #expect(PerceptualDescriptor.distance(solidVec, solidVec) == 2.0)
    }

    @Test func perceptualDescriptorClustersOnlyMatchingPairAmongDistinctPhotos() {
        func makePattern(_ pixel: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [Float] {
            var bytes = [UInt8]()
            bytes.reserveCapacity(16 * 16 * 4)
            for y in 0..<16 {
                for x in 0..<16 {
                    let (r, g, b) = pixel(x, y)
                    bytes.append(contentsOf: [r, g, b, 255])
                }
            }
            return PerceptualDescriptor.normalizedVector(fromRGBABytes: bytes, width: 16, height: 16)
        }

        let vectors: [[Float]] = [
            makePattern { x, y in (UInt8(x * 16), UInt8(y * 16), 90) },
            makePattern { x, y in (UInt8(min(255, x * 16 + 10)), UInt8(min(255, y * 16 + 6)), 94) },
            makePattern { x, _ in (UInt8(x * 16), 10, 10) },
            makePattern { _, y in (10, UInt8(y * 16), 10) },
            makePattern { x, y in (10, 10, UInt8(min(255, (15 - x + 15 - y) * 8))) },
            makePattern { x, y in
                let v: UInt8 = ((x + y) % 2 == 0) ? 240 : 15
                return (v, v, v)
            }
        ]

        let candidates = [
            candidate("dup1", sharpness: 95),
            candidate("dup2", sharpness: 75),
            candidate("red", sharpness: 120),
            candidate("green", sharpness: 110),
            candidate("blue", sharpness: 100),
            candidate("checker", sharpness: 130)
        ]

        for sensitivity in SimilaritySensitivity.allCases {
            let groups = SimilarPhotoClusterer.cluster(
                candidates: candidates,
                threshold: sensitivity.threshold
            ) { i, j in
                PerceptualDescriptor.distance(vectors[i], vectors[j])
            }
            #expect(groups.count == 1)
            #expect(Set(groups[0].assetIDs) == ["dup1", "dup2"])
            #expect(groups[0].bestAssetID == "dup1")
        }
    }
}
