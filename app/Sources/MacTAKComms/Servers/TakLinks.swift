// TakLinks.swift — the tak:// links opened with the app (G3.2f).
//
// A TAK Portal's enroll and preference links, or the same from a QR code.
// Each is asked about before anything happens, as 5.5 asks (TakLink), one
// at a time in the order they came:
//
//   enroll       "Would you like to perform quick enrollment as … with the
//                server …?"; yes is a quick connect (G3.2e) with the
//                link's token as the password. A failure is shown, and
//                keeps no server.
//   preference   "Would you like to apply the configuration …?"; yes sets
//                the preferences the self details keep (SelfDetails).
//
// Unlike 5.5, which writes any key a preference link names: only the
// preferences macTAK keeps are set, and a link with none of them is
// refused with their names. A link can't reach the rest of the app's
// settings (the server list is among them).

import Combine
import Foundation

@MainActor
public final class TakLinks: ObservableObject {
    public enum Step: Equatable {
        /// 5.5's question about the link, before anything is done.
        case asking(TakLink)
        case enrolling(TakLink.Enrollment)
        /// A link that can't be used, or an enrollment that failed, and why.
        case failed(String)
    }

    /// What to show now; nil when no link is waiting.
    @Published public private(set) var step: Step?
    private var waiting: [Step] = []
    private let connections: ServerConnections
    private let details: SelfDetails
    private let enrollmentPort: Int

    public init(connections: ServerConnections, details: SelfDetails,
                enrollmentPort: Int = CommoClient.enrollmentPort) {
        self.connections = connections
        self.details = details
        self.enrollmentPort = enrollmentPort
    }

    public func open(_ url: URL) {
        waiting.append(Self.firstStep(for: url))
        if step == nil { showNext() }
    }

    /// Yes to the question: does what the link asks.
    public func accept() async {
        guard case let .asking(link) = step else { return }
        switch link {
        case let .enroll(enrollment):
            await enroll(enrollment)
        case let .preferences(preferences):
            details.take(preferences)
            showNext()
        }
    }

    /// No to the question, or OK to a failure.
    public func dismiss() {
        if case .enrolling = step { return }
        showNext()
    }

    private func enroll(_ enrollment: TakLink.Enrollment) async {
        step = .enrolling(enrollment)
        do {
            try await connections.quickConnect(address: enrollment.host, user: enrollment.username,
                                               password: enrollment.token, enrollmentPort: enrollmentPort)
            showNext()
        } catch {
            step = .failed("Couldn't enroll with \(enrollment.host): \(error.displayText)")
        }
    }

    private func showNext() {
        step = waiting.isEmpty ? nil : waiting.removeFirst()
    }

    private static func firstStep(for url: URL) -> Step {
        do {
            let link = try TakLink(url)
            if case let .preferences(preferences) = link, SelfDetails.sort(preferences).kept.isEmpty {
                let names = preferences.map(\.key).joined(separator: ", ")
                return .failed("macTAK doesn't use the preferences this link sets: \(names)")
            }
            return .asking(link)
        } catch {
            return .failed(error.displayText)
        }
    }
}
