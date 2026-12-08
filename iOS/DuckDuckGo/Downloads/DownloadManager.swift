//
//  DownloadManager.swift
//  DuckDuckGo
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import Common
import DDGError
import FoundationExtensions
import Foundation
import Core
import Persistence
import WebKit
import UniformTypeIdentifiers
import os.log

enum DownloadError: DDGError {
    case failedToGenerateUniqueFilename(underlying: Error)
    
    var errorDomain: String { "com.duckduckgo.downloads" }
        
    var errorCode: Int {
        switch self {
        case .failedToGenerateUniqueFilename:
            return 1
        }
    }
    
    var underlyingError: Error? {
        switch self {
        case .failedToGenerateUniqueFilename(underlying: let underlyingError):
            return underlyingError
        }
    }
    
    var description: String {
        switch self {
        case .failedToGenerateUniqueFilename:
            return "Failed to generate unique filename"
        }
    }
    
    /// Compares two DownloadError instances by their error type and underlying error.
    public static func == (lhs: DownloadError, rhs: DownloadError) -> Bool {
        switch (lhs, rhs) {
        case (.failedToGenerateUniqueFilename(let lhsError), .failedToGenerateUniqueFilename(let rhsError)):
            return String(describing: lhsError) == String(describing: rhsError)
        }
    }
}

protocol DownloadManaging {
    var downloadList: Set<Download> { get }
    var downloadsDirectoryFiles: [URL] { get throws }
    var downloadMetadataStore: DownloadMetadataStore? { get }
    func cancelDownload(_ download: Download)
    func cancelAllDownloads()
    func markAllDownloadsSeen()
    func startMonitoringDownloadsDirectoryChanges()
    func stopMonitoringDownloadsDirectoryChanges()
}

extension DownloadManaging {
    var downloadMetadataStore: DownloadMetadataStore? { nil }

    var hasUnseenActiveDownloads: Bool {
        // `.downloadStarted` is posted just before the session flips to running.
        downloadList.contains(where: \.isUnseenActiveDownload)
    }
}

private extension Download {
    var isUnseenActiveDownload: Bool {
        !temporary && !hasBeenSeenInDownloads
    }
}

extension DownloadManager {
    var hasDownloadsNeedingAttention: Bool {
        hasUnseenActiveDownloads || unseenDownloadsAvailable
    }

    var unseenDownloadsCount: Int {
        let unseenActiveDownloadsCount = downloadList.filter(\.isUnseenActiveDownload).count
        guard !unseenDownloadedFilenames.isEmpty else { return unseenActiveDownloadsCount }
        let downloadedFilenames = Set(((try? downloadsDirectoryFiles) ?? []).map(\.lastPathComponent))
        let unseenDownloadedFilesCount = unseenDownloadedFilenames.filter(downloadedFilenames.contains).count
        return unseenActiveDownloadsCount + unseenDownloadedFilesCount
    }
}

enum DownloadManagerStorageKeys: String, StorageKeyDescribing {
    case unseenDownloadedFilenames = "com-duckduckgo-ios-unseenDownloadedFilenames"
}

struct DownloadManagerKeys: StoringKeys {
    let unseenDownloadedFilenames = StorageKey<[String]>(DownloadManagerStorageKeys.unseenDownloadedFilenames)
}

class DownloadManager: DownloadManaging {

    struct UserInfoKeys {
        static let download = "com.duckduckgo.com.userInfoKey.download"
        static let error = "com.duckduckgo.com.userInfoKey.error"
    }

    private(set) var downloadList = Set<Download>()
    private let notificationCenter: NotificationCenter
    private var downloadsDirectoryMonitor: DirectoryMonitor?
    private let downloadsDirectoryHandler: DownloadsDirectoryHandling
    let downloadMetadataStore: DownloadMetadataStore?

    @UserDefaultsWrapper(key: .unseenDownloadsAvailable, defaultValue: false)
    private(set) var unseenDownloadsAvailable: Bool

    private let storage: any KeyedStoring<DownloadManagerKeys>

    private var unseenDownloadedFilenames: [String] {
        get { storage.unseenDownloadedFilenames ?? [] }
        set { storage.unseenDownloadedFilenames = newValue }
    }

    init(_ notificationCenter: NotificationCenter = NotificationCenter.default,
         downloadsDirectoryHandler: DownloadsDirectoryHandling = DownloadsDirectoryHandler(),
         downloadMetadataStore: DownloadMetadataStore? = nil,
         storage: (any KeyedStoring<DownloadManagerKeys>)? = nil) {
        self.notificationCenter = notificationCenter
        self.downloadsDirectoryHandler = downloadsDirectoryHandler
        self.downloadMetadataStore = downloadMetadataStore
        self.storage = if let storage { storage } else { UserDefaults.app.keyedStoring() }
    }

    func makeDownload(response: URLResponse,
                      suggestedFilename: String? = nil,
                      downloadSession: DownloadSession? = nil,
                      cookieStore: WKHTTPCookieStore? = nil,
                      temporary: Bool? = nil,
                      origin: DownloadOrigin? = nil) throws -> Download? {

        guard let metaData = try downloadMetaData(for: response, suggestedFilename: suggestedFilename),
              let url = response.url
        else { return nil }

        let temporaryFile: Bool
        if let temporary = temporary {
            temporaryFile = temporary
        } else {
            temporaryFile = FilePreviewHelper.canAutoPreviewMIMEType(metaData.mimeType)
        }

        let session: DownloadSession
        if let downloadSession = downloadSession {
            session = downloadSession
        } else {
            session = URLDownloadSession(metaData.url, cookieStore: cookieStore)
        }

        let download = Download(url: url,
                                filename: metaData.filename,
                                mimeType: metaData.mimeType,
                                temporary: temporaryFile,
                                downloadSession: session,
                                origin: origin,
                                delegate: self)

        downloadList.insert(download)
        return download
    }

    func makeDownload(navigationResponse: WKNavigationResponse,
                      suggestedFilename: String? = nil,
                      downloadSession: DownloadSession? = nil,
                      cookieStore: WKHTTPCookieStore? = nil,
                      temporary: Bool? = nil,
                      origin: DownloadOrigin? = nil) throws -> Download? {
        try makeDownload(response: navigationResponse.response,
                         suggestedFilename: suggestedFilename,
                         downloadSession: downloadSession,
                         cookieStore: cookieStore,
                         temporary: temporary,
                         origin: origin)
    }

    func downloadMetaData(for response: URLResponse, suggestedFilename: String? = nil) throws -> DownloadMetadata? {
        let filename = try filename(forSuggestedFilename: suggestedFilename ?? response.suggestedFilename,
                                mimeType: response.mimeType)
        return DownloadMetadata(response, filename: filename)
    }

    func startDownload(_ download: Download, completion: Download.Completion? = nil) {
        download.completionBlock = completion
        notificationCenter.post(name: .downloadStarted, object: nil, userInfo: [UserInfoKeys.download: download])
        download.start()
    }

    func cancelDownload(_ download: Download) {
        download.cancel()
    }

    func cancelAllDownloads() {
        downloadList.forEach { $0.cancel() }
    }

    func markAllDownloadsSeen() {
        let hadDownloadsNeedingAttention = hasDownloadsNeedingAttention
        downloadList
            .filter { !$0.temporary }
            .forEach { $0.hasBeenSeenInDownloads = true }
        unseenDownloadsAvailable = false
        unseenDownloadedFilenames = []
        if hadDownloadsNeedingAttention {
            notificationCenter.post(name: .downloadsSeen, object: nil, userInfo: nil)
        }
    }
    
    private func move(_ download: Download, toPath path: URL, recordMetadata: Bool) {
        guard let location = download.location else { return }
        do {
            let newPath = path.appendingPathComponent(download.filename)
            // Read the original file's identity before the destination can be replaced.
            let identity = recordMetadata ? downloadMetadataStore?.identityForRecording(at: location, origin: download.origin) : nil
            try? FileManager.default.removeItem(at: newPath)
            try FileManager.default.moveItem(at: location, to: newPath)
            download.location = newPath
            if let identity, case .regular(let siteDomain) = download.origin {
                downloadMetadataStore?.recordSavedDownload(at: newPath, identity: identity, sourceURL: download.url, siteDomain: siteDomain)
            }
        } catch {
            Logger.general.error("Error moving file to downloads directory: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func moveToDownloadDirectoryIfNeeded(_ download: Download, recordMetadata: Bool) {
        guard !download.temporary else { return }
        downloadsDirectoryHandler.createDownloadsDirectoryIfNeeded()
        move(download, toPath: downloadsDirectoryHandler.downloadsDirectory, recordMetadata: recordMetadata)
    }
}

// MARK: - Filename Methods

extension DownloadManager {

    private func convertToUniqueFilename(_ filename: String) throws -> String {
        let downloadingFilenames = Set(downloadList.map { $0.filename })
        let downloadedFilenames: Set<String>
        do {
            downloadedFilenames = Set(try downloadsDirectoryFiles.map { $0.lastPathComponent })
        } catch {
            Logger.general.error("Failed to generate unique filename: \(error.localizedDescription, privacy: .public)")
            throw DownloadError.failedToGenerateUniqueFilename(underlying: error)
        }
        let list = downloadingFilenames.union(downloadedFilenames)

        var fileExtension = downloadsDirectoryHandler.downloadsDirectory.appendingPathComponent(filename).pathExtension
        fileExtension = fileExtension.count > 0 ? ".\(fileExtension)" : ""

        let filePrefix = filename.dropping(suffix: fileExtension)

        var counter: Int = 0
        var newFilename: String

        repeat {
            newFilename = counter > 0 ? "\(filePrefix) \(counter)\(fileExtension)" : filename
            counter += 1
        } while list.contains(newFilename)

        return newFilename
    }

    private func filename(forSuggestedFilename suggestedFilename: String?, mimeType: String?) throws -> String {
        let filename = sanitizeFilename(suggestedFilename, mimeType: mimeType)
        return try convertToUniqueFilename(filename)
    }

    private func sanitizeFilename(_ originalFilename: String?, mimeType: String?) -> String {
        var filename = originalFilename ?? "unknown"

        if let mimeType = mimeType,
           let utType = UTType(mimeType: mimeType),
           UTType(filenameExtension: (filename as NSString).pathExtension) != utType,
           let pathExtension = utType.preferredFilenameExtension {
            filename.append("." + pathExtension)
        }

        let allowedCharacterSet = CharacterSet.alphanumerics.union(CharacterSet.punctuationCharacters)
        return filename.components(separatedBy: allowedCharacterSet.inverted).joined()
    }
}

// MARK: - Directory monitoring

extension DownloadManager {

    func startMonitoringDownloadsDirectoryChanges() {
        stopMonitoringDownloadsDirectoryChanges()

        downloadsDirectoryMonitor = DirectoryMonitor(directory: downloadsDirectoryHandler.downloadsDirectory)
        downloadsDirectoryMonitor?.delegate = self
        try? downloadsDirectoryMonitor?.start()
    }

    func stopMonitoringDownloadsDirectoryChanges() {
        downloadsDirectoryMonitor?.stop()
        downloadsDirectoryMonitor = nil
    }
}

extension DownloadManager: DownloadDelegate {
    func downloadDidFinish(_ download: Download, error: Error?) {
        moveToDownloadDirectoryIfNeeded(download, recordMetadata: error == nil)
        var userInfo: [AnyHashable: Any] = [UserInfoKeys.download: download]
        if let error = error {
            userInfo[UserInfoKeys.error] = error
        } else if !download.temporary && !download.hasBeenSeenInDownloads {
            unseenDownloadsAvailable = true
            // The Fire button keeps downloaded files, so it keeps the names of the unseen ones too.
            if !unseenDownloadedFilenames.contains(download.filename) {
                unseenDownloadedFilenames.append(download.filename)
            }
        }

        downloadList.remove(download)

        notificationCenter.post(name: .downloadFinished, object: nil, userInfo: userInfo)
    }
}

extension DownloadManager: DirectoryMonitorDelegate {
    func didChange(directoryMonitor: DirectoryMonitor, added: Set<URL>, removed: Set<URL>) {
        notificationCenter.post(name: .downloadsDirectoryChanged, object: nil, userInfo: nil)
    }
}

extension NSNotification.Name {
    static let downloadStarted: NSNotification.Name = Notification.Name(rawValue: "com.duckduckgo.notification.downloadStarted")
    static let downloadFinished: NSNotification.Name = Notification.Name(rawValue: "com.duckduckgo.notification.downloadFinished")
    static let downloadsDirectoryChanged: NSNotification.Name = Notification.Name(rawValue: "com.duckduckgo.notification.downloadsDirectoryChanged")
    static let downloadsSeen: NSNotification.Name = Notification.Name(rawValue: "com.duckduckgo.notification.downloadsSeen")
}


extension DownloadManager {
    var downloadsDirectoryFiles: [URL] {
        get throws {
            try downloadsDirectoryHandler.downloadsDirectoryFiles
        }
    }
    var downloadsDirectory: URL { downloadsDirectoryHandler.downloadsDirectory }
}
