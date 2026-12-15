// JavaBoot.javaHome (#388): only an arm64 JDK of the asked-for version
// counts, by its release file; a version that isn't installed is NoJDK,
// not a raw error and not the default JDK (java_home's fallback).
//
// The fake homes use JDK "98", which no machine has, so java_home -F
// fails for it and only $JAVA_HOME can answer.

import Foundation
import XCTest
@testable import MacTAKCore

final class JavaBootTests: XCTestCase {
    private var savedJavaHome: String?
    private var fakes: [URL] = []

    override func setUp() {
        savedJavaHome = ProcessInfo.processInfo.environment["JAVA_HOME"]
    }

    override func tearDown() {
        if let saved = savedJavaHome { setenv("JAVA_HOME", saved, 1) } else { unsetenv("JAVA_HOME") }
        fakes.forEach { try? FileManager.default.removeItem(at: $0) }
    }

    /// A directory whose release file says this version and arch, set as $JAVA_HOME.
    private func fakeJavaHome(version: String, arch: String) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("jdk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fakes.append(dir)
        let release = "IMPLEMENTOR=\"Test\"\nJAVA_VERSION=\"\(version)\"\nOS_ARCH=\"\(arch)\"\n"
        try release.write(to: dir.appendingPathComponent("release"), atomically: true, encoding: .utf8)
        setenv("JAVA_HOME", dir.path, 1)
        return dir.path
    }

    private func assertNoJDK(_ major: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try JavaBoot.javaHome(major: major), file: file, line: line) { error in
            guard let noJDK = error as? JavaBoot.NoJDK else { return XCTFail("\(error)", file: file, line: line) }
            XCTAssertEqual(noJDK.major, major, file: file, line: line)
        }
    }

    func testJavaHomeOfThatVersionIsTaken() throws {
        let home = try fakeJavaHome(version: "98.0.1", arch: "aarch64")
        XCTAssertEqual(try JavaBoot.javaHome(major: "98"), home)
    }

    func testJavaHomeOfAnIntelJDKIsNot() throws {
        _ = try fakeJavaHome(version: "98.0.1", arch: "x86_64")
        assertNoJDK("98")
    }

    func testJavaHomeOfALongerVersionIsNot() throws {
        _ = try fakeJavaHome(version: "980.1", arch: "aarch64")
        assertNoJDK("98")
    }

    func testJavaHomeOfAnotherVersionIsPassedOver() throws {
        let home = try fakeJavaHome(version: "98.0.1", arch: "aarch64")
        let found = try? JavaBoot.javaHome(major: "21")
        XCTAssertNotEqual(found, home)
    }

    func testAMissingVersionIsNoJDK() {
        unsetenv("JAVA_HOME")
        assertNoJDK("98")
    }

    func testABadMajorIsNotNoJDK() {
        XCTAssertThrowsError(try JavaBoot.javaHome(major: "21; true")) { error in
            XCTAssertFalse(error is JavaBoot.NoJDK, "\(error)")
        }
    }

    /// With no $JAVA_HOME, the JDK 21 is java_home's arm64 one.
    func testJDK21IsJavaHomesArm64One() throws {
        unsetenv("JAVA_HOME")
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/libexec/java_home")
        tool.arguments = ["-F", "-v", "21", "-a", "arm64"]
        let out = Pipe()
        tool.standardOutput = out
        tool.standardError = FileHandle.nullDevice
        try tool.run()
        tool.waitUntilExit()
        guard tool.terminationStatus == 0 else { throw XCTSkip("no arm64 JDK 21 known to java_home") }
        let expected = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertEqual(try JavaBoot.javaHome(), expected)
    }
}
