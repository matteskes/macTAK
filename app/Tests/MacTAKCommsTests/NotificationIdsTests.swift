// 5.5's notification ids: NotificationUtil.reserveNotifyId, one counter for
// the run, and NotificationIdRecycler, a few ids in turn.

import Foundation
import XCTest
@testable import MacTAKComms

final class NotificationIdsTests: XCTestCase {
    func testReservedIdsAreNeverHandedOutTwiceAcrossThreads() {
        let lock = NSLock()
        var ids: [String] = []
        DispatchQueue.concurrentPerform(iterations: 200) { _ in
            let id = NotificationUtil.reserveNotifyId()
            lock.lock()
            ids.append(id)
            lock.unlock()
        }
        XCTAssertEqual(Set(ids).count, 200)
        XCTAssertTrue(ids.allSatisfy { (Int($0) ?? 0) >= NotificationUtil.defaultNotifyId })
    }

    // getNotificationId bumps first, so the base comes round only after the last
    func testTheRecyclerUsesItsIdsInTurn() {
        let recycler = NotificationIdRecycler(baseId: 85000, max: 4)
        let ids = (0..<6).map { _ in recycler.getNotificationId() }
        XCTAssertEqual(ids, ["85001", "85002", "85003", "85000", "85001", "85002"])
    }

    func testSpatialDbErrorNoticesStayInTheirFourIds() {
        let ids = Set((0..<10).map { _ in SpatialDbContentSource.getNotificationId() })
        XCTAssertEqual(ids, ["85000", "85001", "85002", "85003"])
    }
}
