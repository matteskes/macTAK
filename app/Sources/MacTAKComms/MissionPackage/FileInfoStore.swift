// FileInfoStore.swift — ATAK 5.5's com.atakmap.android.filesharing.
// android.service.FileInfoPersistanceHelper (G4.5b): the "fileinfodb"
// that the data package watcher keeps its packages in, and its transfer
// log.
//
// As 5.5:
// - a file is known by its name and its directory (getFileInfoFromFilename);
// - insertOrReplace updates the rows for that file, or adds one;
// - purge drops the rows of files that are gone;
// - the log keeps its newest 30 rows (5.5's limitlogtablsize trigger).
//
// Only the saved table is ported: the transfer table holds packages being
// sent or received over the network, which come with G5's transfers. The
// sha256 and download link columns are kept empty, as nothing here reads
// them yet.

import CryptoKit
import Foundation
import MacTAKCot

/// FileInfo: one row.
public struct FileInfo: Sendable, Equatable {
    public var fileName: String
    public var destinationPath: String
    public var contentType: String?
    public var sizeInBytes: Int
    public var updateTime: Int64
    public var userName: String?
    public var userLabel: String?
    /// For a data package, its manifest as extracted (toXml(true)).
    public var fileMetadata: String?
    /// computeSha256sum: lower-case hex, set when a package is saved here.
    public var sha256sum: String?

    /// FileInfo(file, userName, userLabel, contentType, fileMetadata).
    public init(file: URL, userName: String?, userLabel: String?, contentType: String?, fileMetadata: String?) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        fileName = file.lastPathComponent
        destinationPath = file.deletingLastPathComponent().path
        self.contentType = contentType
        sizeInBytes = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        updateTime = Cot.millisRoundedDown((attributes?[.modificationDate] as? Date) ?? Date(timeIntervalSince1970: 0))
        self.userName = userName
        self.userLabel = userLabel
        self.fileMetadata = fileMetadata
    }

    init(fileName: String, destinationPath: String, contentType: String?, sizeInBytes: Int, updateTime: Int64,
         userName: String?, userLabel: String?, fileMetadata: String?) {
        self.fileName = fileName
        self.destinationPath = destinationPath
        self.contentType = contentType
        self.sizeInBytes = sizeInBytes
        self.updateTime = updateTime
        self.userName = userName
        self.userLabel = userLabel
        self.fileMetadata = fileMetadata
    }

    /// Size, time and sha256 as the file is on disk now (setSizeInBytes,
    /// setUpdateTime, computeSha256sum).
    public mutating func readFile() {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        sizeInBytes = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        updateTime = Cot.millisRoundedDown((attributes?[.modificationDate] as? Date) ?? Date(timeIntervalSince1970: 0))
        sha256sum = Self.sha256(file)
    }

    static func sha256(_ file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public var file: URL { URL(fileURLWithPath: destinationPath).appendingPathComponent(fileName) }
}

/// FileTransferLog.TYPE.
public enum FileTransferType: Int, Sendable { case send = 0, receive = 1, `import` = 2 }

public final class FileInfoStore: @unchecked Sendable {
    /// LOG_TABLE_TRIGGER_SQL's limit.
    static let maxLogRows = 30

    private let db: SQLiteDatabase
    private let lock = NSLock()

    /// The app's store: one per suite, as 5.5 keeps one per app.
    public static func appStore(suite: String?) throws -> FileInfoStore {
        try FileInfoStore(url: SQLiteDatabase.appFile("fileinfodb", suite: suite))
    }

    public init(url: URL) throws {
        db = try SQLiteDatabase(url: url, schema: """
            CREATE TABLE IF NOT EXISTS savedFileinfo(
              id INTEGER PRIMARY KEY ASC, filename TEXT, contentType TEXT, size INTEGER, updateTime INTEGER,
              username TEXT, userlabel TEXT, link TEXT, sha256sum TEXT, destinationPath TEXT, metadata TEXT);
            CREATE TABLE IF NOT EXISTS FileTransferLog(
              id INTEGER PRIMARY KEY ASC, type INTEGER, name TEXT, desc TEXT, size INTEGER, time INTEGER);
            CREATE TRIGGER IF NOT EXISTS limitlogtablsize AFTER INSERT ON FileTransferLog BEGIN
              DELETE FROM FileTransferLog WHERE id <= (SELECT id FROM FileTransferLog ORDER BY id DESC
                LIMIT \(Self.maxLogRows), 1);
            END;
            """)
    }

    /// getFileInfoFromFilename.
    public func fileInfo(for file: URL) -> FileInfo? {
        rows("WHERE filename = ? AND destinationPath = ?",
             [file.lastPathComponent, file.deletingLastPathComponent().path]).first
    }

    /// getFileInfoFromUserLabel.
    public func fileInfo(userLabel: String) -> FileInfo? {
        rows("WHERE userlabel = ?", [userLabel]).first
    }

    /// allFiles.
    public func allFiles() -> [FileInfo] { rows("", []) }

    /// insertOrReplace: false when the write failed.
    @discardableResult
    public func insertOrReplace(_ info: FileInfo) -> Bool {
        locked {
            let values: [Any?] = [info.fileName, info.contentType, info.sizeInBytes, info.updateTime, info.userName,
                                  info.userLabel, info.destinationPath, info.fileMetadata, info.sha256sum]
            do {
                if exists(info) {
                    try db.run("""
                        UPDATE savedFileinfo SET filename = ?, contentType = ?, size = ?, updateTime = ?, username = ?,
                          userlabel = ?, destinationPath = ?, metadata = ?, sha256sum = ?
                          WHERE filename = ? AND destinationPath = ?
                        """, values + [info.fileName, info.destinationPath])
                } else {
                    try db.run("""
                        INSERT INTO savedFileinfo(filename, contentType, size, updateTime, username, userlabel,
                          destinationPath, metadata, sha256sum) VALUES(?,?,?,?,?,?,?,?,?)
                        """, values)
                }
                return true
            } catch {
                NSLog("FileInfoStore: \(error)")
                return false
            }
        }
    }

    /// delete(file): false when no row was there.
    @discardableResult
    public func delete(_ file: URL) -> Bool {
        guard let info = fileInfo(for: file) else { return false }
        return locked {
            (try? db.run("DELETE FROM savedFileinfo WHERE filename = ? AND destinationPath = ?",
                         [info.fileName, info.destinationPath])) != nil
        }
    }

    /// purge: drops the rows of files no longer on disk.
    public func purge() {
        for info in allFiles() where !FileManager.default.fileExists(atPath: info.file.path) {
            delete(info.file)
            NSLog("FileInfoStore: Purged stale file: \(info.fileName)")
        }
    }

    /// insertLog.
    public func insertLog(_ type: FileTransferType, name: String, description: String, size: Int,
                          time: Date = Date()) {
        locked {
            do {
                try db.run("INSERT INTO FileTransferLog(type, name, desc, size, time) VALUES(?,?,?,?,?)",
                           [type.rawValue, name, description, size, Cot.millisRoundedDown(time)])
            } catch {
                NSLog("FileInfoStore: \(error)")
            }
        }
    }

    /// The log, newest first: type, name and description.
    public func log() -> [(type: Int, name: String, description: String)] {
        locked {
            var out: [(Int, String, String)] = []
            try? db.query("SELECT type, name, desc FROM FileTransferLog ORDER BY id DESC", []) { row in
                out.append((Int(row.int(0)), row.text(1), row.text(2)))
            }
            return out.map { (type: $0.0, name: $0.1, description: $0.2) }
        }
    }

    private func exists(_ info: FileInfo) -> Bool {
        var found = false
        try? db.query("SELECT id FROM savedFileinfo WHERE filename = ? AND destinationPath = ? LIMIT 1",
                      [info.fileName, info.destinationPath]) { _ in found = true }
        return found
    }

    private func rows(_ clause: String, _ args: [Any?]) -> [FileInfo] {
        locked {
            var out: [FileInfo] = []
            try? db.query("""
                SELECT filename, destinationPath, contentType, size, updateTime, username, userlabel, metadata, sha256sum
                FROM savedFileinfo \(clause) ORDER BY id
                """, args) { row in
                var info = FileInfo(fileName: row.text(0), destinationPath: row.text(1),
                                    contentType: row.isNull(2) ? nil : row.text(2), sizeInBytes: Int(row.int(3)),
                                    updateTime: row.int(4), userName: row.isNull(5) ? nil : row.text(5),
                                    userLabel: row.isNull(6) ? nil : row.text(6),
                                    fileMetadata: row.isNull(7) ? nil : row.text(7))
                info.sha256sum = row.isNull(8) ? nil : row.text(8)
                out.append(info)
            }
            return out
        }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}
