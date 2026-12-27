import Foundation

/// Delta between the previous and next image-caching windows.
public struct PreheatDiff: Equatable, Sendable {
    public let toStart: [String]
    public let toStop: [String]

    public init(toStart: [String], toStop: [String]) {
        self.toStart = toStart
        self.toStop = toStop
    }
}

/// Computes minimal start/stop caching diffs for a swipe deck with lookahead and undo lookbehind.
public struct PreheatWindowCalculator: Sendable {
    public let lookahead: Int
    public let lookbehind: Int

    public init(lookahead: Int = 8, lookbehind: Int = 2) {
        self.lookahead = max(0, lookahead)
        self.lookbehind = max(0, lookbehind)
    }

    public func computeDiff(
        previouslyCached: Set<String>,
        remainingIDs: [String],
        recentlyDecidedIDs: [String]
    ) -> (newCached: Set<String>, diff: PreheatDiff) {
        let forwardSlice = remainingIDs.prefix(lookahead)
        let backwardSlice = recentlyDecidedIDs.suffix(lookbehind)

        var desiredOrder: [String] = []
        var desiredSet: Set<String> = []

        for id in forwardSlice where desiredSet.insert(id).inserted {
            desiredOrder.append(id)
        }
        for id in backwardSlice where desiredSet.insert(id).inserted {
            desiredOrder.append(id)
        }

        let toStart = desiredOrder.filter { !previouslyCached.contains($0) }
        let toStop = previouslyCached.filter { !desiredSet.contains($0) }.sorted()

        return (desiredSet, PreheatDiff(toStart: toStart, toStop: toStop))
    }
}
