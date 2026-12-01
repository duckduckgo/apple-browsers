//
//  SharedPDFHandoff.swift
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

import Foundation
import UniformTypeIdentifiers

public struct SharedPDFHandoff: Sendable {
    public static let queryPrefix = "shared-pdf/"
    private static let lifetime: TimeInterval = 60 * 60
    private let id: UUID

    private init(id: UUID) {
        self.id = id
    }

    public init?(query: String) {
        guard query.hasPrefix(Self.queryPrefix), let id = UUID(uuidString: String(query.dropFirst(Self.queryPrefix.count))) else {
            return nil
        }
        self.id = id
    }

    public var launchURL: URL {
        URL(string: AppDeepLinkSchemes.quickLink.appending(Self.queryPrefix + id.uuidString))!
    }

    public static func stage(from source: URL, suggestedName: String? = nil, isPDFRepresentation: Bool = false) throws -> Self? {
        let root = try sharedDirectory()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var cache = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try cache.setResourceValues(values)
        removeExpiredFiles(in: root)

        let handoff = Self(id: UUID())
        let directory = root.appendingPathComponent(handoff.id.uuidString, isDirectory: true)
        guard try copyPDF(from: source, to: directory, suggestedName: suggestedName, isPDFRepresentation: isPDFRepresentation) != nil else {
            return nil
        }
        return handoff
    }

    public func claim(into directory: URL) throws -> URL {
        let fileManager = FileManager.default
        let root = try Self.sharedDirectory()
        let stagedDirectory = root.appendingPathComponent(id.uuidString, isDirectory: true)
        guard let created = try stagedDirectory.resourceValues(forKeys: [.creationDateKey]).creationDate,
              Date().timeIntervalSince(created) <= Self.lifetime else {
            throw CocoaError(.fileNoSuchFile)
        }
        let contents = try fileManager.contentsOfDirectory(at: stagedDirectory, includingPropertiesForKeys: [.isRegularFileKey])
        guard contents.count == 1, let file = contents.first,
              file.pathExtension.lowercased() == "pdf", try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw CocoaError(.fileReadUnknown)
        }
        try fileManager.moveItem(at: stagedDirectory, to: directory)
        return directory.appendingPathComponent(file.lastPathComponent)
    }

    public static func removeExpiredFiles() {
        guard let root = try? sharedDirectory() else { return }
        removeExpiredFiles(in: root)
    }

    private static func sharedDirectory() throws -> URL {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "STATISTICS_APP_GROUP") as? String,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw CocoaError(.fileNoSuchFile)
        }
        return container.appendingPathComponent("Library/Caches/SharedPDFs", isDirectory: true)
    }

    private static func removeExpiredFiles(in directory: URL) {
        let fileManager = FileManager.default
        guard let entries = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey]) else { return }
        for entry in entries {
            guard let created = try? entry.resourceValues(forKeys: [.creationDateKey]).creationDate,
                  Date().timeIntervalSince(created) > lifetime else { continue }
            try? fileManager.removeItem(at: entry)
        }
    }

    public static func copyPDF(from source: URL, to directory: URL, suggestedName: String? = nil,
                               isPDFRepresentation: Bool = false) throws -> URL? {
        guard source.isFileURL else { return nil }
        let hasSecurityScope = source.startAccessingSecurityScopedResource()
        defer {
            if hasSecurityScope {
                source.stopAccessingSecurityScopedResource()
            }
        }

        guard isPDFRepresentation || source.pathExtension.lowercased() == "pdf"
                || (try? source.resourceValues(forKeys: [.contentTypeKey]).contentType?.conforms(to: .pdf)) == true else {
            return nil
        }

        let name = suggestedName.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0).lastPathComponent } ?? source.lastPathComponent
        let filename = (name as NSString).pathExtension.lowercased() == "pdf" ? name : name + ".pdf"
        let destination = directory.appendingPathComponent(filename)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            try coordinatedCopy(from: source, to: destination)
        } catch {
            try? fileManager.removeItem(at: directory)
            throw error
        }
        return destination
    }

    private static func coordinatedCopy(from source: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        var coordinationError: NSError?
        var copyResult: Result<Void, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: .withoutChanges, error: &coordinationError) { readableURL in
            copyResult = Result {
                guard try readableURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw CocoaError(.fileReadUnknown)
                }
                try fileManager.copyItem(at: readableURL, to: destination)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let copyResult else { throw CocoaError(.fileReadUnknown) }
        try copyResult.get()
    }
}
