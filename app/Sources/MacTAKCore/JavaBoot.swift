// JavaBoot.swift — start the in-process JVM (host model A, dev/g2/NOTES.md §M3).
//
// CJavaBoot does the C-shaped part: find an arm64 JDK 21 ($JAVA_HOME when its
// release file says so, else /usr/libexec/java_home -F -v 21 -a arm64), dlopen
// libjli under it, and call JNI_CreateJavaVM. Call once per process, on the
// main thread: a process gets one JVM, and the JNIEnv it returns belongs to
// the calling thread.

import CJavaBoot
import Darwin

public enum JavaBoot {
    /// The Java macTAK runs on: JDK 21 for Apple silicon, which the user
    /// installs (#388).
    public static let requiredMajor = "21"

    /// No arm64 JDK `major` is installed (or JAVA_HOME names another one).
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

    /// The home of the arm64 JDK `major`; throws NoJDK when there is none.
    public static func javaHome(major: String = requiredMajor) throws -> String {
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
