// TestHTTPServer.swift — a plain HTTP/1.1 server on 127.0.0.1 for the
// remote-import tests (G4.1d): each path answers with a fixed reply, and
// every request is recorded. One request per connection.

import Foundation
import Network

final class TestHTTPServer: @unchecked Sendable {
    struct Reply {
        var status = 200
        var contentType: String?
        var body = Data()
        /// When set, a request without exactly this Authorization gets 401.
        var authorization: String?
        /// When set, the reply carries this Location header.
        var location: String?
    }

    private let listener: NWListener
    private let queue = DispatchQueue(label: "test-http")
    private let lock = NSLock()
    private var routes: [String: Reply] = [:]
    private var log: [(path: String, authorization: String?)] = []
    private(set) var port: UInt16 = 0

    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
        }
        listener.newConnectionHandler = { [weak self] c in self?.serve(c) }
        listener.start(queue: queue)
        _ = ready.wait(timeout: .now() + 5)
        port = listener.port?.rawValue ?? 0
    }

    deinit { listener.cancel() }

    func url(_ path: String) -> String { "http://127.0.0.1:\(port)\(path)" }

    func route(_ path: String, _ reply: Reply) {
        lock.lock()
        routes[path] = reply
        lock.unlock()
    }

    /// The paths asked for, in order.
    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return log.map(\.path)
    }

    var authorizations: [String?] {
        lock.lock()
        defer { lock.unlock() }
        return log.map(\.authorization)
    }

    func count(_ path: String) -> Int { requests.filter { $0 == path }.count }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.answer(c, String(decoding: buffer[..<end.lowerBound], as: UTF8.self))
            } else if done || error != nil {
                c.cancel()
            } else {
                self.read(c, buffer)
            }
        }
    }

    private func answer(_ c: NWConnection, _ head: String) {
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        let path = parts.count > 1 ? String(parts[1]) : "/"
        let auth = lines.dropFirst().first { $0.lowercased().hasPrefix("authorization:") }
            .map { String($0.dropFirst("authorization:".count)).trimmingCharacters(in: .whitespaces) }
        lock.lock()
        log.append((path, auth))
        var reply = routes[path] ?? Reply(status: 404, contentType: "text/plain", body: Data("not found".utf8))
        lock.unlock()
        if let need = reply.authorization, auth != need {
            reply = Reply(status: 401, contentType: "text/plain", body: Data("unauthorized".utf8))
        }
        var text = "HTTP/1.1 \(reply.status) \(reply.status == 200 ? "OK" : "Error")\r\n"
        text += "Content-Length: \(reply.body.count)\r\nConnection: close\r\n"
        if let type = reply.contentType { text += "Content-Type: \(type)\r\n" }
        if let location = reply.location { text += "Location: \(location)\r\n" }
        if reply.status == 401 { text += "WWW-Authenticate: Basic realm=\"test\"\r\n" }
        text += "\r\n"
        c.send(content: Data(text.utf8) + reply.body, completion: .contentProcessed { _ in c.cancel() })
    }
}
