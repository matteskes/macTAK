// NotificationIds.swift — the ids ATAK 5.5 posts its notifications under,
// from com.atakmap.android.util: NotificationUtil.reserveNotifyId, one
// counter for the whole run, and NotificationIdRecycler, a few ids used in
// turn so a burst of notices doesn't pile up. The ids are the notices'
// identifiers (ImportNotifier.post), as text; one posted again under the
// same id replaces the one shown.

import Foundation

/// NotificationUtil's id counter.
public enum NotificationUtil {
    /// DEFAULT_NOTIFY_ID: the first id reserved.
    static let defaultNotifyId = 1338
    private static let counter = NotificationIdCounter(first: defaultNotifyId)

    /// reserveNotifyId: an id no other notice has in this run of the app.
    public static func reserveNotifyId() -> String {
        String(counter.next())
    }
}

/// NotificationIdRecycler: `max` ids from `baseId` on, used in turn.
public final class NotificationIdRecycler: @unchecked Sendable {
    private let baseId: Int
    private let maxNotifications: Int
    private var curId: Int
    private let lock = NSLock()

    public init(baseId: Int, max: Int) {
        self.baseId = baseId
        curId = baseId
        maxNotifications = max
    }

    /// getNotificationId: the next id, back to `baseId` after the last.
    public func getNotificationId() -> String {
        lock.lock()
        defer { lock.unlock() }
        curId += 1
        if curId >= baseId + maxNotifications { curId = baseId }
        return String(curId)
    }
}

/// A counter several threads can draw from (5.5's synchronized method).
private final class NotificationIdCounter: @unchecked Sendable {
    private var current: Int
    private let lock = NSLock()

    init(first: Int) { current = first }

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        defer { current += 1 }
        return current
    }
}
