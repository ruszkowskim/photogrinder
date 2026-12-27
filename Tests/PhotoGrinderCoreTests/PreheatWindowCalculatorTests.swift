import Testing
@testable import PhotoGrinderCore

struct PreheatWindowCalculatorTests {
    @Test func initialWindowPreheatsFirstEight() {
        let calculator = PreheatWindowCalculator(lookahead: 8, lookbehind: 2)
        let remaining = (1...15).map { "p\($0)" }

        let (cached, diff) = calculator.computeDiff(
            previouslyCached: [],
            remainingIDs: remaining,
            recentlyDecidedIDs: []
        )

        let expected = (1...8).map { "p\($0)" }
        #expect(diff.toStart == expected)
        #expect(diff.toStop.isEmpty)
        #expect(cached == Set(expected))
    }

    @Test func advancingWindowKeepsUndoLookbehindAndStopsOlder() {
        let calculator = PreheatWindowCalculator(lookahead: 4, lookbehind: 2)

        let (cached1, _) = calculator.computeDiff(
            previouslyCached: [],
            remainingIDs: ["p1", "p2", "p3", "p4", "p5", "p6"],
            recentlyDecidedIDs: []
        )
        #expect(cached1 == ["p1", "p2", "p3", "p4"])

        let (cached2, diff2) = calculator.computeDiff(
            previouslyCached: cached1,
            remainingIDs: ["p4", "p5", "p6"],
            recentlyDecidedIDs: ["p1", "p2", "p3"]
        )

        #expect(diff2.toStart == ["p5", "p6"])
        #expect(diff2.toStop == ["p1"])
        #expect(cached2 == ["p2", "p3", "p4", "p5", "p6"])
    }

    @Test func emptyRemainingAndEmptyHistoryStopsAllCached() {
        let calculator = PreheatWindowCalculator(lookahead: 8, lookbehind: 2)
        let (cached, diff) = calculator.computeDiff(
            previouslyCached: ["p1", "p2"],
            remainingIDs: [],
            recentlyDecidedIDs: []
        )

        #expect(cached.isEmpty)
        #expect(diff.toStart.isEmpty)
        #expect(diff.toStop == ["p1", "p2"])
    }
}
