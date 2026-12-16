//
//  CrashCollection.swift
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

import Foundation
import MetricKit
import Persistence
import os.log
import Common
import FoundationExtensions

public enum CrashCollectionPlatform {
    case iOS, macOS, macOSAppStore

    var userAgent: String {
        switch self {
        case .iOS:
            return "ddg_ios"
        case .macOS:
            return "ddg_mac"
        case .macOSAppStore:
            return "ddg_mac_appstore"
        }
    }
}

public enum CrashReportPixelParameter: String {
    case appVersion
    case code
    case type
    case signal
    case first
    case bundle
    case terminationReason
    case watchdogEvent
    case watchdogLimit
    case processVisibility
    case watchdogVisibility
}

@available(iOSApplicationExtension, unavailable)
@available(iOS 13, *)
public final class CrashCollection {

    /// Crash reports whose crash occurred more than this long ago are excluded from crash pixels.
    ///
    /// This prevents old crashes from skewing crash metrics and causing false alarms.
    /// Such reports are still uploaded to Sentry, only pixel reporting is affected.
    public static let maxCrashReportAgeForPixels: TimeInterval = .days(7)

    public init(crashReportSender: CrashReportSending,
                crashCollectionStorage: KeyValueStoring = UserDefaults.standard) {
        self.crashHandler = CrashHandler()
        self.crashSender = crashReportSender
        self.crashCollectionStorage = crashCollectionStorage
        self.crcidManager = CRCIDManager(store: crashCollectionStorage)
    }

    public func start(didFindCrashReports: @escaping (_ pixelParameters: [[CrashReportPixelParameter: String]], _ payloads: [Data], _ uploadReports: @escaping () -> Void) -> Void) {
        start(process: { payloads in
            payloads.map { $0.jsonRepresentation() }
        }, didFindCrashReports: didFindCrashReports)
    }

    /// Start `MXDiagnostic` (App Store) crash processing with callbacks called when crash data is found
    /// - Parameters:
    ///   - process: callback preprocessing `MXDiagnosticPayload` Array and returning processed JSON Data Array to be uploaded
    ///   - didFindCrashReports: callback called after payload preprocessing is finished.
    ///     Provides processed JSON data to be presented to the user and Pixel parameters to fire a crash Pixel.
    ///     `uploadReports` callback is used when the user accepts uploading the crash report and starts crash upload to the server.
    public func start(process: @escaping ([MXDiagnosticPayload]) -> [Data],
                      didFindCrashReports: @escaping (_ pixelParameters: [[CrashReportPixelParameter: String]],
                                                      _ payloads: [Data],
                                                      _ uploadReports: @escaping () -> Void) -> Void,
                      didFinishHandlingResponse: @escaping (() -> Void) = {}) {
        crashHandler.crashDiagnosticsPayloadHandler = { payloads in
            Logger.general.log("😵 loaded \(payloads.count, privacy: .public) diagnostic payloads")

            let first = self.isFirstCrash

            // Exclude crash reports older than `maxCrashReportAgeForPixels` from crash pixels to
            // avoid skewing metrics with stale crashes. Uploads (`process` below) are unaffected.
            let pixelReportingCutoffDate = Date().addingTimeInterval(-Self.maxCrashReportAgeForPixels)
            let pixelParameters = payloads
                .filter { $0.timeStampBegin >= pixelReportingCutoffDate }
                .compactMap(\.crashDiagnostics)
                .flatMap { $0 }
                .map { diagnostic in

                    var params: [CrashReportPixelParameter: String] = [
                        .appVersion: "\(diagnostic.applicationVersion).\(diagnostic.metaData.applicationBuildVersion)",
                        .code: "\(diagnostic.exceptionCode ?? -1)",
                        .type: "\(diagnostic.exceptionType ?? -1)",
                        .signal: "\(diagnostic.signal ?? -1)",
                    ]
                    params.merge(Self.terminationReasonPixelParameters(from: diagnostic.terminationReason)) { current, _ in current }
                    if first {
                        params[.first] = "1"
                    }

                    let metadataJSON = try? JSONSerialization.jsonObject(with: diagnostic.metaData.jsonRepresentation()) as? [String: Any]
                    params[.bundle] = metadataJSON?["bundleIdentifier"] as? String
                    return params
                }

            // Only consume the first-crash flag once we've actually reported a crash pixel, so a
            // batch of exclusively stale (age-filtered) crashes doesn't clear it before an in-window
            // crash is reported.
            if !pixelParameters.isEmpty {
                self.isFirstCrash = false
            }

            // Only process crash diagnostics
            let processedData = process(payloads.filter({ $0.crashDiagnostics?.isEmpty == false }))

            didFindCrashReports(pixelParameters, processedData) {
                Task {
                    for payload in processedData {
                        // Note: It's important that we submit crashes to our service one by one.  CRCIDs are assigned (or potentially expired
                        // and updated with a new one) in response to a call to crash.js, and making multiple calls in parallel would mean
                        // the server may assign several CRCIDs to a single client in rapid succession.
                        let result =  await self.crashSender.send(payload, crcid: self.crcidManager.crcid)
                        self.crcidManager.handleCrashSenderResult(result: result.result, response: result.response)
                    }
                    didFinishHandlingResponse()
                }
            }
        }

        MXMetricManager.shared.add(crashHandler)
    }

    /// Start `MXDiagnostic` (App Store) crash processing with `didFindCrashReports` callback called when crash data is found and processed.
    /// This method collects additional NSException/C++ exception data (message and stack trace) saved by `CrashLogMessageExtractor` and attaches it to payloads.
    /// - Parameters:
    ///   - callStackDepthLimit: Nesting limit of the call stack in the report. Used to prevent excessive recursion during JSON write. Pass `nil` to disable limiting.
    ///   - didFindCrashReports: callback called after payload preprocessing is finished.
    ///     Provides processed JSON data to be presented to the user and Pixel parameters to fire a crash Pixel.
    ///     `uploadReports` callback is used when the user accepts uploading the crash report and starts crash upload to the server.
    public func startAttachingCrashLogMessages(callStackDepthLimit: Int? = nil, didFindCrashReports: @escaping (_ pixelParameters: [[CrashReportPixelParameter: String]], _ payloads: [Data], _ uploadReports: @escaping () -> Void) -> Void) {
        start(process: { payloads in
            payloads.compactMap { payload in
                var dict = payload.dictionaryRepresentation()

                // The `MXDiagnostic` payload may not include `crashDiagnostics`, but may instead contain `cpuExceptionDiagnostics`,
                // `diskWriteExceptionDiagnostics`, or `hangDiagnostics`.
                // For now, we are ignoring these.
                if var crashDiagnostics = dict["crashDiagnostics"] as? [[AnyHashable: Any]], !crashDiagnostics.isEmpty {
                    var crashDiagnosticsDict = crashDiagnostics[0]

                    if let depthLimit = callStackDepthLimit,
                       let callStackTree = crashDiagnosticsDict["callStackTree"] as? [AnyHashable: Any] {
                        crashDiagnosticsDict["callStackTree"] = Self.limitCallStackTreeDepth(callStackTree, maxDepth: depthLimit)
                    }
                    var diagnosticMetaDataDict = crashDiagnosticsDict["diagnosticMetaData"] as? [AnyHashable: Any] ?? [:]
                    var objCexceptionReason = diagnosticMetaDataDict["objectiveCexceptionReason"] as? [AnyHashable: Any] ?? [:]

                    var exceptionMessage = (objCexceptionReason["composedMessage"] as? String)?.sanitized()
                    var stackTrace: [String]?

                    // Look up for NSException/C++ exception diagnostics data (name, reason, `userInfo` dictionary, stack trace)
                    // by searching for the related crash diagnostics file using the report time and the crashed process PID.
                    // The stored data was sanitized to remove any potential filename or email occurrences.
                    let pid = (diagnosticMetaDataDict["pid"] as? NSNumber)?.int32Value
                    if Self.canBeUncaughtExceptionCrash(signal: diagnosticMetaDataDict["signal"] as? Int),
                       let diagnostic = try? CrashLogMessageExtractor().crashDiagnostic(forMetricKitReportAt: payload.timeStampBegin, pid: pid)?.diagnosticData(), !diagnostic.isEmpty {
                        // append the loaded crash diagnostics message if the `MXDiagnostic` already contains one
                        if let existingMessage = exceptionMessage, !existingMessage.isEmpty {
                            exceptionMessage = existingMessage + "\n\n---\n\n" + diagnostic.message
                        } else {
                            // set the loaded diagnostics message in place of the original `MXDiagnostic` exceptionMessage if none exists
                            exceptionMessage = diagnostic.message
                        }
                        stackTrace = diagnostic.stackTrace
                    }

                    /** Rebuild the original `MXDiagnostic` JSON with appended crash diagnostics:
                    ```
                     {
                       "crashDiagnostics": [
                         {
                           "callStackTree": { ... },
                           "diagnosticMetaData": {
                             "appVersion": "1.95.0",
                             "objectiveCexceptionReason": {
                               "composedMessage": "NSTableViewException: Row index 9223372036854775807 out of row range (numberOfRows: 0)",
                               "stackTrace": [
                                 "0   CoreFoundation                      0x00000001930072ec __exceptionPreprocess + 176",
                                 "1   libobjc.A.dylib                     0x0000000192aee788 objc_exception_throw + 60",
                                 "2   AppKit                              0x00000001968dc20c -[NSTableRowData _availableRowViewWhileUpdatingAtRow:] + 0,",
                                 ...
                               ]
                             },
                             ...
                           }
                         }
                       ],
                       "timeStampBegin": "2024-07-05 14:10:00",
                     }
                    ``` */
                    objCexceptionReason["composedMessage"] = exceptionMessage
                    objCexceptionReason["stackTrace"] = stackTrace
                    diagnosticMetaDataDict["objectiveCexceptionReason"] = objCexceptionReason
                    crashDiagnosticsDict["diagnosticMetaData"] = diagnosticMetaDataDict
                    crashDiagnostics[0] = crashDiagnosticsDict
                    dict["crashDiagnostics"] = crashDiagnostics
                }

                guard JSONSerialization.isValidJSONObject(dict) else {
                    assertionFailure("Invalid JSON object: \(dict)")
                    return nil
                }

                let writeOptions: JSONSerialization.WritingOptions = [.prettyPrinted]

                return try? JSONSerialization.data(withJSONObject: dict, options: writeOptions)
            }

        }, didFindCrashReports: didFindCrashReports)
    }

    public func clearCRCID() {
        self.crcidManager.crcid = nil
    }

    var isFirstCrash: Bool {
        get {
            crashCollectionStorage.object(forKey: Const.firstCrashKey) as? Bool ?? true
        }

        set {
            crashCollectionStorage.set(newValue, forKey: Const.firstCrashKey)
        }
    }

    let crashHandler: CrashHandler
    let crashSender: CrashReportSending
    let crashCollectionStorage: KeyValueStoring
    let crcidManager: CRCIDManager

    // MARK: - Termination Reason

    private static let terminationReasonRegex = try? NSRegularExpression(
        pattern: #"Namespace\s+([A-Za-z0-9_]{1,32}),\s*Code\s+(0x[0-9A-Fa-f]{1,16}|[0-9]{1,20})"#
    )
    private static let runningBoardTerminationReasonRegex = try? NSRegularExpression(
        pattern: #"RBSTerminateContext\|\s*domain:([0-9]{1,10})\s+code:(0x[0-9A-Fa-f]{1,16}|[0-9]{1,20})"#
    )
    private static let watchdogLimitRegex = try? NSRegularExpression(pattern: #"exhausted (.{1,40}?) time allowance"#)
    private static let watchdogEventRegex = lineValueRegex(for: "WatchdogEvent")
    private static let processVisibilityRegex = lineValueRegex(for: "ProcessVisibility")
    private static let watchdogVisibilityRegex = lineValueRegex(for: "WatchdogVisibility")

    private static let watchdogEventCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz-")
    private static let visibilityCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz")

    /// The values the crash pixels report by name, taken from iOS and macOS production crash pixels.
    /// Keep in sync with the enums in the iOS and macOS pixel definitions.
    static let knownWatchdogEvents: Set<String> = ["scene-create", "scene-update", "process-exit", "process-launch"]
    /// "unknown" is a value the OS itself reports for ProcessVisibility.
    static let knownVisibilities: Set<String> = ["background", "foreground", "unknown"]

    /// Builds the termination reason pixel parameters from an `MXCrashDiagnostic.terminationReason`.
    ///
    /// Only values from known lists are kept, so free text from the OS (bundle identifiers,
    /// scene identifiers, PIDs) never reaches the pixel. Each parameter is "-1" when the
    /// termination reason doesn't contain it, "unknown" when it's present but can't be parsed,
    /// and "other" when it parses but isn't in the parameter's known list.
    static func terminationReasonPixelParameters(from terminationReason: String?) -> [CrashReportPixelParameter: String] {
        guard let terminationReason, !terminationReason.isEmpty else {
            return [
                .terminationReason: "-1",
                .watchdogEvent: "-1",
                .watchdogLimit: "-1",
                .processVisibility: "-1",
                .watchdogVisibility: "-1"
            ]
        }

        return [
            .terminationReason: pixelTerminationReason(from: terminationReason),
            .watchdogEvent: validatedToken(firstCapture(of: watchdogEventRegex, in: terminationReason),
                                           allowedCharacters: watchdogEventCharacters,
                                           knownValues: knownWatchdogEvents),
            .watchdogLimit: pixelWatchdogLimit(from: terminationReason),
            .processVisibility: validatedToken(firstCapture(of: processVisibilityRegex, in: terminationReason),
                                               allowedCharacters: visibilityCharacters,
                                               knownValues: knownVisibilities),
            .watchdogVisibility: validatedToken(firstCapture(of: watchdogVisibilityRegex, in: terminationReason),
                                                allowedCharacters: visibilityCharacters,
                                                knownValues: knownVisibilities)
        ]
    }

    /// The termination reasons the crash pixels report by name, taken from iOS and macOS production crash pixels.
    /// Keep in sync with the `terminationReason` enum in the iOS and macOS pixel definitions.
    static let knownPixelTerminationReasons: Set<String> = [
        // RunningBoard format (domain 10 is the watchdog domain)
        "domain10_0x8badf00d",       // watchdog timeout ("ate bad food")
        "domain10_0x2bad45ec",       // unsafe work while the device was locked
        "domain10_0x4badca11",
        "domain10_0xc00010ff",       // thermal ("cool off")
        // Namespace format
        "springboard_0x8badf00d",    // watchdog timeout, older iOS versions
        "runningboard_0xdead10cc",   // held a file or SQLite lock while suspended
        "runningboard_0xd00d2bad",
        "foundation_0x1",
        "codesigning_0x2",
        "libsystem_0x2",
        "objc_0x1",
        "signal_0x4",                // SIGILL
        "signal_0x5",                // SIGTRAP
        "signal_0x6",                // SIGABRT
        "signal_0xa",                // SIGBUS
        "signal_0xb"                 // SIGSEGV
    ]

    /// Reduces an `MXCrashDiagnostic.terminationReason` to its namespace and code. Two formats are supported:
    /// - "Namespace SPRINGBOARD, Code 0x8badf00d, scene-update watchdog transgression" becomes "springboard_0x8badf00d".
    /// - "<RBSTerminateContext| domain:10 code:0x8BADF00D explanation:…>" becomes "domain10_0x8badf00d".
    ///
    /// Only values in `knownPixelTerminationReasons` are reported, so free text from the OS never reaches the pixel.
    ///
    /// - Returns: The reduced reason when it's in `knownPixelTerminationReasons`, "other" when it parses but isn't,
    ///   "-1" when the crash has no termination reason, and "unknown" when it can't be parsed.
    static func pixelTerminationReason(from terminationReason: String?) -> String {
        guard let terminationReason, !terminationReason.isEmpty else { return "-1" }

        let reduced: String
        if case let (namespace, code)? = firstTwoCaptures(of: terminationReasonRegex, in: terminationReason) {
            reduced = "\(namespace)_\(code)".lowercased()
        } else if case let (domain, code)? = firstTwoCaptures(of: runningBoardTerminationReasonRegex, in: terminationReason) {
            reduced = "domain\(domain)_\(code)".lowercased()
        } else {
            return "unknown"
        }
        return knownPixelTerminationReasons.contains(reduced) ? reduced : "other"
    }

    /// - Returns: "wall" when the watchdog's wall clock allowance ran out, "cpu" when its CPU time allowance ran out,
    ///   "-1" when the termination reason has no allowance, and "unknown" for any other allowance.
    private static func pixelWatchdogLimit(from terminationReason: String) -> String {
        switch firstCapture(of: watchdogLimitRegex, in: terminationReason) {
        case nil: return "-1"
        case "real (wall clock)": return "wall"
        case "CPU": return "cpu"
        default: return "unknown"
        }
    }

    private static func lineValueRegex(for key: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: "^\(key):[ \\t]*([^\\n]*)$", options: .anchorsMatchLines)
    }

    /// - Returns: The lowercased value when it's in `knownValues`, "other" when it's 1–32 allowed characters but not known,
    ///   "-1" when there's no value, "unknown" otherwise.
    private static func validatedToken(_ value: String?, allowedCharacters: CharacterSet, knownValues: Set<String>) -> String {
        guard let value else { return "-1" }

        let token = value.trimmingCharacters(in: .whitespaces).lowercased()
        guard (1...32).contains(token.count), token.unicodeScalars.allSatisfy(allowedCharacters.contains) else {
            return "unknown"
        }
        return knownValues.contains(token) ? token : "other"
    }

    private static func firstCapture(of regex: NSRegularExpression?, in string: String) -> String? {
        guard let regex,
              let match = regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)),
              let range = Range(match.range(at: 1), in: string) else {
            return nil
        }
        return String(string[range])
    }

    private static func firstTwoCaptures(of regex: NSRegularExpression?, in string: String) -> (String, String)? {
        guard let regex,
              let match = regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)),
              let firstRange = Range(match.range(at: 1), in: string),
              let secondRange = Range(match.range(at: 2), in: string) else {
            return nil
        }
        return (String(string[firstRange]), String(string[secondRange]))
    }

    // MARK: - Uncaught Exception Crash Detection

    /// Uncaught NSException/C++ exceptions always terminate the process via `abort()`, i.e. with `SIGABRT`.
    /// Reports for other signals (e.g. a segfault in a crash loop right after an exception crash) must not get
    /// the saved exception diagnostics attached. An unknown signal is not used to reject the report.
    static func canBeUncaughtExceptionCrash(signal: Int?) -> Bool {
        guard let signal else { return true }
        return signal == Int(SIGABRT)
    }

    // MARK: - Call Stack Tree Depth Limiting

    /// Limits the depth of a call stack tree structure using an iterative approach.
    /// This prevents stack overflow when processing deeply nested call stack trees.
    ///
    /// - Parameters:
    ///   - tree: The call stack tree dictionary to process
    ///   - maxDepth: Maximum depth to preserve (nodes deeper than this will be truncated)
    /// - Returns: A new dictionary with depth limited to maxDepth
    static func limitCallStackTreeDepth(_ tree: [AnyHashable: Any], maxDepth: Int) -> [AnyHashable: Any] {
        guard maxDepth > 0 else { return [:] }

        // Work item: (source dictionary, target mutable dictionary, current depth)
        typealias WorkItem = (source: [AnyHashable: Any], target: NSMutableDictionary, depth: Int)

        let result = NSMutableDictionary()
        var stack: [WorkItem] = [(tree, result, 0)]

        while let workItem = stack.popLast() {
            let (source, target, depth) = workItem

            for (key, value) in source {
                if let nestedDict = value as? [AnyHashable: Any] {
                    // If depth + 1 >= maxDepth, skip nested dictionaries
                    if depth + 1 < maxDepth {
                        let nestedTarget = NSMutableDictionary()
                        target[key] = nestedTarget
                        stack.append((nestedDict, nestedTarget, depth + 1))
                    }
                } else if let array = value as? [[AnyHashable: Any]] {
                    // If depth + 1 >= maxDepth, skip arrays of dictionaries
                    if depth + 1 < maxDepth {
                        let processedArray = NSMutableArray()
                        for item in array {
                            let itemTarget = NSMutableDictionary()
                            processedArray.add(itemTarget)
                            stack.append((item, itemTarget, depth + 1))
                        }
                        target[key] = processedArray
                    }
                } else {
                    // Primitive values and other arrays are copied as-is
                    target[key] = value
                }
            }
        }

        // Cast should always succeed here
        return result as? [AnyHashable: Any] ?? [:]
    }

    enum Const {
        static let firstCrashKey = "CrashCollection.first"
    }
}
