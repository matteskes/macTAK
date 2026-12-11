// TimeFormats.swift — date formats the app's lists share.

import Foundation

enum TimeFormats {
    /// TIME_FORMAT_FULL: "dd MMM yyyy HH:mm:ss", UTC.
    static let full: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd MMM yyyy HH:mm:ss"
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()
}