import XCTest
import WebKit
@testable import ArcLite

final class PrivateWindowTests: XCTestCase {
    func testPrivateWindowIsCmdShiftN() throws {
        let combo = try XCTUnwrap(KeyCombo.parse("cmd+shift+n").combo)
        XCTAssertEqual(Keybinds.table(from: .defaults)[combo], "new-private-window")
        XCTAssertTrue(Schema.actions.contains("new-private-window"))
        XCTAssertNil(Schema.validateKeybind("cmd+shift+n=new-private-window"))
    }

    func testPrivateSpaceIsItsOwnLockSpace() {
        XCTAssertEqual(PrivateBrowsing.spec.name, "Private")
        XCTAssertEqual(PrivateBrowsing.spec.icon, "lock")
        XCTAssertTrue(SpaceIcon.isIcon("lock"))
        XCTAssertNotNil(IconData.svg["lock"])
        XCTAssertFalse(PrivateBrowsing.spec.dataStoreID == SpaceSpec(name: "Personal", colorHex: nil, icon: "house").dataStoreID)
    }

    /// Nothing a Private window shows is recorded, archived, saved or kept for reopening.
    func testPrivateBrowsingNeverRecordsOrSaves() {
        XCTAssertFalse(PrivateBrowsing.recordsHistory(isPrivate: true))
        XCTAssertFalse(PrivateBrowsing.savesSession(isPrivate: true))
        XCTAssertFalse(PrivateBrowsing.archivesClosedTab(isPrivate: true))
        XCTAssertFalse(PrivateBrowsing.remembersClosedWindow(isPrivate: true))
        // Normal Spaces keep every behavior.
        XCTAssertTrue(PrivateBrowsing.recordsHistory(isPrivate: false))
        XCTAssertTrue(PrivateBrowsing.savesSession(isPrivate: false))
        XCTAssertTrue(PrivateBrowsing.archivesClosedTab(isPrivate: false))
        XCTAssertTrue(PrivateBrowsing.remembersClosedWindow(isPrivate: false))
    }

    func testPrivateSpaceHasOneNonPersistentStore() {
        let space = Space(spec: PrivateBrowsing.spec, isPrivate: true)
        XCTAssertTrue(space.isPrivate)
        let store = space.nonPersistentStore
        XCTAssertNotNil(store)
        XCTAssertEqual(store?.isPersistent, false)
        // Every tab of the window shares the same in-memory store.
        XCTAssertTrue(store === space.nonPersistentStore)
        // Normal Spaces use their persistent per-Space store instead.
        let normal = Space(spec: SpaceSpec(name: "Work", colorHex: nil, icon: "briefcase"))
        XCTAssertFalse(normal.isPrivate)
        XCTAssertNil(normal.nonPersistentStore)
    }
}
