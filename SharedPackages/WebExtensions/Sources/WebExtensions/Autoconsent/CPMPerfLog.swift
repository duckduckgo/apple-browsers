//
//  CPMPerfLog.swift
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
import os.log

/// CPM rule-count measurement only (local branch, never ship).
///
/// Writes one perf record as `CPMPERF[<seq>:<part>/<parts>] <json>` lines. Long records are split into parts so the
/// unified log doesn't truncate them; the parser joins the parts of a `seq` in order. Serialization and logging run
/// on a utility queue, off the thread that handled the message.
public enum CPMPerfLog {

    public static let prefix = "CPMPERF"
    private static let logger = Logger(subsystem: "CPMPerf", category: "perf")
    private static let queue = DispatchQueue(label: "com.duckduckgo.cpm-perf-log", qos: .utility)
    private static let maxPartBytes = 800
    nonisolated(unsafe) private static var sequence = 0

    private struct Unchecked: @unchecked Sendable {
        let value: [String: Any]
        let sizeOf: Any?
    }

    /// Monotonic milliseconds, for durations.
    public static func nowMs() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
    }

    /// Wall-clock milliseconds since 1970, to line native events up with the JS `timeOrigin`.
    public static func epochMs() -> Double {
        Date().timeIntervalSince1970 * 1000
    }

    /// The rule set label from the privacy config identifier, which is the ETag `"<set>-<sha8>"` the local server sends.
    public static func ruleSetLabel(configIdentifier: String) -> String {
        var identifier = configIdentifier.replacingOccurrences(of: "\"", with: "")
        if identifier.hasPrefix("W/") {
            identifier.removeFirst(2)
        }
        if let dash = identifier.range(of: "-", options: .backwards),
           identifier[dash.upperBound...].count == 8,
           identifier[dash.upperBound...].allSatisfy(\.isHexDigit) {
            return String(identifier[..<dash.lowerBound])
        }
        return identifier
    }

    /// Logs `fields` as one record. If `measureBytesOf` is given, its JSON size is added as `replyBytes`, computed on
    /// the log queue so the caller's thread doesn't pay for it.
    public static func log(_ fields: [String: Any], measureBytesOf reply: Any? = nil) {
        let payload = Unchecked(value: fields, sizeOf: reply)
        queue.async {
            var record = payload.value
            record["loggedAtEpochMs"] = epochMs()
            if let reply = payload.sizeOf {
                record["replyBytes"] = (try? JSONSerialization.data(withJSONObject: jsonSafe(reply)))?.count ?? -1
            }
            guard let data = try? JSONSerialization.data(withJSONObject: jsonSafe(record), options: .withoutEscapingSlashes),
                  let json = String(data: data, encoding: .utf8) else {
                logger.error("\(prefix, privacy: .public) serialization failed")
                return
            }
            sequence += 1
            let parts = split(json)
            for (index, part) in parts.enumerated() {
                logger.notice("\(prefix, privacy: .public)[\(sequence, privacy: .public):\(index + 1, privacy: .public)/\(parts.count, privacy: .public)] \(part, privacy: .public)")
            }
        }
    }

    /// Splits into parts of at most `maxPartBytes` UTF-8 bytes, on Unicode scalar boundaries; joining them restores `json`.
    private static func split(_ json: String) -> [String] {
        var parts: [String] = []
        var current = String.UnicodeScalarView()
        var bytes = 0
        for scalar in json.unicodeScalars {
            let size = UTF8.width(scalar)
            if bytes + size > maxPartBytes {
                parts.append(String(current))
                current = String.UnicodeScalarView()
                bytes = 0
            }
            current.append(scalar)
            bytes += size
        }
        if !current.isEmpty || parts.isEmpty {
            parts.append(String(current))
        }
        return parts
    }

    /// Makes values from `[String: Any?]` dictionaries JSON-serializable: nil optionals become `NSNull`.
    private static func jsonSafe(_ value: Any) -> Any {
        let mirror = Mirror(reflecting: value)
        if mirror.displayStyle == .optional {
            guard let wrapped = mirror.children.first?.value else { return NSNull() }
            return jsonSafe(wrapped)
        }
        if let dictionary = value as? [String: Any] {
            return dictionary.mapValues(jsonSafe)
        }
        if let array = value as? [Any] {
            return array.map(jsonSafe)
        }
        if let double = value as? Double, !double.isFinite {
            return NSNull()
        }
        return value
    }
}
