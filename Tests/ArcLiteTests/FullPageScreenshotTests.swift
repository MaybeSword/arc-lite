import XCTest
@testable import ArcLite

final class FullPageScreenshotTests: XCTestCase {
    func testScrolledZoomedPage() {
        let rect = FullPageScreenshot.rect(viewport: CGSize(width: 900, height: 600),
                                          height: 2001, scrollY: 400, zoom: 1.25)
        XCTAssertEqual(rect, CGRect(x: 0, y: -500, width: 900, height: 2502))
    }

    func testShortPageIncludesViewport() {
        let rect = FullPageScreenshot.rect(viewport: CGSize(width: 900, height: 600),
                                          height: 300, scrollY: 0, zoom: 1)
        XCTAssertEqual(rect, CGRect(x: 0, y: 0, width: 900, height: 600))
    }

    func testRepeatedSavesKeepBothFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try FullPageScreenshot.save(Data([1]), in: directory)
        let second = try FullPageScreenshot.save(Data([2]), in: directory)
        XCTAssertEqual(first.pathExtension, "png")
        XCTAssertEqual(try Data(contentsOf: first), Data([1]))
        XCTAssertEqual(try Data(contentsOf: second), Data([2]))
    }
}
