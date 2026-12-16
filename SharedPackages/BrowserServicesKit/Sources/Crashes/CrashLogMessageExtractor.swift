//
//  CrashLogMessageExtractor.swift
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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
//
// Inspired by kstenerud/KSCrash
// https://github.com/kstenerud/KSCrash
//
//  Copyright (c) 2012 Karl Stenerud. All rights reserved.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall remain in place
// in this source code.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.
//

import Common
import FoundationExtensions
import CxxCrashHandler
import Foundation
import os.log

/// Collects crash diagnostic messages (NSException/C++ exception name, description and stack trace) and saves to file:
/// `applicationSupportDir/Diagnostics/2024-05-20T12:11:33Z-%pid%.log`
public struct CrashLogMessageExtractor {

    /// Structure representing an NSException/C++ diagnostic data file stored in the `Application Support/Diagnostics` directory.
    public struct CrashDiagnostic {

        // ""2024-05-22T08:17:23Z59070.log"
        static let fileNameRegex = regex(#"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:[+-][0-2]\d:[0-5]\d|Z))-(\d+)\.log$"#)

        public let url: URL
        public let timestamp: Date
        public let pid: pid_t

        /// Failable constructor parsing the provided file name to extract crash timestamp and pid from the provided NSException/C++ diagnostic data file URL.
        /// - Returns: `nil` if the provided file name doesn’t match the `2024-05-20T12:11:33Z-%pid%.log` format.
        init?(url: URL) {
            let fileName = url.lastPathComponent

            guard let match = Self.fileNameRegex.firstMatch(in: fileName, range: fileName.fullRange),
                  match.numberOfRanges >= 3 else { return nil }

            let dateNsRange = match.range(at: 1)
            let pidNsRange = match.range(at: 2)
            guard dateNsRange.location != NSNotFound, pidNsRange.location != NSNotFound,
                  let dateRange = Range(dateNsRange, in: fileName),
                  let pidRange = Range(pidNsRange, in: fileName),
                  let timestamp = ISO8601DateFormatter().date(from: String(fileName[dateRange])),
                  let pid = pid_t(fileName[pidRange])
            else { return nil }

            self.url = url
            self.timestamp = timestamp
            self.pid = pid
        }

        /// JSON-codable NSException/C++ diagnostic data container.
        public struct DiagnosticData: Codable {
            public let message: String
            public let stackTrace: [String]

            public var isEmpty: Bool {
                message.trimmingWhitespace().isEmpty && stackTrace.isEmpty
            }

            init(message: String, stackTrace: [String]) {
                self.message = message
                self.stackTrace = stackTrace
            }
        }

        /// Try reading diagnostic data from the diagnostics file URL.
        public func diagnosticData() throws -> DiagnosticData {
            do {
                let data = try Data(contentsOf: url)
                let dianosticData = try JSONDecoder().decode(DiagnosticData.self, from: data)
                return dianosticData
            } catch {
                Logger.general.error("😵 could not read contents of \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
                throw error
            }
        }
    }

    internal static var nextUncaughtExceptionHandler: NSUncaughtExceptionHandler?
    internal static var nextCppTerminateHandler: (() -> Void)!
    internal static var diagnosticsDirectory: URL!
    // Defensive guard against re-entrant calls to the terminate handler, e.g. if a
    // `std::terminate` is raised while we are already recording a crash.
    internal static var isHandlingTermination = false

    /// Install uncaught NSException and C++ exception handlers.
    /// - Parameters:
    ///   - swapCxaThrow: whether the `__cxa_throw` hook should be installed.
    /// - Note:
    ///   `__cxa_throw` is a method called under the hood when `throw MyCppException();` is executed.
    ///   It unwinds the stack to look for a `catch` handler to handle the thrown exception. If the handler can’t
    ///   be found, `std::terminate` is called, which crashes the app.
    ///
    ///   We use the `__cxa_throw` hook (or call it _swizzle_) to record the stack trace of the original place
    ///   where the exception was thrown and write it to the current NSThread dictionary.
    ///
    ///   If the exception causes app termination, we check the NSThread dictionary for the recorded stack trace
    ///   in our custom `std::terminate` handler that we install using `std::set_terminate` and save
    ///   the exception message and the stack trace to the _Diagnostics_ directory.
    ///
    ///   After the custom `NSUncaughtExceptionHandler` is done, we call the original uncaught exception
    ///   handler; after the custom `std::terminate` handler is done, we call the original `std::terminate`
    ///   handler, which causes the app termination.
    public static func setUp(swapCxaThrow: Bool = true) {
        prepareDiagnosticsDirectory()

        // Set unhandled NSException handler
        nextUncaughtExceptionHandler = NSGetUncaughtExceptionHandler()
        NSSetUncaughtExceptionHandler(handleException)
        // Set unhandled C++ exception handler
        nextCppTerminateHandler = SetCxxExceptionTerminateHandler(handleTerminateOnCxxException)
        // Swap C++ `throw` to collect stack trace when throw happens
        if swapCxaThrow {
            CxaThrowSwapper.swapCxaThrow(with: captureStackTrace)
        }
    }

    /// create App Support/Diagnostics folder
    private static func prepareDiagnosticsDirectory() {
        let fm = FileManager.default
        let diagnosticsUrl = fm.diagnosticsDirectory
        try? fm.createDirectory(at: diagnosticsUrl, withIntermediateDirectories: true)
        Self.diagnosticsDirectory = diagnosticsUrl

        // clean-up log files older than a week
        let weekAgo = Date.weekAgo
        for fileName in (try? fm.contentsOfDirectory(atPath: diagnosticsUrl.path)) ?? [] {
            let fileUrl = diagnosticsUrl.appending(fileName)
            let timestamp = CrashDiagnostic(url: fileUrl)?.timestamp ?? .distantPast

            if timestamp <= weekAgo {
                try? fm.removeItem(at: fileUrl)
            }
        }
    }

    let fileManager: FileManager
    let diagnosticsDirectory: URL
    let dateProvider: () -> Date

    public init(fileManager: FileManager? = nil, diagnosticsDirectory: URL? = nil, dateProvider: @escaping () -> Date = Date.init) {
        self.fileManager = fileManager ?? .default
        self.diagnosticsDirectory = diagnosticsDirectory ?? Self.diagnosticsDirectory ?? self.fileManager.diagnosticsDirectory
        self.dateProvider = dateProvider
    }

    /// Write exception diagnostics as JSON data, including the exception name, reason, and `userInfo` dictionary,
    /// to `applicationSupportDir/Diagnostics/2024-05-20T12:11:33Z-%pid%.log`.
    /// - Note: Data sanitization is applied to clean up any potential filename or email occurrences.
    func writeDiagnostic(for exception: NSException) throws {
        // collect exception diagnostics data
        let message = (
            [
                "\(exception.name.rawValue): \(exception.reason?.sanitized() /* clean-up possible filenames and emails */ ?? "")"
            ]
            + (exception.userInfo ?? [:]).map { "\($0.key): " + "\($0.value)".sanitized() }
        ).joined(separator: "\n")
        let diagnosticData = CrashLogMessageExtractor.CrashDiagnostic.DiagnosticData(message: message, stackTrace: exception.callStackSymbols)
        Logger.general.log("😵 crashing on: \(message, privacy: .public)")

        // save crash log with `2024-05-20T12:11:33Z-%pid%.log` file name format
        let date = dateProvider()
        let timestamp = ISO8601DateFormatter().string(from: date)
        let fileName = "\(timestamp)-\(ProcessInfo().processIdentifier).log"
        let fileURL = diagnosticsDirectory.appendingPathComponent(fileName)

        try JSONEncoder().encode(diagnosticData).write(to: fileURL)
    }

    /// How far the crash time reported by a crash reporter may be from the diagnostic file timestamp.
    static let crashTimestampTolerance: TimeInterval = 30
    /// The diagnostic file is written right *before* the process aborts and its name is truncated to whole seconds,
    /// so the file timestamp may precede the real crash time by a little more than a second.
    static let diagnosticFileTimestampSlack: TimeInterval = 2
    /// How long before the crash report timestamp the diagnostic of a known pid may have been written. ReportCrash
    /// writes the report (and its timestamp) after the crash: 0-23 s in 383 local reports, minutes on a loaded host.
    /// The bound lets a late report keep its pid match while a reused pid cannot pick up an old diagnostic.
    static let maxCrashReportDelay: TimeInterval = 60 * 60
    /// `MXDiagnosticPayload.timeStampBegin` is the time MetricKit processed the crash report truncated to the minute
    /// (a crash at 12:48:47 reported right away is 12:48:00), so the diagnostic file written before that is never
    /// newer than the end of that minute.
    static let metricKitReportMinute: TimeInterval = 60

    /// Find saved crash diagnostics message for a macOS crash report (`.ips`/`.crash`).
    /// - Parameters:
    ///   - timestamp: time the crash report was written, after the crash.
    ///   - pid: PID of the *crashed* process, if known.
    /// - Returns: when `pid` is known, the diagnostic written by that process up to `maxCrashReportDelay` before
    ///   `timestamp` (or `crashTimestampTolerance` after it), else `nil`: a crash that did not go through the
    ///   exception handlers (e.g. `fatalError`) writes no diagnostic and must not get the one of another process
    ///   crashed shortly before, nor one of a process that had the same pid long ago. When `pid` is unknown, the
    ///   diagnostic closest to `timestamp` within `crashTimestampTolerance` (plus `diagnosticFileTimestampSlack`
    ///   before it). When `timestamp` is unknown, the latest diagnostic of `pid`.
    public func crashDiagnostic(for timestamp: Date?, pid: pid_t?) -> CrashDiagnostic? {
        guard timestamp != nil || pid != nil, let crashLogs = loadCrashDiagnostics() else { return nil }

        // the pid identifies the crashed process, the time window only bounds how old its diagnostic may be
        var candidates = crashLogs.filter { pid == nil || $0.pid == pid }
        if let timestamp {
            let lookback = pid == nil ? Self.crashTimestampTolerance + Self.diagnosticFileTimestampSlack : Self.maxCrashReportDelay
            let window = -lookback...Self.crashTimestampTolerance
            candidates = candidates.filter { window.contains($0.timestamp.timeIntervalSince(timestamp)) }
        }
        // closest to the crash time first (when known), latest first otherwise
        func distance(_ log: CrashDiagnostic) -> TimeInterval {
            timestamp.map { abs(log.timestamp.timeIntervalSince($0)) } ?? 0
        }
        candidates = candidates.sorted {
            let (d0, d1) = (distance($0), distance($1))
            return d0 != d1 ? d0 < d1 : $0.timestamp > $1.timestamp
        }

        return logLookupResult(candidates.first, timestamp: timestamp, pid: pid)
    }

    /// Find saved crash diagnostics message for an `MXCrashDiagnostic` report.
    ///
    /// `MXDiagnosticPayload.timeStampBegin` is the time MetricKit processed the crash report truncated to the minute,
    /// which is usually seconds after the crash but can be minutes on a slow host. `MXCrashDiagnostic.metaData.pid`
    /// is the PID of the crashed process (or of the app launched before the report was processed, if any).
    ///
    /// Only diagnostics written no later than the end of the report minute are considered:
    /// 1. the one written by `pid` in the report minute or up to `crashTimestampTolerance` before it,
    /// 2. the latest one written by `pid` (the report was processed later than that),
    /// 3. the oldest one written in the report minute or up to `crashTimestampTolerance` before it. This is the only
    ///    step used when `pid` is unknown, and when `pid` is the PID of an app launched before the report was
    ///    processed, which wrote no diagnostic of its own.
    /// - Parameters:
    ///   - reportTimestamp: `MXDiagnosticPayload.timeStampBegin`.
    ///   - pid: `MXCrashDiagnostic.metaData.pid`, if known.
    public func crashDiagnostic(forMetricKitReportAt reportTimestamp: Date, pid: pid_t?) -> CrashDiagnostic? {
        let crashLogs = (loadCrashDiagnostics() ?? [])
            .filter { $0.timestamp.timeIntervalSince(reportTimestamp) < Self.metricKitReportMinute }
            .sorted { $0.timestamp < $1.timestamp }
        let earliest = -(Self.crashTimestampTolerance + Self.diagnosticFileTimestampSlack)
        let inReportMinute = crashLogs.filter { $0.timestamp.timeIntervalSince(reportTimestamp) >= earliest }

        let crashLog = inReportMinute.first { $0.pid == pid }
            ?? crashLogs.last { $0.pid == pid }
            ?? inReportMinute.first
        return logLookupResult(crashLog, timestamp: reportTimestamp, pid: pid)
    }

    private func loadCrashDiagnostics() -> [CrashDiagnostic]? {
        let fileNames = try? fileManager.contentsOfDirectory(atPath: diagnosticsDirectory.path)
        return fileNames?.compactMap { CrashDiagnostic(url: diagnosticsDirectory.appending($0)) }
    }

    private func logLookupResult(_ crashLog: CrashDiagnostic?, timestamp: Date?, pid: pid_t?) -> CrashDiagnostic? {
        let timestampDescription = timestamp.map { ISO8601DateFormatter().string(from: $0) } ?? "<nil>"
        guard let crashLog else {
            Logger.general.log("😵 no crash logs found for \(timestampDescription, privacy: .public)/\(pid ?? 0)")
            return nil
        }
        Logger.general.log("😵 found crash log \(crashLog.url.lastPathComponent, privacy: .public) for \(timestampDescription, privacy: .public)/\(pid ?? 0)")
        return crashLog
    }

}

// `std::terminate` C++ unhandled exception handler — C callback registered via SetCxxExceptionTerminateHandler.
private func handleTerminateOnCxxException() {
    CrashLogMessageExtractor.handleCxxTerminate()
}

extension CrashLogMessageExtractor {
    /// Body of the `std::terminate` handler, separated so it can be exercised in tests.
    ///
    /// - Note: libc++abi calls `__cxa_begin_catch` on the uncaught exception before invoking the
    ///   terminate handler, so `throw;` inside `currentCxxException` is a regular rethrow that is
    ///   caught there (verified by `CrashLogMessageExtractorTests` on macOS and iOS).
    ///   The `isHandlingTermination` flag is purely defensive: if anything in this handler
    ///   raises `std::terminate` again, the re-entrant call skips crash recording and goes
    ///   straight to the next handler instead of recursing.
    ///
    /// - Important: This handler is also on the stack for every uncaught *NSException*, because
    ///   libobjc's `_objc_terminate` runs as our `nextCppTerminateHandler`. In those crash reports
    ///   `handleCxxTerminate` is merely the topmost in-app frame, not the cause; the real culprit is
    ///   below `__cxa_rethrow`/`objc_exception_rethrow` and the exception reason is attached by
    ///   `handleException` via the `NSUncaughtExceptionHandler` path.
    internal static func handleCxxTerminate() {
        guard !isHandlingTermination else {
            nextCppTerminateHandler()
            return
        }
        isHandlingTermination = true

        // Convert C++ exception to NSException (with name, description and the throw site stack trace
        // if the `__cxa_throw` hook is installed) and save its diagnostics.
        //
        // The synthesized exception must not be passed to `nextUncaughtExceptionHandler`: it was never
        // raised, so its `callStackReturnAddresses` is nil and AppKit‘s `NSApplicationUncaughtExceptionHandler`
        // aborts on `Assertion failed: (callStackReturnAddresses)` in `-[NSException(HIServices) hashString]`,
        // replacing the original C++ termination in the crash report.
        if let exception: NSException = NSException.currentCxxException() {
            recordException(exception)
        }
        // default handler
        nextCppTerminateHandler()
    }
}

private func recordException(_ exception: NSException) {
    Logger.general.error("Trapped exception \(exception)")

    try? CrashLogMessageExtractor().writeDiagnostic(for: exception)
}

// NSUncaughtExceptionHandler
private func handleException(_ exception: NSException) {
    recordException(exception)

    // default handler
    CrashLogMessageExtractor.nextUncaughtExceptionHandler?(exception)
}

/// Throw test C++ exception – used for debug purpose
public func throwTestCppException() {
    _throwTestCppException("This a test C++ exception")
}
