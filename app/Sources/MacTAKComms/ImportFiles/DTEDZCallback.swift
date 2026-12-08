// DTEDZCallback.swift — ATAK 5.5's com.atakmap.android.importfiles.
// callbacks.DTEDZCallback (G4.4a): the zipped DTED resolvers' sort. The
// registry gives it both of their begin-import and file-sorted listeners.
//
// installDTED, as 5.5: "Importing DTED" is posted, then each entry whose
// name (with its parent directory, when that starts with e or w) ends .dt0
// to .dt3 is written into DTED/ under the name 5.5 derives:
//
//   w122n37.dt2           -> w122/n37.dt2  (e/w, then n/s at the fifth character)
//   W122/N37.DT2          -> w122/n37.dt2  (an e/w directory, lower-cased)
//   n37_w122_1arc_v3.dt2  -> w122/n37.dt2  (USGS: the first two "_" parts swapped)
//   anything else         -> the name its header gives (readDtedFile)
//
// Every tenth cell updates the notice ("Processing w122/n37.dt2"). An entry
// that can't be read or written is skipped; only an archive that can't be
// opened counts as an error. Then "DTED Import Completed " (with "with
// errors" after it on an error) replaces the notice. The archive itself is
// left where it was. The engine's DTED watcher finds the cells on its next
// scan (AtakDted).
//
// As 5.5, the file-sorted listener opens the notification's URI string as
// a path ("file:/..."), which is never the file, and so ends "with
// errors"; nothing reaches it, since the zipped resolvers' sort only calls
// the begin-import listeners.

import Foundation

public final class DTEDZCallback: BeginImportListener, FileSortedListener, @unchecked Sendable {
    /// NotificationUtil's post: id, title, message, colour.
    public typealias Notice = @Sendable (_ id: String, _ title: String, _ message: String?, _ tone: NoticeTone) -> Void

    /// What a cell can be at most, inflated (a DTED level 3 cell is about
    /// 100 MB).
    static let entryLimit = 1 << 30

    /// 5.5's FileSystemUtils.getItem(DTED_DIRECTORY).
    private let dtedDir: URL
    private let notice: Notice

    public init(dtedDir: URL, notice: @escaping Notice) {
        self.dtedDir = dtedDir
        self.notice = notice
    }

    public func onBeginImport(_ file: URL, flags: Set<ImportResolver.SortFlag>, opaque: Any?) -> Bool {
        installDTED(file)
    }

    public func onFileSorted(_ notification: ImportResolver.FileSortedNotification) {
        // new File(notification.getDstUri()): the URI string as a path
        installDTED(URL(fileURLWithPath: notification.dstUri))
    }

    @discardableResult
    func installDTED(_ dtedFile: URL) -> Bool {
        let id = NotificationUtil.reserveNotifyId()
        notice(id, "Importing DTED", nil, .blue)
        var error = false
        defer {
            notice(id, "DTED Import Completed " + (error ? "with errors" : ""), nil, .green)
        }
        guard let zip = ImportResolver.zipArchive(dtedFile) else {
            NSLog("DTEDZCallback: error opening \(dtedFile.path)")
            error = true
            return false
        }
        let fm = FileManager.default
        if !fm.fileExists(atPath: dtedDir.path) {
            // File.mkdir: the directory alone
            if mkdir(dtedDir.path, 0o777) != 0 { NSLog("DTEDZCallback: could not wrap: \(dtedDir.path)") }
        }
        var count = 0
        for entry in zip.entries {
            guard let newFile = destination(entry, in: zip) else { continue }
            if count % 10 == 0 {
                notice(id, "Importing DTED",
                       "Processing \(newFile.deletingLastPathComponent().lastPathComponent)/\(newFile.lastPathComponent)",
                       .blue)
            }
            count += 1
            let parent = newFile.deletingLastPathComponent()
            if (try? fm.createDirectory(at: parent, withIntermediateDirectories: true)) == nil {
                NSLog("DTEDZCallback: could not make: \(parent.path)")
            }
            do {
                let data = try zip.contents(of: entry, limit: Self.entryLimit)
                try data.write(to: newFile)
            } catch {
                // skip this file
                NSLog("DTEDZCallback: error reading the entry: \(entry.name): \(error)")
            }
        }
        return !error
    }

    /// Where 5.5 puts `entry`, or nil for an entry that isn't a cell.
    private func destination(_ entry: ZipArchive.Entry, in zip: ZipArchive) -> URL? {
        var filename = Self.javaFileName(entry.name)
        if let parent = Self.javaParentName(entry.name),
           ["e", "w", "E", "W"].contains(where: { parent.hasPrefix($0) }) {
            filename = parent + "/" + filename
        }
        guard ImportDTEDResolver.isDted(filename) else { return nil }
        let lower = filename.lowercased()
        let chars = Array(filename), lowerChars = Array(lower)
        let path: String
        if lowerChars.count > 4 && (lower.hasPrefix("e") || lower.hasPrefix("w"))
            && (lowerChars[4] == "n" || lowerChars[4] == "s") {
            let ew = String(chars[0..<4])
            let ns = String(chars[4..<min(7, chars.count)])
            path = (ew + "/" + ns + ".dt" + String(chars[chars.count - 1])).lowercased()
        } else if ["e", "w", "E", "W"].contains(where: { filename.hasPrefix($0) }) {
            path = lower
        } else if ["n", "s", "N", "S"].contains(where: { filename.hasPrefix($0) }) {
            let parts = Self.javaSplit(filename, "_")
            guard parts.count > 1, let dot = filename.firstIndex(of: ".") else { return nil }
            path = (parts[1] + "/" + parts[0] + filename[dot...]).lowercased()
        } else {
            // fallback to read the data in the dted file since its not marked correctly on the filename
            guard let head = try? zip.prefix(of: entry, count: ImportDTEDResolver.headerCharacters * 4) else {
                NSLog("DTEDZCallback: error reading the entry: \(entry.name)")
                return nil
            }
            return ImportDTEDResolver.readDtedFile(head, fileName: filename, destinationDir: dtedDir)
        }
        return dtedDir.appendingPathComponent(FileNames.sanitizeWithSpacesAndSlashes(path))
    }

    /// java.io.File(name).getName(): after the last '/'.
    static func javaFileName(_ name: String) -> String {
        let trimmed = trimSlashes(name)
        return trimmed.split(separator: "/", omittingEmptySubsequences: true).last.map(String.init) ?? trimmed
    }

    /// java.io.File(name).getParentFile().getName(), or nil without a parent.
    static func javaParentName(_ name: String) -> String? {
        let parts = trimSlashes(name).split(separator: "/", omittingEmptySubsequences: true)
        return parts.count > 1 ? String(parts[parts.count - 2]) : nil
    }

    /// String.split(regex) for a plain separator: trailing empty parts dropped.
    static func javaSplit(_ s: String, _ separator: Character) -> [String] {
        var parts = s.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        while parts.count > 1, parts.last?.isEmpty == true { parts.removeLast() }
        return parts
    }

    /// java.io.File normalises away a trailing '/'.
    private static func trimSlashes(_ name: String) -> String {
        var s = name
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }
}
