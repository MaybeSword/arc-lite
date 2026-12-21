import WebKit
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

    func testNormalSavesExcludeEarlierPrivateChanges() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("downloads.json")
        let list = DownloadList(file: file)
        let regular = dir.appendingPathComponent("regular")
        let secret = dir.appendingPathComponent("secret")
        list.remember(secret, isPrivate: true)
        list.remember(regular)
        XCTAssertEqual(list.finished, [regular, secret])
        XCTAssertEqual(DownloadList(file: file).finished, [regular])

        let tools = PageToolsState(directory: dir)
        let store = WKWebsiteDataStore.nonPersistent()
        let origin = "https://private.example"
        let url = URL(string: origin)
        tools.sites(store).zoom.set(2, for: url)
        tools.sites(store).permissions.set(true, for: origin, [.notifications])
        tools.saveZoom()
        tools.savePermissions()
        XCTAssertEqual(tools.sites(store).zoom.level(for: url), 2)
        XCTAssertEqual(tools.sites(.nonPersistent()).zoom.level(for: url), 1)
        XCTAssertEqual(JSONFile.load(ZoomMemory.self, from: dir.appendingPathComponent("zoom.json")), ZoomMemory())
        XCTAssertEqual(JSONFile.load(SitePermissions.self, from: dir.appendingPathComponent("site-permissions.json")), SitePermissions())
        tools.resetPermissions()
        XCTAssertNil(tools.sites(store).permissions.decision(for: origin, [.notifications]))
    }
}
