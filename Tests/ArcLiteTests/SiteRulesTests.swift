import Foundation
import XCTest
@testable import ArcLite

final class SiteRulesTests: XCTestCase {
    func testParsesAllAttributes() {
        let r = SiteRules.parse("news.ycombinator.com: space=Work, reader, mute, dark, nojs, block=22-6")
        XCTAssertEqual(r, .init(domain: "news.ycombinator.com", space: "Work", reader: true, mute: true,
                                dark: true, nojs: true, blockStart: 22, blockEnd: 6))
    }

    func testParsesSubsetInAnyOrder() {
        let r = SiteRules.parse("example.com: mute, space=Personal")
        XCTAssertEqual(r, .init(domain: "example.com", space: "Personal", mute: true))
    }

    func testNormalizesDomain() {
        XCTAssertEqual(SiteRules.parse("https://WWW.Example.com/foo: mute")?.domain, "example.com")
        XCTAssertEqual(SiteRules.parse(" example.com. : mute")?.domain, "example.com")
    }

    func testNoAttributesIsValid() {
        XCTAssertEqual(SiteRules.parse("example.com:"), .init(domain: "example.com"))
    }

    func testRejectsMissingColon() {
        XCTAssertNil(SiteRules.parse("example.com mute"))
    }

    func testRejectsEmptyDomain() {
        XCTAssertNil(SiteRules.parse(": mute"))
    }

    func testRejectsUnknownAttribute() {
        XCTAssertNil(SiteRules.parse("example.com: bogus"))
    }

    func testRejectsSpaceWithNoName() {
        XCTAssertNil(SiteRules.parse("example.com: space="))
    }

    func testRejectsFlagWithValue() {
        XCTAssertNil(SiteRules.parse("example.com: mute=true"))
    }

    func testRejectsMalformedBlockRange() {
        XCTAssertNil(SiteRules.parse("example.com: block=9"))
        XCTAssertNil(SiteRules.parse("example.com: block=9-24"))
        XCTAssertNil(SiteRules.parse("example.com: block=-1-5"))
        XCTAssertNil(SiteRules.parse("example.com: block=abc-def"))
    }

    func testValidate() {
        XCTAssertNil(SiteRules.validate("example.com: reader"))
        XCTAssertNotNil(SiteRules.validate("example.com mute"))
    }

    // MARK: Matching

    func testMatchesDomainAndSubdomains() {
        XCTAssertTrue(SiteRules.matches(host: "news.ycombinator.com", domain: "news.ycombinator.com"))
        XCTAssertTrue(SiteRules.matches(host: "mail.google.com", domain: "google.com"))
        XCTAssertFalse(SiteRules.matches(host: "notgoogle.com", domain: "google.com"))
        XCTAssertFalse(SiteRules.matches(host: "google.com.evil.com", domain: "google.com"))
    }

    func testRuleForHostPicksLastMatch() {
        let rules = [SiteRules.parse("example.com: mute")!, SiteRules.parse("example.com: dark")!]
        XCTAssertEqual(SiteRules.rule(for: "example.com", in: rules), rules[1])
    }

    func testRuleForHostNoMatch() {
        XCTAssertNil(SiteRules.rule(for: "other.com", in: [SiteRules.parse("example.com: mute")!]))
    }

    // MARK: Focus hours

    func testBlockRangeWithinDay() {
        let r = SiteRules.parse("example.com: block=9-17")!
        XCTAssertFalse(SiteRules.isBlocked(r, atHour: 8))
        XCTAssertTrue(SiteRules.isBlocked(r, atHour: 9))
        XCTAssertTrue(SiteRules.isBlocked(r, atHour: 16))
        XCTAssertFalse(SiteRules.isBlocked(r, atHour: 17))
    }

    func testBlockRangeWrapsPastMidnight() {
        let r = SiteRules.parse("example.com: block=22-6")!
        XCTAssertTrue(SiteRules.isBlocked(r, atHour: 23))
        XCTAssertTrue(SiteRules.isBlocked(r, atHour: 0))
        XCTAssertTrue(SiteRules.isBlocked(r, atHour: 5))
        XCTAssertFalse(SiteRules.isBlocked(r, atHour: 6))
        XCTAssertFalse(SiteRules.isBlocked(r, atHour: 21))
    }

    func testBlockRangeSameHourMeansAllDay() {
        let r = SiteRules.parse("example.com: block=5-5")!
        XCTAssertTrue(SiteRules.isBlocked(r, atHour: 0))
        XCTAssertTrue(SiteRules.isBlocked(r, atHour: 23))
    }

    func testNoBlockRangeNeverBlocks() {
        let r = SiteRules.parse("example.com: mute")!
        for h in 0...23 { XCTAssertFalse(SiteRules.isBlocked(r, atHour: h)) }
    }

    func testMatchesHostWithTrailingDot() {
        XCTAssertTrue(SiteRules.matches(host: "example.com.", domain: "example.com"))
        XCTAssertTrue(SiteRules.matches(host: "mail.google.com...", domain: "google.com"))
    }

    // MARK: Dark filter JS

    func testDarkFilterJSNilWhenNoDarkRules() {
        XCTAssertNil(SiteRules.darkFilterJS(for: [SiteRules.parse("example.com: mute")!]))
        XCTAssertNil(SiteRules.darkFilterJS(for: []))
    }

    func testDarkFilterJSIncludesOverridingRulesInOrder() {
        let rules = [SiteRules.parse("google.com: dark")!, SiteRules.parse("docs.google.com: reader")!]
        let js = SiteRules.darkFilterJS(for: rules)
        XCTAssertNotNil(js)
        XCTAssertTrue(js?.contains("[\"google.com\",true],[\"docs.google.com\",false]") == true)
    }
}

extension SiteRulesTests {
    func testFocusHoursForLiveAndDiscardedTabs() {
        let rules = ["example.org: block=22-6", "work.example.org: mute"].compactMap(SiteRules.parse)
        let saved = URL(string: "https://example.org/article")
        func blocked(_ live: String?, _ hour: Int) -> Bool {
            SiteRules.shouldBlockTab(liveURL: live.flatMap { URL(string: $0) }, savedURL: saved,
                                     rules: rules, hour: hour)
        }
        XCTAssertTrue(blocked(nil, 22))
        XCTAssertTrue(blocked("about:blank", 5))
        XCTAssertFalse(blocked(nil, 6))
        XCTAssertTrue(blocked("https://news.example.org/new#section", 0))
        XCTAssertFalse(blocked("https://work.example.org/", 23))
        XCTAssertFalse(blocked("https://other.org/", 23))
        XCTAssertFalse(SiteRules.shouldBlockTab(liveURL: nil, savedURL: nil, rules: rules, hour: 22))
    }
}
