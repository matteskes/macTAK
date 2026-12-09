// G3.2f: a tak:// link reads as ATAK 5.5's receivers read it (CotMapComponent
// for enroll, PreferenceControl for preference): a TAK Portal's two links,
// the preference types as Parsers takes their values, and the query as
// Android's Uri decodes it. A link macTAK can't use is refused with a
// reason, and no reason or description holds the token.

import Foundation
import XCTest
@testable import MacTAKComms

final class TakLinkTests: XCTestCase {
    private static let token = "Zx81tokenTOKEN42"

    func testAnEnrollLinkReadsAsATAKReadsIt() throws {
        let link = try TakLink(Self.url("tak://com.atakmap.app/enroll?host=tak.example.org"
                                        + "&username=eric-desktop&token=\(Self.token)"))
        XCTAssertEqual(link, .enroll(TakLink.Enrollment(host: "tak.example.org", username: "eric-desktop",
                                                        token: Self.token)))
    }

    func testATAKPortalsPreferenceLinkReadsAsATAKReadsIt() throws {
        let link = try TakLink(Self.url(
            "tak://com.atakmap.app/preference?key1=locationCallsign&type1=string&value1=MUEHL-desktop"
            + "&key2=locationTeam&type2=string&value2=Green"
            + "&key3=atakRoleType&type3=string&value3=Team%20Member"
            + "&key4=appMgmtEnableUpdateServer&type4=boolean&value4=true"
            + "&key5=atakUpdateServerUrl&type5=string&value5=https%3A%2F%2Ftak.example.org%3A8443%2Fupdate"
            + "&key6=repoStartupSync&type6=boolean&value6=true"))
        XCTAssertEqual(link, .preferences([
            TakLink.Preference(key: "locationCallsign", value: .string("MUEHL-desktop")),
            TakLink.Preference(key: "locationTeam", value: .string("Green")),
            TakLink.Preference(key: "atakRoleType", value: .string("Team Member")),
            TakLink.Preference(key: "appMgmtEnableUpdateServer", value: .boolean(true)),
            TakLink.Preference(key: "atakUpdateServerUrl", value: .string("https://tak.example.org:8443/update")),
            TakLink.Preference(key: "repoStartupSync", value: .boolean(true)),
        ]))
    }

    func testPreferenceTypesAndValuesReadAsATAKReadsThem() throws {
        let cases: [(query: String, expected: [TakLink.Preference], why: String)] = [
            ("keyA=role&valueA=Team+Lead", [.init(key: "role", value: .string("Team Lead"))],
             "no type is a string; a + is a space"),
            ("key1=on&type1=BOOLEAN&value1=%20TRUE%20", [.init(key: "on", value: .boolean(true))],
             "the type in any case; the value trimmed"),
            ("key1=on&type1=boolean&value1=yes", [.init(key: "on", value: .boolean(false))],
             "only true is true"),
            ("key1=n&type1=integer&value1=-12", [.init(key: "n", value: .integer(-12))], "an integer"),
            ("key1=n&type1=integer&value1=3000000000", [.init(key: "n", value: .integer(0))],
             "past an int is 0"),
            ("key1=n&type1=long&value1=3000000000", [.init(key: "n", value: .long(3_000_000_000))], "a long"),
            ("key1=n&type1=long&value1=soon", [.init(key: "n", value: .long(0))], "not a number is 0"),
            ("key1=a&value1=x&key2=f&type2=float&value2=1.5&key3=c&type3=string",
             [.init(key: "a", value: .string("x"))], "another type sets nothing; nor does a key with no value"),
            ("key1=a&value1=first&value1=second", [.init(key: "a", value: .string("first"))],
             "the first value under a name"),
            ("key1=&value1=x", [.init(key: "", value: .string("x"))], "an empty key is still a key, as in 5.5"),
        ]
        for (query, expected, why) in cases {
            let link = try TakLink(Self.url("tak://com.atakmap.app/preference?" + query))
            XCTAssertEqual(link, .preferences(expected), why)
        }
        XCTAssertEqual(TakLink.Value.boolean(true).text, "true")
        XCTAssertEqual(TakLink.Value.long(3_000_000_000).text, "3000000000")
    }

    func testALinkMacTAKCantUseIsRefusedWithItsReason() throws {
        let refused: [(link: String, why: String)] = [
            ("https://com.atakmap.app/enroll?host=h&username=u&token=\(Self.token)", "not a tak:// link"),
            ("tak://com.atakmap.app/import?url=https%3A%2F%2Ftak.example.org%2Fa.zip",
             "macTAK doesn't open tak://com.atakmap.app/import links"),
            ("tak://com.atakmap.app/enroll?host=h&token=\(Self.token)", "the enrollment link has no username"),
            ("tak://com.atakmap.app/enroll?username=&token=\(Self.token)",
             "the enrollment link has no host, username"),
            ("tak://com.atakmap.app/preference?key1=a&type1=float&value1=1",
             "the preference link sets no preferences"),
        ]
        for (link, why) in refused {
            XCTAssertThrowsError(try TakLink(Self.url(link)), link) { XCTAssertEqual("\($0)", why) }
        }
    }

    func testNoDescriptionHoldsTheToken() {
        let enrollment = TakLink.Enrollment(host: "tak.example.org", username: "eric", token: Self.token)
        XCTAssertEqual("\(enrollment)", "enroll as eric with tak.example.org (token set)")
        XCTAssertFalse("\(TakLink.enroll(enrollment))".contains(Self.token))
        XCTAssertFalse(String(reflecting: TakLink.enroll(enrollment)).contains(Self.token))
    }

    private static func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text), text) }
}
