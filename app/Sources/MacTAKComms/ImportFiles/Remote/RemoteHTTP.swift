// RemoteHTTP.swift — the GET behind ATAK 5.5's remote import (G4.1d):
// ImportFileDownloader's and KMLNetworkLinkDownloader's connection, and
// AtakAuthenticationHandlerHTTP's basic auth.
//
// - A URL whose host is a connected TAK server's, https and port 8443, goes
//   to that server with its client certificate, trusting its truststore
//   (5.5's TakHttpClient): through commo's curl, as every TAK connection
//   here does (TakHTTPS), the server's name not checked, as enrollment
//   doesn't. The reply is kept whatever its status, as 5.5 keeps it.
// - Anything else: User-Agent "TAK", 10 s to connect and 30 s to read, and
//   a status of 400 or more is a failure (getInputStream throws). A KML
//   download follows a redirect to any http or https URL (processRedirect);
//   a file download only to the same scheme (HttpURLConnection's own), and
//   keeps the redirect's reply otherwise.
// - The reply goes to a temporary file, not memory, as 5.5 streams it to
//   its file (#360); the downloader moves it into place.
// - Basic auth, per host (makeAuthenticatedConnection with 3 attempts): a
//   host that answered 401 or 403 is marked as needing it, and is tried
//   with the credentials saved for it, then up to three times with what the
//   user enters (each entry is saved), one prompt at a time per host. A
//   host the user cancels isn't asked again this session (the app's
//   prompt, 5.5's AtakAuthenticatedConnectionCallback). After a redirect,
//   the prompt and the retries go to where the first try ended
//   (conn.getURL()); the login is still saved for the original host.
//
// Not as 5.5, by the owner's decision (2026-11-30): HTTPS certificates are
// checked. 5.5 accepts any certificate here (setAcceptAllVerifier) and
// then sends the saved password to it; a certificate the Mac doesn't trust
// fails the download, as any other connection failure does.

import Foundation
import Synchronization

/// A GET's result: the body, in a temporary file the caller moves or
/// deletes, and the reply's Content-Type.
public struct RemoteReply: Sendable {
    public let file: URL
    public let contentType: String?
}

/// Why a GET failed; the downloaders report every one as "unable to
/// download network source", as 5.5 does.
public struct RemoteFetchError: Error, CustomStringConvertible {
    public let description: String
}

/// How the downloads reach the network (RemoteHTTP; tests stand in).
public protocol RemoteFetcher: Sendable {
    /// GET `url`; `anyRedirect` is processRedirect's following of a
    /// redirect to another scheme.
    func get(_ url: String, anyRedirect: Bool) async throws -> RemoteReply
}

/// A connected TAK server's TLS, for its own host (TAKServerListener's
/// connected servers).
public struct TakServerTLS: Sendable {
    public let identity: Data
    public let identityPassword: String
    public let caPEM: Data
    /// The server's legacy TLS compatibility switch (ADR 0001).
    public let legacyTls: Bool

    public init(identity: Data, identityPassword: String, caPEM: Data, legacyTls: Bool = false) {
        self.identity = identity
        self.identityPassword = identityPassword
        self.caPEM = caPEM
        self.legacyTls = legacyTls
    }
}

/// AtakAuthenticationDatabase's HTTP basic-auth entries, by host.
public protocol HTTPCredentialStore: Sendable {
    func credentials(host: String) -> (user: String, password: String)?
    func save(host: String, user: String, password: String)
}

public final class RemoteHTTP: RemoteFetcher, @unchecked Sendable {
    /// The user's login for a host: nil when they cancel (5.5's
    /// OnAuthenticateCallback; `previousStatus` -1, 401 or 403).
    public typealias Prompt = @Sendable (_ url: URL, _ previousStatus: Int) async -> (user: String, password: String)?
    /// The TAK server connected at a host, if any.
    public typealias TakServer = @Sendable (_ host: String) async -> TakServerTLS?

    public var prompt: Prompt?
    public var takServer: TakServer?
    private let credentials: HTTPCredentialStore
    private let session: URLSession
    private let lock = NSLock()
    private var domains: [String: Domain] = [:]
    /// makeAuthenticatedConnection(conn, 3).
    static let loginAttempts = 3

    public init(credentials: HTTPCredentialStore) {
        self.credentials = credentials
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["User-Agent": "TAK"]
        session = URLSession(configuration: config)
    }

    public func get(_ urlString: String, anyRedirect: Bool) async throws -> RemoteReply {
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            throw RemoteFetchError(description: "unsupported URL: \(urlString)")
        }
        if urlString.lowercased().hasPrefix("https"), url.port == 8443, let host = url.host,
           let server = await takServer?(host) {
            let response = try await TakHTTPS.get(url, caPEM: server.caPEM, verifyHost: false,
                                                  client: (server.identity, server.identityPassword),
                                                  legacyTls: server.legacyTls, timeoutSeconds: 40)
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("mactak-download-" + UUID().uuidString)
            try response.body.write(to: file)
            return RemoteReply(file: file, contentType: response.contentType)
        }
        return try await authenticated(url, anyRedirect: anyRedirect)
    }

    // MARK: - basic auth

    /// One host's state (AtakAuthenticationHandlerHTTP.Domain). Concurrent
    /// gets to one host share it, so its flags are behind a lock (#362).
    final class Domain: Sendable {
        private let flags = Mutex((requiresAuthorization: false, authorizationFailed: false))
        var requiresAuthorization: Bool {
            get { flags.withLock { $0.requiresAuthorization } }
            set { flags.withLock { $0.requiresAuthorization = newValue } }
        }
        var authorizationFailed: Bool {
            get { flags.withLock { $0.authorizationFailed } }
            set { flags.withLock { $0.authorizationFailed = newValue } }
        }
        /// synchronized (domain): one login at a time.
        let gate = AsyncGate()
    }

    private func domain(_ host: String) -> Domain {
        lock.lock()
        defer { lock.unlock() }
        if let d = domains[host] { return d }
        let d = Domain()
        domains[host] = d
        return d
    }

    private static func isBadAccess(_ status: Int) -> Bool { status == 401 || status == 403 }

    /// makeAuthenticatedConnection(conn, 3, ignorePreviousFail true).
    private func authenticated(_ url: URL, anyRedirect: Bool) async throws -> RemoteReply {
        let site = url.host ?? ""
        let domain = domain(site)
        var status = -1
        var raised: Error?
        // 5.5 prompts with and retries conn.getURL(): once the first
        // connection has followed a redirect, that is where it ended, while
        // the domain and the saved login stay the original host's (#366).
        var target = url
        var first = true
        func attempt(_ authorization: String?) async throws -> Attempt {
            let tried = try await connect(target, authorization: authorization, anyRedirect: anyRedirect)
            if first { first = false; target = tried.url ?? url }
            return tried
        }

        if !domain.requiresAuthorization {
            let tried = try await attempt(nil)
            if let reply = tried.reply { return reply }
            status = tried.status
            domain.requiresAuthorization = Self.isBadAccess(status)
            raised = tried.error
            if !Self.isBadAccess(status) { throw tried.error }
        }

        if domain.requiresAuthorization, let prompt {
            await domain.gate.lock()
            defer { Task { await domain.gate.unlock() } }
            // cached credentials first
            if let c = credentials.credentials(host: site), !c.password.isEmpty {
                let tried = try await attempt(Self.encode(c.user, c.password))
                if let reply = tried.reply { return reply }
                status = tried.status
                if Self.isBadAccess(status) {
                    raised = tried.error
                } else {
                    domain.requiresAuthorization = false
                    throw tried.error
                }
            }
            var authorization: String?
            for i in 0..<Self.loginAttempts {
                if let entered = await prompt(target, status) {
                    authorization = Self.encode(entered.user, entered.password)
                    credentials.save(host: site, user: entered.user, password: entered.password)
                }
                let tried = try await attempt(authorization)
                if let reply = tried.reply { return reply }
                status = tried.status
                if authorization != nil, Self.isBadAccess(status), i < Self.loginAttempts - 1 { continue }
                domain.authorizationFailed = true
                domain.requiresAuthorization = domain.requiresAuthorization && Self.isBadAccess(status)
                throw tried.error
            }
        }
        if let raised { throw raised }
        throw RemoteFetchError(description: "Authorization failed")
    }

    static func encode(_ user: String, _ password: String) -> String {
        "Basic " + Data((user + ":" + password).utf8).base64EncodedString()
    }

    /// One try: the reply, or the status it failed with (-1 for no reply).
    private struct Attempt {
        var reply: RemoteReply?
        var status: Int
        var error: Error
        /// The URL the reply came from, after any redirect; nil for no reply.
        var url: URL?
    }

    private func connect(_ url: URL, authorization: String?, anyRedirect: Bool) async throws -> Attempt {
        var request = URLRequest(url: url, timeoutInterval: 30)
        if let authorization { request.setValue(authorization, forHTTPHeaderField: "Authorization") }
        let file: URL, response: URLResponse
        let delegate = TaskRedirects(anyScheme: anyRedirect)
        do {
            (file, response) = try await session.download(for: request, delegate: delegate)
        } catch {
            if let status = delegate.refusedStatus {
                return Attempt(reply: nil, status: status,
                               error: RemoteFetchError(description: "Server returned HTTP response code: \(status) for URL: \(url)"),
                               url: delegate.refusedURL)
            }
            return Attempt(reply: nil, status: -1, error: error, url: nil)
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 200
        if status >= 400 {
            try? FileManager.default.removeItem(at: file)
            return Attempt(reply: nil, status: status,
                           error: RemoteFetchError(description: "Server returned HTTP response code: \(status) for URL: \(url)"),
                           url: response.url)
        }
        let type = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
        return Attempt(reply: RemoteReply(file: file, contentType: type), status: status,
                       error: RemoteFetchError(description: ""), url: response.url)
    }
}

/// Which redirects a request follows: to an http(s) URL of any scheme for
/// a KML download, of its own scheme otherwise.
final class TaskRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let anyScheme: Bool
    init(anyScheme: Bool) { self.anyScheme = anyScheme }

    /// The status of a reply whose login challenge was cancelled.
    private(set) var refusedStatus: Int?
    /// The URL of that reply.
    private(set) var refusedURL: URL?

    /// Server trust is the Mac's own check. A login or client-certificate
    /// challenge is cancelled and its 401 or 403 kept: URLSession would
    /// otherwise send the request again on its own, which 5.5's
    /// HttpURLConnection doesn't; the basic-auth handler above decides.
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust {
            completionHandler(.performDefaultHandling, nil)
        } else {
            refusedStatus = (challenge.failureResponse as? HTTPURLResponse)?.statusCode ?? 401
            refusedURL = challenge.failureResponse?.url ?? task.currentRequest?.url
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        let to = request.url?.scheme?.lowercased(), from = task.originalRequest?.url?.scheme?.lowercased()
        let web = to == "http" || to == "https"
        if web && (anyScheme || to == from) {
            completionHandler(request)
        } else {
            if !web { NSLog("KMLNetworkLinkDownloader: invalid redirect (not allowing): \(request.url?.absoluteString ?? "")") }
            completionHandler(nil)
        }
    }
}

/// An async lock: one holder at a time, the rest waiting in order.
actor AsyncGate {
    private var held = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func lock() async {
        if !held {
            held = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }

    func unlock() {
        if waiting.isEmpty {
            held = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// The Keychain's internet passwords as 5.5's authentication database:
/// one basic-auth login per host.
public struct KeychainHTTPCredentials: HTTPCredentialStore {
    /// Keeps them apart from other apps' and from each settings suite's.
    let label: String

    public init(label: String = "macTAK HTTP basic auth") {
        self.label = label
    }

    private func query(_ host: String) -> [String: Any] {
        [kSecClass as String: kSecClassInternetPassword, kSecAttrServer as String: host,
         kSecAttrAuthenticationType as String: kSecAttrAuthenticationTypeHTTPBasic,
         kSecAttrLabel as String: label]
    }

    public func credentials(host: String) -> (user: String, password: String)? {
        var q = query(host)
        q[kSecReturnAttributes as String] = true
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let item = out as? [String: Any],
              let user = item[kSecAttrAccount as String] as? String,
              let data = item[kSecValueData as String] as? Data else { return nil }
        return (user, String(decoding: data, as: UTF8.self))
    }

    public func save(host: String, user: String, password: String) {
        SecItemDelete(query(host) as CFDictionary)
        var item = query(host)
        item[kSecAttrAccount as String] = user
        item[kSecValueData as String] = Data(password.utf8)
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { NSLog("macTAK: the login for \(host) wasn't saved (\(status))") }
    }
}
