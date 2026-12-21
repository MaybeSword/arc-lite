import XCTest
@testable import ArcLite

final class PrivateBrowsingTests: XCTestCase {
    func testPrivateWindowsSaveNothingToDisk() {
        XCTAssertFalse(PrivateBrowsing.savesZoom(isPrivate: true))
        XCTAssertFalse(PrivateBrowsing.savesPermissions(isPrivate: true))
        XCTAssertFalse(PrivateBrowsing.savesDownloads(isPrivate: true))
        XCTAssertTrue(PrivateBrowsing.savesZoom(isPrivate: false))
        XCTAssertTrue(PrivateBrowsing.savesPermissions(isPrivate: false))
        XCTAssertTrue(PrivateBrowsing.savesDownloads(isPrivate: false))
    }
}
