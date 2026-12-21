import XCTest
@testable import ArcLite

final class CalculatorTests: XCTestCase {
    private func value(_ s: String) -> Double? { Calculator.evaluate(s) }

    func testArithmeticAndPrecedence() {
        XCTAssertEqual(value("2x3"), 6)
        XCTAssertEqual(value("2X3"), 6)
        XCTAssertEqual(value("2 x 3"), 6)
        XCTAssertEqual(value("10x2"), 20)
        XCTAssertEqual(value("2.0x3"), 6)
        XCTAssertEqual(value("0 x 10"), 0)
        XCTAssertEqual(value("2+3*4"), 14)
        XCTAssertEqual(value("(2+3)*4"), 20)
        XCTAssertEqual(value("10 / 4"), 2.5)
        XCTAssertEqual(value("7 - 2 - 1"), 4)
        XCTAssertEqual(value("2^3^2"), 512, "exponent is right associative")
        XCTAssertEqual(value("-2^2"), -4, "unary minus applies after exponent")
        XCTAssertEqual(value("2^-2"), 0.25)
        XCTAssertEqual(value("10 mod 3"), 1)
        XCTAssertEqual(value("50%"), 0.5)
        XCTAssertEqual(value("200 * 15%"), 30)
    }

    func testImplicitMultiplicationAndConstants() {
        XCTAssertEqual(value("2(3+4)"), 14)
        XCTAssertEqual(value("2pi") ?? 0, 2 * Double.pi, accuracy: 1e-12)
        XCTAssertEqual(value("2 sqrt(9)"), 6)
        XCTAssertEqual(value("tau") ?? 0, 2 * Double.pi, accuracy: 1e-12)
        XCTAssertEqual(value("e") ?? 0, exp(1.0), accuracy: 1e-12)
        XCTAssertEqual(value("-3 + 2 * (1 + 1)"), 1)
    }

    func testFunctionsAndScientificNotation() {
        XCTAssertEqual(value("sqrt(16)"), 4)
        XCTAssertEqual(value("SQRT(9)"), 3)
        XCTAssertEqual(value("abs(-5)"), 5)
        XCTAssertEqual(value("sin(0)"), 0)
        XCTAssertEqual(value("cos(0)"), 1)
        XCTAssertEqual(value("ln(e)") ?? 0, 1, accuracy: 1e-12)
        XCTAssertEqual(value("log(1000)") ?? 0, 3, accuracy: 1e-12)
        XCTAssertEqual(value("log2(8)") ?? 0, 3, accuracy: 1e-12)
        XCTAssertEqual(value("round(2.6)"), 3)
        XCTAssertEqual(value("floor(2.9)"), 2)
        XCTAssertEqual(value("ceil(2.1)"), 3)
        XCTAssertEqual(value("1e3"), 1000)
        XCTAssertEqual(value("2.5e-2"), 0.025)
        XCTAssertEqual(value("2e") ?? 0, 2 * exp(1.0), accuracy: 1e-12, "e without exponent digits is Euler's number")
    }

    func testFormatting() {
        XCTAssertEqual(Calculator.result(for: "2+2"), "4")
        XCTAssertEqual(Calculator.result(for: "1/4"), "0.25")
        XCTAssertEqual(Calculator.result(for: "1/3"), "0.3333333333")
        XCTAssertEqual(Calculator.result(for: "0.1+0.2"), "0.3")
        XCTAssertEqual(Calculator.result(for: "0-0"), "0")
        XCTAssertEqual(Calculator.format(12.3400), "12.34")
        XCTAssertEqual(Calculator.format(-0.0), "0")
    }

    func testIsPlainNumber() {
        for s in ["42", "2026", "404", "3.14", "192.168", "-42", "+5", "−42", ".5", " 100 "] {
            XCTAssertTrue(Calculator.isPlainNumber(s), "expected plain number: \(s)")
        }
        for s in ["2+2", "2-1", "1e3", "2e", "50%", "2pi", "2(3)", "10 mod 3", "sqrt(16)", "1/2", "(42)", "", ".", "-"] {
            XCTAssertFalse(Calculator.isPlainNumber(s), "expected non-plain expression: \(s)")
        }
    }

    func testInvalidExpressions() {
        for s in ["", "   ", "2+", "1/0", "sqrt(-1)", "foo(2)", "2 3", "1.2.3", "(2+3", "10 mod 0", "hello", "0x10", "0X10", "0x1234", "1+0x10", "(0x10)"] {
            XCTAssertNil(Calculator.evaluate(s), "should not evaluate: \(s)")
        }
    }
}
