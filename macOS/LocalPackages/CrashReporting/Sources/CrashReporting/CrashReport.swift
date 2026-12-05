//
//  CrashReport.swift
//
//  Copyright © 2021 DuckDuckGo. All rights reserved.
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
import FoundationExtensions
import Crashes
import CrashReportingShared
import Foundation
import MetricKit

protocol CrashReport: CrashReportPresenting {
    static var fileExtension: String { get }

    var url: URL { get }
    var contentData: Data? { get }
    var appVersion: String? { get }
    var bundleID: String? { get }

    /// The date the crash report file was created, used as a proxy for when the crash occurred.
    var creationDate: Date? { get }

    /// `true` when the report is a non-fatal diagnostic filed via `os_log_fault` rather than a crash.
    /// The process kept running, so these must not be counted, uploaded, or prompted for as crashes.
    var isSimulated: Bool { get }
}

final class LegacyCrashReport: CrashReport {

    static let fileExtension = "crash"

    private static let headerItemsToFilter = [
        "Anonymous UUID:",
        "Sleep/Wake UUID:"
    ]
    private static let pidRegex = regex(#"^Process:.*\[(\d+)\]$"#)
    private static let timestampRegex = regex(#"Date\/Time:\s+(.+)\s*$"#)
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS Z"
        return formatter
    }()

    let url: URL
    private let fileManager: FileManager
    private let crashLogMessageExtractor: CrashLogMessageExtractor?

    init(url: URL, fileManager: FileManager = .default, crashLogMessageExtractor: CrashLogMessageExtractor? = nil) {
        self.url = url
        self.fileManager = fileManager
        self.crashLogMessageExtractor = crashLogMessageExtractor
    }

    lazy var content: String? = {
        guard let data = fileManager.contents(atPath: url.path),
              var fileContents = String(data: data, encoding: .utf8)?
            .components(separatedBy: "\n")
            .filter({ line in
                for headerItemToFilter in Self.headerItemsToFilter where line.hasPrefix(headerItemToFilter) {
                    return false
                }
                return true
            })
            .joined(separator: "\n") else { return nil }

        // prepend crash log message if loaded
        let pid = fileContents.firstMatch(of: Self.pidRegex)?.range(at: 1, in: fileContents).flatMap { pid_t(fileContents[$0]) }
        let timestamp = fileContents.firstMatch(of: Self.timestampRegex)?.range(at: 1, in: fileContents).flatMap {
            Self.dateFormatter.date(from: String(fileContents[$0]))
        }
        if let diagnostic = try? (crashLogMessageExtractor ?? CrashLogMessageExtractor()).crashDiagnostic(for: timestamp, pid: pid)?.diagnosticData(), !diagnostic.isEmpty,
           let message = try? JSONEncoder().encode(diagnostic).utf8String()?.replacingOccurrences(of: "\n", with: "\\n") {
            fileContents = "Message: " + message + "\n" + fileContents
        }

        return fileContents
    }()

    var contentData: Data? {
        content?.data(using: .utf8)
    }

    let appVersion: String? = nil
    let bundleID: String? = nil

    // `os_log_fault` diagnostics are only ever written in the JSON (`.ips`) format.
    let isSimulated = false

    var creationDate: Date? { fileManager.fileCreationDate(url: url) }
}

final class JSONCrashReport: CrashReport {

    static let fileExtension = "ips"

    private static let headerItemsToFilter = [
        "sleepWakeUUID",
        "deviceIdentifierForVendor",
        "rolloutId"
    ]
    private static let pidRegex = regex(#""pid"\s*:\s*(\d+)(?:,|$)"#)
    private static let timestampRegex = regex(#""timestamp"\s*:\s*"([^"]+)""#)
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
        return formatter
    }()

    let url: URL
    private let fileManager: FileManager
    private let crashLogMessageExtractor: CrashLogMessageExtractor?

    init(url: URL, fileManager: FileManager = .default, crashLogMessageExtractor: CrashLogMessageExtractor? = nil) {
        self.url = url
        self.fileManager = fileManager
        self.crashLogMessageExtractor = crashLogMessageExtractor
    }

    lazy var content: String? = {
        guard let data = fileManager.contents(atPath: url.path),
              var fileContents = String(data: data, encoding: .utf8) else { return nil }

        for itemToFilter in Self.headerItemsToFilter {
            let patternToReplace = "\"\(itemToFilter)\"\\s*:\\s*\"[^\"]*\""
            let redactedKeyValuePair = "\"\(itemToFilter)\":\"<removed>\""

            fileContents = fileContents.replacingOccurrences(of: patternToReplace, with: redactedKeyValuePair, options: .regularExpression)
        }

        // append crash log message and stack trace if loaded
        let pid = fileContents.firstMatch(of: Self.pidRegex)?.range(at: 1, in: fileContents).flatMap { pid_t(fileContents[$0]) }
        let timestamp = fileContents.firstMatch(of: Self.timestampRegex)?.range(at: 1, in: fileContents).flatMap {
            Self.dateFormatter.date(from: String(fileContents[$0]))
        }
        if let diagnostic = try? (crashLogMessageExtractor ?? CrashLogMessageExtractor()).crashDiagnostic(for: timestamp, pid: pid)?.diagnosticData(), !diagnostic.isEmpty,
           let json = try? JSONEncoder().encode(diagnostic).utf8String()?.trimmingCharacters(in: CharacterSet(charactersIn: "{}")),
           let openBraceIdx = fileContents.firstIndex(of: "{") {
            // insert `"message": "…", "stackTrace": […],` json part after the first `{` in the report
            fileContents.insert(contentsOf: json + ",", at: fileContents.index(after: openBraceIdx))
        }

        return fileContents
    }()

    var contentData: Data? {
        content?.data(using: .utf8)
    }

    private lazy var headerJSON: [String: Any]? = {
        guard let content,
              let header = content.split(separator: "\n").first,
              let headerData = header.data(using: .utf8),
              let headerJSON = try? JSONSerialization.jsonObject(with: headerData, options: []) as? [String: Any] else {
            return nil
        }
        return headerJSON
    }()

    var bundleID: String? {
        headerJSON?["bundleID"] as? String
    }

    var appVersion: String? {
        guard let version = headerJSON?["app_version"] as? String, !version.isEmpty else {
            return nil
        }
        return version
    }

    // Written as `"is_simulated":1`; NSNumber also accepts a boolean should the type ever change.
    var isSimulated: Bool {
        (headerJSON?["is_simulated"] as? NSNumber)?.boolValue ?? false
    }

    var creationDate: Date? { fileManager.fileCreationDate(url: url) }
}
