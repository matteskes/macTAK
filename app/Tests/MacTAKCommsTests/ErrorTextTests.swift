// An error shown to a person: macTAK's own errors by their description,
// a Foundation or Security error (an NSError) by its localized text, never
// by the NSError dump.

import Foundation
import XCTest
@testable import MacTAKComms

final class ErrorTextTests: XCTestCase {
    func testOwnErrorsShowTheirDescription() {
        XCTAssertEqual(TakLinkError("the preference link sets no preferences").displayText,
                       "the preference link sets no preferences")
    }

    func testAnNSErrorShowsItsLocalizedText() {
        let error = URLError(.notConnectedToInternet) as Error as NSError
        XCTAssertEqual(error.displayText, error.localizedDescription)
        XCTAssertFalse(error.displayText.contains("Code="), "not the NSError dump")
    }
}
