import XCTest
@testable import ArcLite

final class UnitConverterTests: XCTestCase {
    private func value(_ s: String) -> Double? { UnitConverter.convert(s)?.value }

    func testLength() {
        XCTAssertEqual(value("10 km to mi") ?? 0, 6.2137119224, accuracy: 1e-9)
        XCTAssertEqual(value("10km to miles") ?? 0, 6.2137119224, accuracy: 1e-9)
        XCTAssertEqual(value("1 mile to km") ?? 0, 1.609344, accuracy: 1e-9)
        XCTAssertEqual(value("100 cm in m") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(value("12 in to ft") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(value("3 ft to inches") ?? 0, 36, accuracy: 1e-12)
        XCTAssertEqual(value("1 nmi to m") ?? 0, 1852, accuracy: 1e-12)
        XCTAssertEqual(value("1 km -> m") ?? 0, 1000, accuracy: 1e-12)
        XCTAssertEqual(UnitConverter.convert("10 KM to MI")?.symbol, "mi")
    }

    func testMassAndVolume() {
        XCTAssertEqual(value("1 kg to lb") ?? 0, 2.2046226218, accuracy: 1e-9)
        XCTAssertEqual(value("1 lb to g") ?? 0, 453.59237, accuracy: 1e-9)
        XCTAssertEqual(value("16 oz to lb") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(value("1 l to ml") ?? 0, 1000, accuracy: 1e-12)
        XCTAssertEqual(value("1 gal to l") ?? 0, 3.785411784, accuracy: 1e-9)
        XCTAssertEqual(value("2 cups to ml") ?? 0, 473.176473, accuracy: 1e-9)
        XCTAssertEqual(value("1 tbsp to tsp") ?? 0, 3, accuracy: 1e-9)
        XCTAssertEqual(UnitConverter.convert("500 ml to l")?.formatted, "0.5 L")
    }

    func testTemperature() {
        XCTAssertEqual(value("100 f to c") ?? 0, 37.7777777778, accuracy: 1e-9)
        XCTAssertEqual(value("100 °F to °C") ?? 0, 37.7777777778, accuracy: 1e-9)
        XCTAssertEqual(value("0 c to f") ?? 0, 32, accuracy: 1e-12)
        XCTAssertEqual(value("32 f to c") ?? 0, 0, accuracy: 1e-12)
        XCTAssertEqual(value("0 c to k") ?? 0, 273.15, accuracy: 1e-12)
        XCTAssertEqual(value("273.15 k to c") ?? 0, 0, accuracy: 1e-12)
        XCTAssertEqual(value("-40 c to f") ?? 0, -40, accuracy: 1e-12)
        XCTAssertEqual(UnitConverter.convert("100F to C")?.symbol, "°C")
    }

    func testTimeSpeedDataArea() {
        XCTAssertEqual(value("2 hours to minutes") ?? 0, 120, accuracy: 1e-12)
        XCTAssertEqual(value("1 day to hours") ?? 0, 24, accuracy: 1e-12)
        XCTAssertEqual(value("60 mph to km/h") ?? 0, 96.56064, accuracy: 1e-9)
        XCTAssertEqual(value("1 m/s to km/h") ?? 0, 3.6, accuracy: 1e-12)
        XCTAssertEqual(value("1 gb to mb") ?? 0, 1000, accuracy: 1e-9)
        XCTAssertEqual(value("1 gib to mib") ?? 0, 1024, accuracy: 1e-9)
        XCTAssertEqual(value("1 gb to gib") ?? 0, 0.9313225746, accuracy: 1e-9)
        XCTAssertEqual(value("1 acre to m2") ?? 0, 4046.8564224, accuracy: 1e-9)
        XCTAssertEqual(value("1 ha to acres") ?? 0, 2.4710538147, accuracy: 1e-9)
        XCTAssertEqual(value("convert 2 kg to g") ?? 0, 2000, accuracy: 1e-9)
        XCTAssertEqual(UnitConverter.convert("1 kg to g")?.formatted, "1000 g")
        XCTAssertEqual(UnitConverter.convert("1 kg to g")?.summary, "1 kg → g")
    }

    func testInvalidAndMismatched() {
        XCTAssertNil(UnitConverter.convert("10 km to kg"))
        XCTAssertNil(UnitConverter.convert("10 zz to m"))
        XCTAssertNil(UnitConverter.convert("abc to m"))
        XCTAssertNil(UnitConverter.convert("10 km to"))
        XCTAssertNil(UnitConverter.convert("10"))
        XCTAssertNil(UnitConverter.convert("10 in cm"))
        XCTAssertNil(UnitConverter.convert("3pm est to pst"))
    }
}
