import CoreGraphics
import Foundation
import Testing
@testable import CleanAwayCore

@Suite struct TreemapLayoutTests {
    private let frame = CGRect(x: 20, y: 10, width: 700, height: 500)
    private let legible = CGSize(width: 90, height: 56)

    private func area(_ rect: CGRect) -> Double { rect.width * rect.height }

    /// Every tile inside the frame, none over another, and no gap: the
    /// areas add up to the frame's.
    private func expectFills(_ rects: [CGRect], _ frame: CGRect, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(rects.reduce(0) { $0 + area($1) } - area(frame)) < 0.01, sourceLocation: sourceLocation)
        for (index, rect) in rects.enumerated() {
            #expect(frame.insetBy(dx: -0.001, dy: -0.001).contains(rect), sourceLocation: sourceLocation)
            for other in rects[(index + 1)...] {
                let shared = rect.intersection(other)
                #expect(shared.isNull || area(shared) < 0.01, sourceLocation: sourceLocation)
            }
        }
    }

    @Test func areasFollowTheWeightsAndFillTheFrame() {
        let weights: [Double] = [92.4, 38.7, 27.1, 17.4, 9.6, 6.2, 3.8, 1.4, 0.9, 1.3]
        let rects = TreemapLayout.rects(for: weights, in: frame)
        expectFills(rects, frame)
        let total = weights.reduce(0, +)
        for (weight, rect) in zip(weights, rects) {
            #expect(abs(area(rect) / area(frame) - weight / total) < 0.000_001)
        }
    }

    @Test(arguments: [CGSize(width: 1000, height: 60), CGSize(width: 60, height: 1000), CGSize(width: 333, height: 333)])
    func fillsAFrameOfAnyShape(size: CGSize) {
        let frame = CGRect(origin: .zero, size: size)
        expectFills(TreemapLayout.rects(for: (1...40).reversed().map(Double.init), in: frame), frame)
    }

    @Test func tilesStayCloseToSquare() {
        let rects = TreemapLayout.rects(for: [6, 6, 4, 3, 2, 2, 1], in: CGRect(x: 0, y: 0, width: 600, height: 400))
        #expect(rects.allSatisfy { max($0.width / $0.height, $0.height / $0.width) < 3 })
    }

    @Test func nothingGetsNoTile() {
        #expect(TreemapLayout.rects(for: [], in: frame).isEmpty)
        #expect(TreemapLayout.rects(for: [0, 0], in: frame).allSatisfy { area($0) == 0 })
        #expect(TreemapLayout.rects(for: [3, 1], in: .zero).allSatisfy { area($0) == 0 })
        let rects = TreemapLayout.rects(for: [3, 0, 1], in: frame)
        #expect(area(rects[1]) == 0)
        expectFills([rects[0], rects[2]], frame)
    }

    @Test func oneItemTakesTheWholeFrame() {
        #expect(TreemapLayout.rects(for: [5], in: frame) == [frame])
    }

    // MARK: - Map of a folder

    /// Items too small for a tile share one with the bytes not listed, and
    /// no byte is lost on the way.
    @Test func smallItemsShareTheLastTile() throws {
        let bytes: [Int64] = [92_400, 38_700, 27_100, 17_400, 9_600, 6_200, 3_800, 1_400, 900, 30, 2]
        let map = TreemapLayout.map(of: bytes, restBytes: 1_300, in: frame, minimum: legible)

        #expect(map.items.count > 3 && map.items.count < bytes.count)
        #expect(map.items.allSatisfy { $0.width >= legible.width && $0.height >= legible.height })
        #expect(map.restBytes == 1_300 + bytes[map.items.count...].reduce(0, +))
        let rest = try #require(map.rest)
        expectFills(map.items + [rest], frame)
        let total = Double(bytes.reduce(1_300, +))
        #expect(abs(area(rest) / area(frame) - Double(map.restBytes) / total) < 0.000_001)
    }

    @Test func everyItemHasATileWhenThereIsRoom() {
        let map = TreemapLayout.map(of: [50, 30, 20], in: frame, minimum: legible)
        #expect(map.items.count == 3)
        #expect(map.rest == nil && map.restBytes == 0)
    }

    /// One huge item: it keeps its tile, whatever is left of the others.
    @Test func aHugeItemKeepsItsTile() throws {
        let map = TreemapLayout.map(of: [1_000_000, 10, 5], in: frame, minimum: legible)
        #expect(map.items.count == 1)
        #expect(map.restBytes == 15)
        expectFills(map.items + [try #require(map.rest)], frame)
    }

    @Test func aFolderWithOnlySmallItemsIsOneTile() {
        let map = TreemapLayout.map(of: [], restBytes: 40, in: frame, minimum: legible)
        #expect(map == TreemapLayout.Map(items: [], rest: frame, restBytes: 40))
    }

    @Test func anEmptyFolderHasNoTile() {
        #expect(TreemapLayout.map(of: [], in: frame, minimum: legible) == TreemapLayout.Map(items: [], rest: nil, restBytes: 0))
        #expect(TreemapLayout.map(of: [0, 0], in: frame, minimum: legible).items.isEmpty)
    }

    @Test func readableTilesAreNeverTooSmallToRead() {
        let minimum = CGSize(width: 112, height: 64)
        // One item takes nearly everything, in the smallest pane and a wide one.
        for size in [CGSize(width: 504, height: 468), CGSize(width: 1024, height: 348)] {
            for bytes: [Int64] in [[1_000_000, 10, 5], [1_000_000, 900_000, 3, 2, 1], [100, 90, 5, 4, 3, 2, 1]] {
                let rect = CGRect(origin: .zero, size: size)
                let rects = TreemapLayout.readableRects(for: bytes, in: rect, minimum: minimum)
                #expect(rects.count == bytes.count)
                #expect(rects.allSatisfy { $0.width >= minimum.width && $0.height >= minimum.height })
                #expect(abs(rects.reduce(0) { $0 + $1.width * $1.height } - rect.width * rect.height) < 1)
                // Still no small item with more room than a larger one.
                let areas = rects.map { $0.width * $0.height }
                #expect(zip(areas, areas.dropFirst()).allSatisfy { $0 >= $1 - 1 })
            }
        }
    }

    @Test func readableTilesKeepTheirSharesWhenTheyFit() {
        let rect = CGRect(x: 0, y: 0, width: 1000, height: 340)
        let rects = TreemapLayout.readableRects(for: [50, 30, 20], in: rect, minimum: CGSize(width: 112, height: 64))
        #expect(rects == TreemapLayout.rects(for: [0.5, 0.3, 0.2], in: rect))
        #expect(TreemapLayout.readableRects(for: [], in: rect, minimum: .zero).isEmpty)
        #expect(TreemapLayout.readableRects(for: [0], in: rect, minimum: .zero) == [.zero])
    }

    @Test func readableTilesComeCloseWhereThereIsNoRoom() {
        let bytes: [Int64] = [1_000_000, 900_000, 40, 30, 20, 10, 5]
        let rects = TreemapLayout.readableRects(for: bytes, in: CGRect(x: 0, y: 0, width: 504, height: 468), minimum: CGSize(width: 168, height: 100))
        // Seven don't fit at 168 by 100: still readable, still the largest first.
        #expect(rects.allSatisfy { $0.width >= 112 && $0.height >= 64 })
        #expect(rects[0].width * rects[0].height > 1.5 * rects[6].width * rects[6].height)
        #expect(TreemapLayout.readableRects(for: bytes, in: CGRect(x: 0, y: 0, width: 20, height: 10), minimum: CGSize(width: 168, height: 100)).count == 7)
    }
}
