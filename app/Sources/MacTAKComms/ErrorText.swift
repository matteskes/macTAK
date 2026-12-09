// ErrorText.swift — an error as text to show a person.
//
// macTAK's own errors describe themselves (CustomStringConvertible), so
// "\(error)" reads well. An error from Foundation or Security is an
// NSError, whose description is a dump of its domain, code and userInfo:
// for one of those, its localized text is shown instead.

import Foundation

public extension Error {
    var displayText: String {
        Swift.type(of: self) is NSError.Type ? localizedDescription : String(describing: self)
    }
}
