// JDKMissingView.swift — shown instead of the map when no JDK 21 for Apple
// silicon is installed (#388): macTAK doesn't ship a Java runtime.

import AppKit
import SwiftUI

struct JDKMissingView: View {
    static let temurin = URL(string: "https://adoptium.net/temurin/releases/?os=mac&arch=aarch64&package=jdk&version=21")!
    static let zulu = URL(string: "https://www.azul.com/downloads/?version=java-21-lts&os=macos&architecture=arm-64-bit&package=jdk")!

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("macTAK needs Java 21").font(.title2.bold())
            Text("macTAK's map runs on Java: a JDK 21 for Apple silicon, which this Mac doesn't have. Install one, then quit and reopen macTAK.")
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 16) {
                Link("Eclipse Temurin 21", destination: Self.temurin)
                Link("Azul Zulu 21", destination: Self.zulu)
            }
            Text("Choose the macOS, ARM 64-bit (aarch64) installer.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Quit macTAK") { NSApp.terminate(nil) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        // A fixed width, not maxWidth: the split view sizes its detail at
        // width 0 too, where the wrapped text above (fixedSize vertically)
        // asked for ~1800 pt and the window grew past the screen, pushing
        // this panel off it (#386 PR g, seen on a 1440x900 display).
        .frame(width: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}