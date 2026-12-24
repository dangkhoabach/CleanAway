import Testing
@testable import CleanAwayCore

@Suite struct AppVersionTests {
    /// Pairs of versions that followed each other in public releases, one of
    /// each way of writing them.
    @Test(arguments: [
        ("0.1.3217", "0.1.3218"), ("6.824", "6.825"), ("4213", "4215"), ("15.1", "15.1.1"), ("1.4.1", "1.5"), ("9.5.1.43", "9.6"),
        ("0.1.0-beta.78", "0.1.0-beta.80"), ("157.0b2", "157.0b3"), ("6.0.8b15", "6.0.8"), ("6.0.7", "6.0.8b2"), ("5.3.0-beta", "5.3.0"),
        ("5.3.0", "5.4.0-beta"), ("2.0.0", "2.0.1-beta1"), ("2026.8.0-beta.4", "2026.8.0"), ("26.8-beta.1", "26.8-beta.2"),
        ("1.4.8-0919", "1.4.9-0925"), ("2606-374", "2606-376"), ("3_7_20260916", "3_7_20260917"), ("2026-11-29", "2026-12-07"),
        ("2026-09-16_00-09-24", "2026-09-17_00-09-27"), ("1.22.2b", "1.22.3b"), ("1.23b", "1.23.1b"), ("1.9.3b", "1.10.0"),
        ("2609", "2609a"), ("3.5.5a", "3.5.5e"), ("8.12.40-23.BETA", "8.12.40-27.BETA"), ("154.0.8037.57-1.1", "154.0.8037.97-1.1"),
        ("1.0.0.58-stable", "1.0.0.59-stable"), ("102.0", "102.0-1"), ("22", "22.0.1"), ("A76", "A77"), ("159", "159.1"),
        ("2026.09.15-261d405", "2026.09.21-909ac0c"), ("5.6.2.39458645-35219ed6", "5.7.6.40488862-3e43260f"),
        ("2.7-alpha-394-g6ff4e36eec", "2.7-alpha-395-g513ede7139"), ("26.1008.0-28cb682b", "26.1013.0-9bb6696f"),
        ("2026.10.0-daily-102", "2026.10.0-daily-115"), ("3.11.1231+next.0dd6265a22", "3.11.1234+next.92c83011d1"),
    ])
    func theLaterReleaseIsNewer(_ old: String, _ new: String) {
        #expect(AppVersion(new).compared(to: AppVersion(old)) == .newer)
        #expect(AppVersion(old).compared(to: AppVersion(new)) == .older)
    }

    @Test(arguments: [("1.2", "1.2.0"), ("v1.2", "1.2"), ("1.02", "1.2"), ("1.0 (93)", "1.0.93"), ("2.0-RC1", "2.0rc1")])
    func theSameVersionIsWrittenInMoreThanOneWay(_ a: String, _ b: String) {
        #expect(AppVersion(a).compared(to: AppVersion(b)) == .same)
    }

    @Test func aCommitSaysNothingOfTheOrder() {
        #expect(AppVersion("1.4 0294d207").compared(to: AppVersion("1.4 9bb6696f")) == .unknown)
        #expect(AppVersion("").compared(to: AppVersion("1.0")) == .unknown)
    }

    @Test func aBuildNumberCanBeLongerThanAnInteger() {
        #expect(AppVersion("1.202612240000000000000002").compared(to: AppVersion("1.202612240000000000000001")) == .newer)
    }

    @Test func aYearIsNoMajorVersion() {
        #expect(AppVersion("5.3.1").major == 5)
        #expect(AppVersion("0.4").major == 0)
        #expect(AppVersion("2026.9").major == nil)
        #expect(AppVersion("beta").major == nil)
    }
}
