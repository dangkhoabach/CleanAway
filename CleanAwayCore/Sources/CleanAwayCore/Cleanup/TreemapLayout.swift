import CoreGraphics
import Foundation

/// A map of tiles: each item gets a share of the rectangle as large as its
/// share of the bytes, in tiles as close to square as they come (the
/// "squarified" treemap of Bruls, Huizing and van Wijk).
public enum TreemapLayout {
    /// One rectangle for each weight, in the same order. Together they fill
    /// `rect` without overlapping; a weight of 0 or less gets an empty one.
    /// Given largest first, the tiles come out closest to square.
    public static func rects(for weights: [Double], in rect: CGRect) -> [CGRect] {
        let weights = weights.map { max($0, 0) }
        let total = weights.reduce(0, +)
        var result = [CGRect](repeating: CGRect(origin: rect.origin, size: .zero), count: weights.count)
        guard total > 0, rect.width > 0, rect.height > 0 else { return result }

        let areas = weights.map { $0 / total * rect.width * rect.height }
        let placed = areas.indices.filter { areas[$0] > 0 }
        var free = rect
        var start = 0
        while start < placed.count {
            // A row runs along the shorter side of what is left, and takes
            // items for as long as they make its tiles squarer.
            let side = min(free.width, free.height)
            var row = areas[placed[start]]
            var smallest = row, largest = row
            var end = start + 1
            while end < placed.count {
                let area = areas[placed[end]]
                let next = worstRatio(smallest: min(smallest, area), largest: max(largest, area), row: row + area, side: side)
                if next > worstRatio(smallest: smallest, largest: largest, row: row, side: side) { break }
                (smallest, largest, row) = (min(smallest, area), max(largest, area), row + area)
                end += 1
            }

            let isWide = free.width >= free.height
            // The last row takes all that is left, so rounding leaves no gap.
            let depth = end == placed.count ? (isWide ? free.width : free.height) : row / side
            var offset: CGFloat = 0
            for index in placed[start..<end] {
                let length = areas[index] / row * side
                result[index] = isWide
                    ? CGRect(x: free.minX, y: free.minY + offset, width: depth, height: length)
                    : CGRect(x: free.minX + offset, y: free.minY, width: length, height: depth)
                offset += length
            }
            if isWide {
                free = CGRect(x: free.minX + depth, y: free.minY, width: max(0, free.width - depth), height: free.height)
            } else {
                free = CGRect(x: free.minX, y: free.minY + depth, width: free.width, height: max(0, free.height - depth))
            }
            start = end
        }
        return result
    }

    /// Like `rects(for:in:)`, with the small ones enlarged until every tile is
    /// at least `minimum`: for a few items that must all be readable, whose
    /// areas are then close to their bytes rather than equal to them. Without
    /// room for that, the tiles are as near to `minimum` as they come.
    public static func readableRects(for bytes: [Int64], in rect: CGRect, minimum: CGSize) -> [CGRect] {
        let total = bytes.reduce(0.0) { $0 + Double(max($1, 0)) }
        guard total > 0 else { return rects(for: bytes.map(Double.init), in: rect) }
        let shares = bytes.map { Double(max($0, 0)) / total }
        // Up to half of the largest, which so stays the one that stands out.
        let floors = stride(from: 0, through: (shares.max() ?? 0) / 2, by: 0.005)
        let layouts = floors.map { floor in rects(for: shares.map { max($0, floor) }, in: rect) }
        for scale in stride(from: 1, to: 0, by: -0.1) {
            if let fits = layouts.first(where: { $0.allSatisfy { $0.width >= minimum.width * scale && $0.height >= minimum.height * scale } }) {
                return fits
            }
        }
        return layouts[0]
    }

    /// How far from square the row's worst tile is; 1 is a square.
    private static func worstRatio(smallest: Double, largest: Double, row: Double, side: Double) -> Double {
        max(side * side * largest / (row * row), row * row / (side * side * smallest))
    }

    /// The tiles of a folder: its largest items, and one more for the rest.
    public struct Map: Equatable, Sendable {
        /// The tiles of the first `items.count` items.
        public let items: [CGRect]
        /// The tile of every item that has none of its own; nil without any.
        public let rest: CGRect?
        /// The bytes `rest` stands for.
        public let restBytes: Int64
    }

    /// Items get a tile of their own, largest first, for as long as every
    /// tile is at least `minimum`, so its name can be read; the others share
    /// the last tile with `restBytes`. The largest always has its own.
    /// `bytes` are largest first.
    public static func map(of bytes: [Int64], restBytes: Int64 = 0, in rect: CGRect, minimum: CGSize) -> Map {
        var shown = bytes.prefix { $0 > 0 }.count
        while true {
            let rest = restBytes + bytes[shown...].reduce(0, +)
            let weights = bytes[..<shown].map(Double.init) + (rest > 0 ? [Double(rest)] : [])
            let rects = rects(for: weights, in: rect)
            let items = Array(rects[..<shown])
            if shown <= 1 || items.allSatisfy({ $0.width >= minimum.width && $0.height >= minimum.height }) {
                return Map(items: items, rest: rest > 0 ? rects.last : nil, restBytes: rest)
            }
            shown -= 1
        }
    }
}
