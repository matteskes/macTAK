// MagneticModelFileTests.swift — issue #352: the WMM coefficient readers
// refuse a malformed file instead of writing past their arrays, reading a
// name past its 32 bytes, or looping forever. Only the bundled, signed
// wmm_cof is ever read, so these pin the hardening of the vendored parser.
//
// Each refused case crashed, hung or corrupted the heap under the parser as
// vendored from the engine (the NOTES entry has the A/B run).

import Foundation
import XCTest
@testable import MacTAKCot

final class MagneticModelFileTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wmm-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private func file(_ name: String, _ lines: [String]) throws -> URL {
        let url = dir.appendingPathComponent(name)
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func refuses(_ name: String, _ lines: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let url = try self.file(name, lines)
        XCTAssertThrowsError(try MagneticModel(contentsOf: url), "\(name) was read", file: file, line: line)
    }

    private static let header = "    2025.0           WMMHR-2025       11/13/2024"
    private static let end = String(repeating: "9", count: 48)
    private static let degreeOne = [
        "    1    0 -29351.7976      0.0000     11.9581      0.0000",
        "    1    1  -1410.7694   4545.3934      9.7476    -21.4933",
    ]

    private static let utcNoon: Date = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 12))!
    }()

    // The degree-one file the refused cases are cut from reads.
    func testADegreeOneFileReads() throws {
        let model = try MagneticModel(contentsOf: file("ok.cof", [Self.header] + Self.degreeOne + [Self.end]))
        XCTAssertNotNil(model.declination(lat: 40, lon: -105, at: Self.utcNoon, timeZone: TimeZone(identifier: "UTC")!))
    }

    // ModelName is 32 bytes; a longer name is cut, not copied over the
    // coefficient pointers after it. (The reader takes 79 characters a line.)
    func testALongModelNameIsCut() throws {
        let long = "    2025.0           " + String(repeating: "W", count: 50)
        let model = try MagneticModel(contentsOf: file("name.cof", [long] + Self.degreeOne + [Self.end]))
        XCTAssertNotNil(model.declination(lat: 40, lon: -105, at: Self.utcNoon, timeZone: TimeZone(identifier: "UTC")!))
    }

    func testAnEmptyFileIsRefused() throws {
        try refuses("empty.cof", [])
    }

    // The coefficient loop never ended without its 9999 line.
    func testAFileWithoutItsEndLineIsRefused() throws {
        try refuses("noend.cof", [Self.header] + Self.degreeOne)
    }

    // A line that isn't six numbers ended the degree scan early, so the
    // arrays were sized for degree 1 and degree 50 was written past them.
    func testALineThatIsNotSixNumbersIsRefused() throws {
        try refuses("garbage.cof", [Self.header] + Self.degreeOne + [
            "not a coefficient line",
            "   50    0      1.0000      0.0000      0.0000      0.0000",
            Self.end,
        ])
    }

    func testANegativeOrderIsRefused() throws {
        try refuses("negative.cof", [Self.header] + Self.degreeOne + [
            "    1   -2      1.0000      0.0000      0.0000      0.0000",
            Self.end,
        ])
    }

    func testADegreePastTheCapIsRefused() throws {
        try refuses("deep.cof", [Self.header] + Self.degreeOne + [
            "  201    0      1.0000      0.0000      0.0000      0.0000",
            Self.end,
        ])
    }

    // SHDF, the reader for a file whose first line starts with %.
    private static func shdf(name: String = "TEST", degree: String = "1", secVar: String = "1",
                             coefficients: [String] = ["I,1,0,-29351.8,,11.96,", "I,1,1,-1410.8,4545.4,9.75,-21.49"]) -> [String] {
        ["%SHDF 16695 Definitive Geomagnetic Reference Field Model Coefficient File",
         "%ModelName: \(name)",
         "%ModelStartYear: 2025",
         "%ModelEndYear: 2030",
         "%Epoch: 2025",
         "%IntStaticDeg: \(degree)",
         "%IntSecVarDeg: \(secVar)",
         "%ExtStaticDeg: 0",
         "%ExtSecVarDeg: 0"] + coefficients
    }

    func testAnSHDFFileReads() throws {
        let model = try MagneticModel(contentsOf: file("ok.shdf", Self.shdf()))
        XCTAssertNotNil(model.declination(lat: 40, lon: -105, at: Self.utcNoon, timeZone: TimeZone(identifier: "UTC")!))
    }

    func testAnSHDFLongModelNameIsCut() throws {
        let model = try MagneticModel(contentsOf: file("name.shdf", Self.shdf(name: String(repeating: "W", count: 200))))
        XCTAssertNotNil(model.declination(lat: 40, lon: -105, at: Self.utcNoon, timeZone: TimeZone(identifier: "UTC")!))
    }

    func testAnSHDFDegreePastItsHeaderIsRefused() throws {
        try refuses("deep.shdf", Self.shdf(coefficients: ["I,1,0,-29351.8,,11.96,", "I,50,0,1.0,,0.0,"]))
    }

    func testAnSHDFDegreePastTheCapIsRefused() throws {
        try refuses("cap.shdf", Self.shdf(degree: "100000"))
    }

    func testAnSHDFSecularDegreePastTheStaticDegreeIsRefused() throws {
        try refuses("secvar.shdf", Self.shdf(secVar: "50"))
    }

    func testAnSHDFShortCoefficientLineIsRefused() throws {
        try refuses("short.shdf", Self.shdf(coefficients: ["I,1,0,-29351.8,,11.96,", "I,1,1,-1410.8"]))
    }
}
