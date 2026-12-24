import Foundation

/// A version as its maker writes it, compared the way people read it:
/// numbers as numbers, `1.2b3` before `1.2`, `1.2` before `1.2.1`.
public struct AppVersion: Sendable, Equatable {
    public enum Order: Sendable, Equatable {
        case older, same, newer
        /// The two differ in a way that has no order, such as a commit id.
        case unknown
    }

    private enum Part: Sendable, Equatable {
        /// The digits without leading zeros: a date or a build number can
        /// be longer than an integer holds.
        case number(String)
        case word(String)
        /// It tells two builds apart, not which came later.
        case commit(String)
    }

    private let parts: [Part]

    public init(_ text: String) {
        var parts: [Part] = []
        for token in text.lowercased().split(whereSeparator: { !$0.isASCII || !($0.isLetter || $0.isNumber) }) {
            if Self.isCommit(token) {
                parts.append(.commit(String(token)))
                continue
            }
            var rest = token
            while let first = rest.first {
                let run = rest.prefix { $0.isNumber == first.isNumber }
                rest = rest.dropFirst(run.count)
                parts.append(first.isNumber ? .number(String(run.drop { $0 == "0" })) : .word(String(run)))
            }
        }
        // "v1.2", "Version 1.2": the word says nothing.
        if parts.count > 1, case .word(let word) = parts[0], ["v", "version", "r", "release"].contains(word) { parts.removeFirst() }
        // "3.5.5a", with no number after the letter, is a fix of 3.5.5;
        // "3.5.5a1" is an alpha of it.
        if case .word(let letter)? = parts.last, letter.count == 1 { parts[parts.count - 1] = .word("fix" + letter) }
        self.parts = parts
    }

    /// The number a version starts with, for telling a major upgrade. Nil
    /// for a year, which grows with the calendar.
    public var major: Int? {
        guard case .number(let digits)? = parts.first, digits.count < 4 else { return nil }
        return Int(digits) ?? 0
    }

    public func compared(to other: AppVersion) -> Order {
        guard !parts.isEmpty, !other.parts.isEmpty else { return .unknown }
        for index in 0..<max(parts.count, other.parts.count) {
            let mine = index < parts.count ? parts[index] : nil
            let theirs = index < other.parts.count ? other.parts[index] : nil
            if mine == theirs { continue }
            switch (mine, theirs) {
            case (.number(let a)?, .number(let b)?): return (a.count, a) < (b.count, b) ? .older : .newer
            case (.commit?, _), (_, .commit?): return .unknown
            case (.word(let a)?, .word(let b)?):
                if let a = Self.stage(a), let b = Self.stage(b) { return a < b ? .older : .newer }
                return a < b ? .older : .newer
            case (.word(let word)?, _): return Self.stage(word) == nil && theirs == nil ? .newer : .older
            case (_, .word(let word)?): return Self.stage(word) == nil && mine == nil ? .older : .newer
            // "1.2.0" is "1.2".
            case (.number(let digits)?, nil): if !digits.isEmpty { return .newer }
            case (nil, .number(let digits)?): if !digits.isEmpty { return .older }
            case (nil, nil): break
            }
        }
        return .same
    }

    /// Seven or more hexadecimal digits, letters and numbers mixed.
    private static func isCommit(_ token: Substring) -> Bool {
        token.count >= 7 && token.allSatisfy(\.isHexDigit) && token.contains(where: \.isLetter) && token.contains(where: \.isNumber)
    }

    /// Where a word stands on the way to the finished version; nil for any
    /// other word.
    private static func stage(_ word: String) -> Int? {
        ["nightly", "snapshot", "canary", "dev", "pre", "preview", "a", "alpha", "b", "beta", "rc"].firstIndex(of: word)
    }
}
