// AndroidColorTests.swift — AndroidColor.parseColor reads colour strings as
// android.graphics.Color.parseColor does: its 23 names in any case, #RRGGBB
// and #AARRGGBB, and nothing else.

import XCTest
@testable import MacTAKCot

final class AndroidColorTests: XCTestCase {
    func testEveryAndroidNameInAnyCase() {
        XCTAssertEqual(AndroidColor.names.count, 23)
        for (name, argb) in AndroidColor.names {
            XCTAssertEqual(AndroidColor.parseColor(name), argb, name)
            XCTAssertEqual(AndroidColor.parseColor(name.uppercased()), argb, name)
        }
        XCTAssertEqual(AndroidColor.parseColor("Maroon"), 0xFF80_0000)
        XCTAssertEqual(AndroidColor.parseColor("LightGrey"), 0xFFCC_CCCC)
    }

    func testSixDigitHexIsOpaque() {
        XCTAssertEqual(AndroidColor.parseColor("#123456"), 0xFF12_3456)
        XCTAssertEqual(AndroidColor.parseColor("#abcdef"), 0xFFAB_CDEF)
    }

    func testEightDigitHexKeepsItsAlpha() {
        XCTAssertEqual(AndroidColor.parseColor("#80123456"), 0x8012_3456)
        XCTAssertEqual(AndroidColor.parseColor("#00000000"), 0)
    }

    func testWhatAndroidRejectsIsNil() {
        for bad in ["", "#", "#12345", "#1234567", "#1234567890", "#GGGGGG", "no such colour", "123456"] {
            XCTAssertNil(AndroidColor.parseColor(bad), bad)
        }
    }

    /// Long.parseLong takes a sign, and the (int) cast keeps the low 32 bits.
    func testASignedHexReadsAsAndroidsLong() {
        XCTAssertEqual(AndroidColor.parseColor("#-00001"), 0xFFFF_FFFF)
        XCTAssertEqual(AndroidColor.parseColor("#+12345"), 0xFF01_2345)
    }
}
