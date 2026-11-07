import AppKit
import XCTest
@testable import ArcLite

final class IconTests: XCTestCase {
    private var iconDir: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/Icons").standardized
    }

    func testGeneratedDataMatchesSVGFiles() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: iconDir.path).filter { $0.hasSuffix(".svg") }
        XCTAssertEqual(Set(files.map { ($0 as NSString).deletingPathExtension }), Set(IconData.svg.keys),
                       "run scripts/gen-icons.sh after adding or removing an icon")
        for f in files {
            let name = (f as NSString).deletingPathExtension
            let text = try String(contentsOf: iconDir.appendingPathComponent(f), encoding: .utf8)
            XCTAssertEqual(text.replacingOccurrences(of: "\n", with: ""), IconData.svg[name], "\(name) is stale; run scripts/gen-icons.sh")
        }
    }

    func testEveryIconIsVectorAndTemplate() {
        for name in IconData.svg.keys {
            let img = Icon.image(name, size: 20)
            XCTAssertTrue(img.isTemplate, name)
            XCTAssertEqual(img.size, NSSize(width: 20, height: 20), name)
            XCTAssertTrue(img.representations.contains { String(describing: type(of: $0)).contains("SVG") }, "\(name) did not load as SVG")
        }
    }

    func testSpaceIconsExist() {
        for name in SpaceIcon.names { XCTAssertNotNil(IconData.svg[name], name) }
    }
}
