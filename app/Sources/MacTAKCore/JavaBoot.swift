// JavaBoot.swift — start the in-process JVM (host model A, dev/g2/NOTES.md §M3).
//
// The app starts the Java runtime it ships (MacTAK.app/Contents/runtime/
// Contents/Home, #388); $MACTAK_JAVA_HOME overrides that for development.
// Outside an app bundle (swift run, tests, mactak-shell) the old lookup
// stays: $JAVA_HOME when its release file says so, else
// /usr/libexec/java_home -F -v 21 -a arm64. CJavaBoot does the C-shaped
// part: dlopen libjli under the home and call JNI_CreateJavaVM. Call once
// per process, on the main thread: a process gets one JVM, and the JNIEnv
// it returns belongs to the calling thread.

import CJavaBoot
import Darwin
import Foundation

public enum JavaBoot {
    /// The Java macTAK runs on: JDK 21 for Apple silicon, which the app ships
    /// at `bundledRuntime` (#388); $MACTAK_JAVA_HOME overrides that for
    /// development; outside an app bundle, $JAVA_HOME when its release file
    /// says so, else /usr/libexec/java_home.
    public static let requiredMajor = "21"

    /// The Java runtime the app ships: a JDK home under MacTAK.app/Contents/
    /// runtime, with a release file and lib/libjli.dylib (#388).
    public static let bundledRuntime = "Contents/runtime/Contents/Home"

    /// The .app this process runs from, or nil (swift run, tests, mactak-shell).
    public static func appBundleURL() -> URL? {
        let url = Bundle.main.bundleURL
        return url.pathExtension == "app" ? url : nil
    }

    /// No arm64 JDK `major` was found by the old lookup ($JAVA_HOME, then
    /// java_home) — only thrown outside an app bundle.
    public struct NoJDK: Error, CustomStringConvertible {
        public let major: String
        public let detail: String
        public var description: String { detail }
    }

    public struct Started {
        /// The libjli that loaded.
        public let libjli: String
        public let jni: JNI
    }

    /// The home of the arm64 JDK `major`, in order: $MACTAK_JAVA_HOME when
    /// non-empty (the development override); the app's own runtime when
    /// running from an .app bundle ($JAVA_HOME is ignored there); else the
    /// old lookup, which throws NoJDK when no such JDK is installed. A home
    /// that isn't an arm64 JDK `major` throws JNIError, not NoJDK.
    public static func javaHome(major: String = requiredMajor,
                                environment: [String: String] = ProcessInfo.processInfo.environment,
                                appBundle: URL? = appBundleURL()) throws -> String {
        guard !major.isEmpty, major.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else {
            throw JNIError("bad JDK major version")
        }
        if let override = environment["MACTAK_JAVA_HOME"], !override.isEmpty {
            guard mactak_jdk_matches(override, major) == 1 else {
                throw JNIError("MACTAK_JAVA_HOME (\(override)) is not an arm64 JDK \(major)")
            }
            return override
        }
        if let appBundle {
            let home = appBundle.appendingPathComponent(bundledRuntime).path
            guard mactak_jdk_matches(home, major) == 1 else {
                throw JNIError("the app's Java runtime is missing or damaged: \(home)")
            }
            return home
        }
        var err = [CChar](repeating: 0, count: 1024)
        var missing: Int32 = 0
        guard let home = mactak_java_home(major, &missing, &err, err.count) else {
            let detail = String(cString: err)
            if missing == 1 { throw NoJDK(major: major, detail: detail) }
            throw JNIError(detail)
        }
        return String(cString: home)
    }

    /// Create the JVM with `-Djava.class.path=classpath` plus `options`.
    public static func start(classpath: String, options: [String]) throws -> Started {
        let home = try javaHome()
        var err = [CChar](repeating: 0, count: 1024)
        guard let libjli = mactak_find_libjli(home, &err, err.count) else {
            throw JNIError(String(cString: err))
        }
        let all = ["-Djava.class.path=\(classpath)"] + options
        var cOptions: [UnsafeMutablePointer<CChar>?] = all.map { strdup($0) }
        defer { cOptions.forEach { free($0) } }
        let rc = cOptions.withUnsafeMutableBufferPointer { p in
            mactak_create_jvm(p.baseAddress, Int32(p.count), &err, err.count)
        }
        guard rc == 0 else {
            throw JNIError("creating the JVM failed (\(rc)): \(String(cString: err))")
        }
        guard let env = mactak_env() else { throw JNIError("no JNIEnv after JNI_CreateJavaVM") }
        return Started(libjli: String(cString: libjli), jni: JNI(env: env))
    }
}
