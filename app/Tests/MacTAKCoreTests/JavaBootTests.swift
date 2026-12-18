// JavaBoot.javaHome (#388), in order: $MACTAK_JAVA_HOME (the development
// override), the app's own bundled runtime when running from an .app, else
// $JAVA_HOME then java_home. Only an arm64 JDK of the asked-for version
// counts, by its release file; a version that isn't installed is NoJDK (only
// from the last step), not a raw error and not the default JDK (java_home's
// fallback).
//
// The fake homes use JDK "98", which no machine has, so java_home -F
// fails for it and only $JAVA_HOME or the override can answer. Every call
// passes environment: [:] and appBundle: nil (or a fake app) so a
// developer's MACTAK_JAVA_HOME or the test host can't change the result.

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

    /// A directory whose release file says this version and arch; set as
    /// $JAVA_HOME unless setJavaHome is false (then only the caller's
    /// environment refers to it).
    private func fakeJavaHome(version: String, arch: String, setJavaHome: Bool = true) throws -> String {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("jdk-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fakes.append(dir)
        let release = "IMPLEMENTOR=\"Test\"\nJAVA_VERSION=\"\(version)\"\nOS_ARCH=\"\(arch)\"\n"
        try release.write(to: dir.appendingPathComponent("release"), atomically: true, encoding: .utf8)
        if setJavaHome { setenv("JAVA_HOME", dir.path, 1) }
        return dir.path
    }

    /// A fake .app directory; with withRuntime it carries the bundled runtime
    /// (Contents/runtime/Contents/Home, a JDK 21 arm64 by its release file).
    private func fakeApp(withRuntime: Bool) throws -> URL {
        let app = FileManager.default.temporaryDirectory.appendingPathComponent("X-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        fakes.append(app)
        if withRuntime {
            let home = app.appendingPathComponent(JavaBoot.bundledRuntime)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let release = "IMPLEMENTOR=\"Test\"\nJAVA_VERSION=\"21.0.13.1\"\nOS_ARCH=\"aarch64\"\n"
            try release.write(to: home.appendingPathComponent("release"), atomically: true, encoding: .utf8)
        }
        return app
    }

    private func assertNoJDK(_ major: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try JavaBoot.javaHome(major: major, environment: [:], appBundle: nil),
                             file: file, line: line) { error in
            guard let noJDK = error as? JavaBoot.NoJDK else { return XCTFail("\(error)", file: file, line: line) }
            XCTAssertEqual(noJDK.major, major, file: file, line: line)
        }
    }

    func testJavaHomeOfThatVersionIsTaken() throws {
        let home = try fakeJavaHome(version: "98.0.1", arch: "aarch64")
        XCTAssertEqual(try JavaBoot.javaHome(major: "98", environment: [:], appBundle: nil), home)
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
        let found = try? JavaBoot.javaHome(major: "21", environment: [:], appBundle: nil)
        XCTAssertNotEqual(found, home)
    }

    func testAMissingVersionIsNoJDK() {
        unsetenv("JAVA_HOME")
        assertNoJDK("98")
    }

    func testABadMajorIsNotNoJDK() {
        XCTAssertThrowsError(try JavaBoot.javaHome(major: "21; true", environment: [:], appBundle: nil)) { error in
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
        XCTAssertEqual(try JavaBoot.javaHome(environment: [:], appBundle: nil), expected)
    }

    /// $MACTAK_JAVA_HOME is taken as-is when its release file matches.
    func testOverrideIsTaken() throws {
        let home = try fakeJavaHome(version: "98.0.1", arch: "aarch64", setJavaHome: false)
        let found = try JavaBoot.javaHome(major: "98", environment: ["MACTAK_JAVA_HOME": home], appBundle: nil)
        XCTAssertEqual(found, home)
    }

    /// A wrong override is an error, not NoJDK — NoJDK would tell the user to
    /// install a JDK, but they overrode one.
    func testABadOverrideIsAnErrorNotNoJDK() throws {
        let home = try fakeJavaHome(version: "98.0.1", arch: "x86_64", setJavaHome: false)
        XCTAssertThrowsError(
            try JavaBoot.javaHome(major: "98", environment: ["MACTAK_JAVA_HOME": home], appBundle: nil)
        ) { error in
            XCTAssertFalse(error is JavaBoot.NoJDK, "\(error)")
        }
    }

    /// Inside an .app the bundled runtime is taken; $JAVA_HOME is ignored.
    func testTheAppsRuntimeIsTaken() throws {
        let app = try fakeApp(withRuntime: true)
        _ = try fakeJavaHome(version: "21.0.1", arch: "aarch64")
        let found = try JavaBoot.javaHome(major: "21", environment: [:], appBundle: app)
        XCTAssertEqual(found, app.appendingPathComponent(JavaBoot.bundledRuntime).path)
    }

    /// An .app without its runtime is an error, not NoJDK — the runtime ships
    /// with the app, so its absence means a damaged install.
    func testAnAppWithoutItsRuntimeIsAnErrorNotNoJDK() throws {
        let app = try fakeApp(withRuntime: false)
        XCTAssertThrowsError(
            try JavaBoot.javaHome(major: "21", environment: [:], appBundle: app)
        ) { error in
            XCTAssertFalse(error is JavaBoot.NoJDK, "\(error)")
            XCTAssertTrue("\(error)".contains("missing or damaged"), "\(error)")
        }
    }

    /// The override beats the app's own runtime.
    func testTheOverrideBeatsTheApp() throws {
        let app = try fakeApp(withRuntime: true)
        let home = try fakeJavaHome(version: "21.0.1", arch: "aarch64", setJavaHome: false)
        let found = try JavaBoot.javaHome(major: "21", environment: ["MACTAK_JAVA_HOME": home], appBundle: app)
        XCTAssertEqual(found, home)
    }
}