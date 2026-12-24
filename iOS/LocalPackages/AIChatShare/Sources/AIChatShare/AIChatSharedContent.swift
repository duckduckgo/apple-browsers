//
//  AIChatSharedContent.swift
//  DuckDuckGo
//
//  Copyright © 2026 DuckDuckGo. All rights reserved.
//
//  Licensed under the Apache License, Version 2.0 (the "License");
//  you may not use this file except in compliance with the License.
//  You may obtain a copy of the License at
//
//  http://www.apache.org/licenses/LICENSE-2.0
//
//  Unless required by applicable law or agreed to in writing, software
//  distributed under the License is distributed on an "AS IS" BASIS,
//  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//  See the License for the specific language governing permissions and
//  limitations under the License.
//

import AppRouting
import DDGError
import Foundation
import UniformTypeIdentifiers

/// What a share extension hands to the app for Duck.ai: files copied into an app group container, and any text or
/// link shared with them. The app attaches it to a new Duck.ai chat, unsent.
public struct AIChatSharedContent: Codable, Equatable, Sendable {

    public struct File: Codable, Equatable, Sendable {

        public enum Kind: Equatable, Sendable {
            case image
            case pdf
        }

        /// The file's name inside the content's folder. It is also the name the attachment shows.
        public let fileName: String
        /// The file's uniform type identifier, such as `public.jpeg` or `com.adobe.pdf`.
        public let typeIdentifier: String

        public init(fileName: String, typeIdentifier: String) {
            self.fileName = fileName
            self.typeIdentifier = typeIdentifier
        }

        /// Nil for a type Duck.ai can't take.
        public var kind: Kind? {
            guard let type = UTType(typeIdentifier) else { return nil }
            if type.conforms(to: .pdf) { return .pdf }
            if type.conforms(to: .image) { return .image }
            return nil
        }

        public var mimeType: String? {
            UTType(typeIdentifier)?.preferredMIMEType
        }
    }

    public let id: UUID
    public let createdAt: Date
    public let files: [File]
    public let text: String?
    /// Images and PDFs the extension was handed but couldn't copy, so the app can say they weren't attached.
    public let failedFileCount: Int
    /// The DuckDuckGo extension redirected an oversized search. The app decides whether to open chat or search.
    public let isSearchRedirect: Bool

    public init(id: UUID, createdAt: Date, files: [File], text: String?, failedFileCount: Int = 0, isSearchRedirect: Bool = false) {
        self.id = id
        self.createdAt = createdAt
        self.files = files
        self.text = text
        self.failedFileCount = failedFileCount
        self.isSearchRedirect = isSearchRedirect
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, files, text, failedFileCount, isSearchRedirect
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        files = try container.decode([File].self, forKey: .files)
        text = try container.decodeIfPresent(String.self, forKey: .text)
        failedFileCount = try container.decodeIfPresent(Int.self, forKey: .failedFileCount) ?? 0
        isSearchRedirect = try container.decodeIfPresent(Bool.self, forKey: .isSearchRedirect) ?? false
    }

    /// Past the store's 24-hour limit. The sweep that removes such shares runs in the background as the app starts,
    /// so a share can still be opened before it has run.
    public func isExpired(now: Date = Date(), maximumAge: TimeInterval = AIChatSharedContentStore.maximumAge) -> Bool {
        now.timeIntervalSince(createdAt) > maximumAge
    }
}

/// One item in the share sheet's input, by what the extension does with it.
public enum AIChatShareItem: Equatable {
    /// An image or PDF, copied to disk as the given type.
    case file(typeIdentifier: String)
    case url
    case text
    /// Text that comes with the link it was taken from, such as a selection shared from Safari.
    case textAndURL

    /// Images and PDFs win over a link or text the same item also offers, so a shared photo isn't sent as its file URL.
    public static func classify(typeIdentifiers: [String]) -> AIChatShareItem? {
        let types = typeIdentifiers.compactMap { UTType($0) }
        if let pdf = types.first(where: { $0.conforms(to: .pdf) }) {
            return .file(typeIdentifier: pdf.identifier)
        }
        if let image = types.first(where: { $0.conforms(to: .image) }) {
            return .file(typeIdentifier: image.identifier)
        }
        let hasURL = types.contains { $0.conforms(to: .url) }
        let hasText = types.contains { $0.conforms(to: .plainText) }
        switch (hasURL, hasText) {
        case (true, true): return .textAndURL
        case (true, false): return .url
        case (false, true): return .text
        case (false, false): return nil
        }
    }

    /// Search answers a query over this many UTF-8 bytes with "Search query entered was too long".
    public static let maximumSearchQueryBytes = 500

    /// Whether shared text is too long for a search, so it goes to Duck.ai instead.
    /// Search counts surrounding whitespace too, and the extension searches the text as shared.
    public static func isTooLongToSearch(_ text: String) -> Bool {
        text.utf8.count > maximumSearchQueryBytes
    }

    /// The type of an image or PDF at a file URL, by its extension. Nil for any other file.
    public static func fileTypeIdentifier(of fileURL: URL) -> String? {
        guard fileURL.isFileURL, let type = UTType(filenameExtension: fileURL.pathExtension),
              type.conforms(to: .pdf) || type.conforms(to: .image) else { return nil }
        return type.identifier
    }

    /// Whether `text` is only the file's name, path or URL, as some apps send beside a file.
    public static func names(_ fileURL: URL, text: String) -> Bool {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || [fileURL.lastPathComponent, fileURL.deletingPathExtension().lastPathComponent, fileURL.path,
                                fileURL.absoluteString].contains(text)
    }

    /// The prompt for text shared with its link: the text, then the link, or just one when they're the same.
    public static func prompt(text: String?, url: URL?) -> String? {
        let text = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = url.flatMap { $0.isFileURL ? nil : $0.absoluteString }
        switch (text?.isEmpty == false ? text : nil, link) {
        case let (text?, link?): return text == link ? text : "\(text)\n\n\(link)"
        case let (text?, nil): return text
        case let (nil, link?): return link
        case (nil, nil): return nil
        }
    }
}

/// The link the share extension opens the app with. Its scheme is the app's bundle identifier plus a suffix, so the
/// share opens the build whose extension made it, and whose app group holds its files, when several are installed:
/// every build answers `ddgOpenAIChat://`.
public enum AIChatShareDeepLink {

    static let contentIDParameter = "share"
    /// Same key as `WidgetSourceType.sourceKey`, so entry-point attribution reads it like any other deep link.
    static let sourceParameter = "source"
    public static let sourceValue = "shareSheet"
    static let schemeSuffix = ".aichat-share"

    /// `<app bundle id>.aichat-share://?share=<id>&source=shareSheet`. The app registers the same scheme in Info.plist.
    public static func url(contentID: UUID, appBundleIdentifier: String) -> URL {
        var components = URLComponents()
        components.scheme = appBundleIdentifier + schemeSuffix
        components.host = ""
        components.queryItems = [
            URLQueryItem(name: contentIDParameter, value: contentID.uuidString),
            URLQueryItem(name: sourceParameter, value: sourceValue)
        ]
        return components.url ?? AppDeepLinkSchemes.openAIChat.url
    }

    /// This build's share link as the `ddgOpenAIChat://` link the app routes; any other URL unchanged.
    public static func normalized(_ url: URL, appBundleIdentifier: String?) -> URL {
        guard let appBundleIdentifier,
              url.scheme?.lowercased() == (appBundleIdentifier + schemeSuffix).lowercased(),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.scheme = AppDeepLinkSchemes.openAIChat.rawValue
        return components.url ?? url
    }

    /// The content a Duck.ai deep link carries. Nil when the link has none, or its value isn't a UUID, which keeps
    /// anything but a folder name out of the store's paths.
    public static func contentID(from url: URL) -> UUID? {
        guard AppDeepLinkSchemes.fromURL(url) == .openAIChat,
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == contentIDParameter })?.value else { return nil }
        return UUID(uuidString: value)
    }
}

/// Keeps shared content in `<container>/AIChatShare/<id>/`: the files, then `manifest.json` once they are all copied.
/// A folder without a manifest is an unfinished share, which `removeExpired` clears once it is old enough.
public struct AIChatSharedContentStore: Sendable {

    public enum StoreError: DDGError {
        case invalidFileName
        case contentMismatch

        public static var errorDomain: String { "com.duckduckgo.aiChatShare.StoreError" }

        public var errorCode: Int {
            switch self {
            case .invalidFileName: return 1
            case .contentMismatch: return 2
            }
        }

        public var description: String {
            switch self {
            case .invalidFileName: return "A shared file's name points outside its share"
            case .contentMismatch: return "A share's manifest names another share"
            }
        }
    }

    public static let maximumAge: TimeInterval = 24 * 60 * 60

    static let folderName = "AIChatShare"
    static let manifestFileName = "manifest.json"
    static let fallbackFileName = "Shared file"
    /// Under the file system's 255-byte limit for a name, with room for the " 2" `uniqueFileName` may add.
    static let maximumFileNameByteCount = 200

    private let rootURL: URL
    private var fileManager: FileManager { .default }

    public init(containerURL: URL) {
        self.rootURL = containerURL.appendingPathComponent(Self.folderName, isDirectory: true)
    }

    /// The store in an app group that both the app and the extension making the share can reach.
    public static func appGroup(_ identifier: String) -> AIChatSharedContentStore? {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier) else {
            return nil
        }
        return AIChatSharedContentStore(containerURL: container)
    }

    /// Copies the file at `sourceURL` into the content's folder, under `preferredName` made safe and unique.
    /// Copying keeps a large file out of memory. Not safe to call concurrently for the same `contentID`.
    /// A type with no MIME type, such as the `public.image` Messages labels photos with, is replaced by the file's own
    /// format, so the app can attach it.
    public func importFile(at sourceURL: URL, typeIdentifier: String, preferredName: String?, contentID: UUID) throws -> AIChatSharedContent.File {
        let typeIdentifier = Self.concreteTypeIdentifier(typeIdentifier, names: [sourceURL.lastPathComponent, preferredName],
                                                         firstBytes: Self.firstBytes(of: sourceURL))
        let fileURL = try newFileURL(preferredName: preferredName ?? sourceURL.lastPathComponent, typeIdentifier: typeIdentifier,
                                     contentID: contentID)
        try fileManager.copyItem(at: sourceURL, to: fileURL)
        return AIChatSharedContent.File(fileName: fileURL.lastPathComponent, typeIdentifier: typeIdentifier)
    }

    /// Writes `data`, such as an image the share sheet handed over as an object rather than a file, into the content's
    /// folder. Not safe to call concurrently for the same `contentID`.
    public func importData(_ data: Data, typeIdentifier: String, preferredName: String?, contentID: UUID) throws -> AIChatSharedContent.File {
        let fileURL = try newFileURL(preferredName: preferredName ?? Self.fallbackFileName, typeIdentifier: typeIdentifier,
                                     contentID: contentID)
        try data.write(to: fileURL)
        return AIChatSharedContent.File(fileName: fileURL.lastPathComponent, typeIdentifier: typeIdentifier)
    }

    /// The store's folder is left out of device backups: a share that never lands must not outlive its deletion in
    /// a backup.
    private func createDirectory(_ directory: URL) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        var root = rootURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
    }

    private func newFileURL(preferredName: String, typeIdentifier: String, contentID: UUID) throws -> URL {
        let directory = directoryURL(for: contentID)
        try createDirectory(directory)
        let existing = Set((try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [])
        let baseName = Self.safeFileName(preferredName, typeIdentifier: typeIdentifier)
        return directory.appendingPathComponent(Self.uniqueFileName(baseName, existing: existing.union([Self.manifestFileName])))
    }

    /// Writes the manifest last and atomically, so the app never reads a share whose files are still being copied.
    public func write(_ content: AIChatSharedContent) throws {
        let directory = directoryURL(for: content.id)
        try createDirectory(directory)
        let data = try JSONEncoder().encode(content)
        try data.write(to: directory.appendingPathComponent(Self.manifestFileName), options: .atomic)
    }

    /// Reads a share back. The manifest comes from another process, so its id and file names are checked here.
    public func load(contentID: UUID) throws -> AIChatSharedContent {
        let data = try Data(contentsOf: directoryURL(for: contentID).appendingPathComponent(Self.manifestFileName))
        let content = try JSONDecoder().decode(AIChatSharedContent.self, from: data)
        guard content.id == contentID else { throw StoreError.contentMismatch }
        guard content.files.allSatisfy({ Self.isSafeFileName($0.fileName) }) else { throw StoreError.invalidFileName }
        return content
    }

    public func fileURL(for file: AIChatSharedContent.File, contentID: UUID) throws -> URL {
        guard Self.isSafeFileName(file.fileName) else { throw StoreError.invalidFileName }
        return directoryURL(for: contentID).appendingPathComponent(file.fileName)
    }

    /// Whether the share is still waiting on disk. A Fire burn removes it, so a share the app has read but not yet
    /// attached must not land after one.
    public func contains(contentID: UUID) -> Bool {
        fileManager.fileExists(atPath: directoryURL(for: contentID).appendingPathComponent(Self.manifestFileName).path)
    }

    public func remove(contentID: UUID) {
        try? fileManager.removeItem(at: directoryURL(for: contentID))
    }

    /// Removes every share, finished or not. The Fire button calls this.
    public func removeAll() {
        try? fileManager.removeItem(at: rootURL)
    }

    /// Removes the shares made before `date`, dated as `removeExpired` dates them. Auto-clear passes the time the app
    /// last left the foreground, so the share the app is being opened with, made while the user was away, stays.
    public func removeAll(createdBefore date: Date) {
        guard let names = try? fileManager.contentsOfDirectory(atPath: rootURL.path) else { return }
        for name in names {
            let url = rootURL.appendingPathComponent(name, isDirectory: true)
            guard let contentID = UUID(uuidString: name), let createdAt = creationDate(of: contentID, at: url) else {
                try? fileManager.removeItem(at: url)
                continue
            }
            if createdAt < date {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    /// Removes shares older than `maximumAge`, by their manifest's date or, for an unfinished share, the folder's.
    /// Anything else in the store's folder is removed too, as nothing else belongs there.
    public func removeExpired(olderThan maximumAge: TimeInterval = Self.maximumAge, now: Date = Date()) {
        guard let names = try? fileManager.contentsOfDirectory(atPath: rootURL.path) else { return }
        for name in names {
            let url = rootURL.appendingPathComponent(name, isDirectory: true)
            guard let contentID = UUID(uuidString: name), let createdAt = creationDate(of: contentID, at: url) else {
                try? fileManager.removeItem(at: url)
                continue
            }
            if now.timeIntervalSince(createdAt) > maximumAge {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    private func creationDate(of contentID: UUID, at url: URL) -> Date? {
        if let content = try? load(contentID: contentID) {
            return content.createdAt
        }
        return (try? fileManager.attributesOfItem(atPath: url.path))?[.creationDate] as? Date
    }

    private func directoryURL(for contentID: UUID) -> URL {
        rootURL.appendingPathComponent(contentID.uuidString, isDirectory: true)
    }

    static func isSafeFileName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && name != manifestFileName
    }

    /// The last path component without leading dots or slashes, with the type's extension when it has none.
    static func safeFileName(_ name: String, typeIdentifier: String) -> String {
        var safe = (name as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        while safe.hasPrefix(".") {
            safe.removeFirst()
        }
        if safe.isEmpty {
            safe = fallbackFileName
        }
        if (safe as NSString).pathExtension.isEmpty, let fileExtension = UTType(typeIdentifier)?.preferredFilenameExtension {
            safe += ".\(fileExtension)"
        }
        return truncated(safe, toByteCount: maximumFileNameByteCount)
    }

    /// `name` shortened to `limit` UTF-8 bytes, keeping its extension, cut between characters.
    static func truncated(_ name: String, toByteCount limit: Int) -> String {
        guard name.utf8.count > limit else { return name }
        let fileExtension = (name as NSString).pathExtension
        let suffix = fileExtension.isEmpty || fileExtension.utf8.count > 16 ? "" : ".\(fileExtension)"
        var base = suffix.isEmpty ? name : (name as NSString).deletingPathExtension
        while !base.isEmpty, base.utf8.count + suffix.utf8.count > limit {
            base.removeLast()
        }
        return (base.isEmpty ? fallbackFileName : base) + suffix
    }

    /// `declared` when it names a format (has a MIME type). Otherwise the first of `names`' extensions whose type
    /// conforms to it, then the format the file's first bytes show. `declared` when none does.
    public static func concreteTypeIdentifier(_ declared: String, names: [String?], firstBytes: Data) -> String {
        guard let declaredType = UTType(declared), declaredType.preferredMIMEType == nil else { return declared }
        for name in names.compactMap({ $0 }) {
            let fileExtension = (name as NSString).pathExtension
            if !fileExtension.isEmpty, let type = UTType(filenameExtension: fileExtension),
               type.preferredMIMEType != nil, type.conforms(to: declaredType) {
                return type.identifier
            }
        }
        if let sniffed = sniffedType(firstBytes), sniffed.conforms(to: declaredType) {
            return sniffed.identifier
        }
        return declared
    }

    static let sniffedByteCount = 16

    /// The image or PDF format a file's first bytes show.
    static func sniffedType(_ bytes: Data) -> UTType? {
        let bytes = [UInt8](bytes.prefix(sniffedByteCount))
        func starts(_ prefix: [UInt8], at offset: Int = 0) -> Bool {
            bytes.count >= offset + prefix.count && Array(bytes[offset..<offset + prefix.count]) == prefix
        }
        func ascii(_ string: String) -> [UInt8] { Array(string.utf8) }
        if starts([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return .png }
        if starts(ascii("GIF8")) { return .gif }
        if starts(ascii("%PDF")) { return .pdf }
        if starts(ascii("RIFF")), starts(ascii("WEBP"), at: 8) { return .webP }
        if starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return .tiff }
        if starts(ascii("ftyp"), at: 4), bytes.count >= 12 {
            let brand = Array(bytes[8..<12])
            if ["heic", "heix", "hevc", "heim", "heis", "mif1", "msf1"].map(ascii).contains(brand) { return .heic }
            if brand == ascii("avif") { return UTType("public.avif") }
        }
        return nil
    }

    /// Empty when the file can't be read.
    public static func firstBytes(of url: URL) -> Data {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return Data() }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: sniffedByteCount)) ?? Data()
    }

    /// `name`, or `name 2`, `name 3`… before its extension when that is taken.
    static func uniqueFileName(_ name: String, existing: Set<String>) -> String {
        guard existing.contains(name) else { return name }
        let base = (name as NSString).deletingPathExtension
        let fileExtension = (name as NSString).pathExtension
        var index = 2
        while true {
            let candidate = fileExtension.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(fileExtension)"
            if !existing.contains(candidate) {
                return candidate
            }
            index += 1
        }
    }
}
