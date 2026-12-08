// TakLinkSheet.swift — the question a tak:// link asks, over the map (G3.2f).
//
// 5.5's two dialogs, in its words (strings.xml: enroll_client_message,
// quick_enrollment_question, preferences, apply_config_question), then the
// enrollment's progress and what went wrong. The work happens in TakLinks
// (MacTAKComms), which the tests drive.
//
// Unlike 5.5, the preference question lists what the link sets, and names
// the preferences macTAK doesn't use: nothing is applied unseen.

import MacTAKComms
import SwiftUI

struct TakLinkDialogs: ViewModifier {
    @ObservedObject var links: TakLinks

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { links.step != nil }, set: { if !$0 { links.dismiss() } })) {
            TakLinkSheet(links: links)
        }
    }
}

private struct TakLinkSheet: View {
    @ObservedObject var links: TakLinks

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch links.step {
            case let .asking(.enroll(enrollment)):
                Text("Registering device with TAK Server").font(.headline)
                Text("Would you like to perform quick enrollment as '\(enrollment.username)' with the server "
                     + "'\(enrollment.host)'? Please make sure you trust this server before connecting.")
                question
            case let .asking(.preferences(preferences)):
                Text("Preferences").font(.headline)
                Text("Would you like to apply the configuration from an external source?")
                PreferenceList(preferences: preferences)
                question
            case let .enrolling(enrollment):
                Text("Registering device with TAK Server").font(.headline)
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Enrolling as '\(enrollment.username)' with \(enrollment.host)…")
                }
            case let .failed(why):
                Text("TAK Link").font(.headline)
                Text(why).textSelection(.enabled)
                HStack {
                    Spacer()
                    Button("OK") { links.dismiss() }.keyboardShortcut(.defaultAction)
                }
            case nil:
                EmptyView()
            }
        }
        .padding()
        .frame(width: 440)
        .interactiveDismissDisabled()
    }

    private var question: some View {
        HStack {
            Spacer()
            Button("No", role: .cancel) { links.dismiss() }
            Button("Yes") { Task { await links.accept() } }.keyboardShortcut(.defaultAction)
        }
    }
}

/// What a preference link sets, and what of it macTAK doesn't use.
private struct PreferenceList: View {
    let preferences: [TakLink.Preference]

    var body: some View {
        let (kept, unused) = SelfDetails.sort(preferences)
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            ForEach(kept.indices, id: \.self) { index in
                GridRow {
                    Text(kept[index].key).foregroundStyle(.secondary)
                    Text(kept[index].value.text)
                }
            }
        }
        .font(.callout)
        if !unused.isEmpty {
            Text("macTAK doesn't use: " + unused.map(\.key).joined(separator: ", "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
