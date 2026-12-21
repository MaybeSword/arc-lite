import XCTest
@testable import ArcLite

final class TimeZoneConverterTests: XCTestCase {
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testBasicConversion() {
        let now = date(2026, 1, 15, 12)
        let r = TimeZoneConverter.convert("3pm est to pst", now: now)
        XCTAssertEqual(r?.time, "12:00 PM")
        XCTAssertEqual(r?.zone, "PST")
        XCTAssertEqual(r?.dayOffset, 0)
        XCTAssertEqual(r?.text, "12:00 PM PST")
        XCTAssertEqual(r?.sourceZone, "EST")
        XCTAssertEqual(r?.targetZone, "America/Los_Angeles")
    }

    func testNextDayAndAbbreviations() {
        let now = date(2026, 1, 15, 12)
        let tokyo = TimeZoneConverter.convert("3pm est to tokyo", now: now)
        XCTAssertEqual(tokyo?.time, "5:00 AM")
        XCTAssertEqual(tokyo?.zone, "UTC+9")
        XCTAssertEqual(tokyo?.dayOffset, 1)
        XCTAssertEqual(tokyo?.text, "5:00 AM UTC+9 (next day)")

        let late = TimeZoneConverter.convert("15:30 utc to asia/tokyo", now: now)
        XCTAssertEqual(late?.time, "12:30 AM")
        XCTAssertEqual(late?.dayOffset, 1)

        let back = TimeZoneConverter.convert("3am utc to los angeles", now: now)
        XCTAssertEqual(back?.time, "7:00 PM")
        XCTAssertEqual(back?.zone, "PST")
        XCTAssertEqual(back?.dayOffset, -1)
        XCTAssertEqual(back?.text, "7:00 PM PST (previous day)")
    }

    func testNamedCitiesAndIANA() {
        let now = date(2026, 1, 15, 12)
        XCTAssertEqual(TimeZoneConverter.convert("9:05 am new york to los angeles", now: now)?.text, "6:05 AM PST")
        XCTAssertEqual(TimeZoneConverter.convert("9 am pst to new york", now: now)?.text, "12:00 PM EST")
        XCTAssertEqual(TimeZoneConverter.convert("3pm est to utc", now: now)?.text, "8:00 PM UTC")
        XCTAssertEqual(TimeZoneConverter.convert("3pm est to gmt", now: now)?.text, "8:00 PM GMT")
        XCTAssertEqual(TimeZoneConverter.convert("12am utc to utc", now: now)?.text, "12:00 AM UTC")
        XCTAssertEqual(TimeZoneConverter.convert("3:30pm est to pst", now: now)?.text, "12:30 PM PST")
        XCTAssertEqual(TimeZoneConverter.convert("3pm America/New_York to America/Chicago", now: now)?.text, "2:00 PM CST")
        XCTAssertEqual(TimeZoneConverter.convert("3 PM EST to PST", now: now)?.text, "12:00 PM PST")
    }

    func testDaylightSaving() {
        let summer = date(2026, 7, 15, 12)
        let r = TimeZoneConverter.convert("3pm est to pst", now: summer)
        XCTAssertEqual(r?.text, "12:00 PM PDT")
        XCTAssertEqual(TimeZoneConverter.convert("3pm est to utc", now: summer)?.text, "7:00 PM UTC")
    }

    func testDefaultZoneOffsetsAndNow() {
        let now = date(2026, 1, 15, 12)
        let ny = TimeZone(identifier: "America/New_York")!
        XCTAssertEqual(TimeZoneConverter.convert("3pm to pst", now: now, defaultZone: ny)?.text, "12:00 PM PST")
        XCTAssertEqual(TimeZoneConverter.convert("3pm est to utc+2", now: now)?.text, "10:00 PM UTC+2")
        XCTAssertEqual(TimeZoneConverter.convert("3pm est to +0530", now: now)?.text, "1:30 AM UTC+5:30 (next day)")
        XCTAssertEqual(TimeZoneConverter.convert("now in tokyo", now: now, defaultZone: TimeZone(identifier: "UTC")!)?.text, "9:00 PM UTC+9")
    }

    func testInvalid() {
        let now = date(2026, 1, 15, 12)
        for s in ["3pm mars to pst", "25:00 utc to pst", "13pm utc to pst", "3pm est to", "hello",
                  "3pm est", "3:5 utc to pst", "3pm est to nowhere", "now tokyo", ""] {
            XCTAssertNil(TimeZoneConverter.convert(s, now: now), "should not convert: \(s)")
        }
    }
}
