//
//  CrashReportTests.swift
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

import Crashes
import Foundation
import Testing

@testable import CrashReporting

struct CrashReportTests {

    @Test("When parsing IPS crash reports, crash report data does not include identifying information", .timeLimit(.minutes(1)))
    func whenParsingIPSCrashReportsThenCrashReportDataDoesNotIncludeIdentifyingInformation() throws {
        let url = try #require(Bundle.module.url(forResource: "DuckDuckGo-ExampleCrash", withExtension: "ips"))

        let report = JSONCrashReport(url: url, fileManager: .default)

        #expect(report.contentData != nil)
        let content = try #require(report.content)

        // Verify that the content includes the slice ID
        #expect(content.contains("7fc6ff2c-a85d-3116-96d9-9368ec955ba1"))

        // Verify that the content does not include the sleepWakeUUID anywhere in the report
        #expect(!content.contains("2384290E-F858-4024-9488-11D3FF94B4DD"))

        // Verify that the content does not include the device identitier
        #expect(!content.contains("483B097A-A969-596F-9F2A-357347BB1DEC"))

        // Verify that the content does not include any experiment rollout identifiers
        #expect(!content.contains("602ad4dac86151000cf27e46"))
        #expect(!content.contains("5fc94383418129005b4e9ae0"))
        #expect(!content.contains("5ffde50ce2aacd000d47a95f"))
        #expect(!content.contains("60da5e84ab0ca017dace9abf"))
        #expect(!content.contains("607844aa04477260f58a8077"))
        #expect(!content.contains("601d9415f79519000ccd4b69"))

        // Verify that the sleepWakeUUID is definitely empty
        #expect(content.contains(#""sleepWakeUUID":"<removed>""#))
        #expect(content.contains(#""deviceIdentifierForVendor":"<removed>""#))
    }

    @Test("Legacy crash report exposes the file creation date", .timeLimit(.minutes(1)))
    func legacyCrashReportExposesFileCreationDate() {
        let fileManager = MockFileManager()
        let creationDate = Date(timeIntervalSince1970: 1_700_000_000)
        let url = FileManager.userDiagnosticReports.appendingPathComponent("DuckDuckGo-legacy.crash")
        fileManager.registerFile(at: url, in: FileManager.userDiagnosticReports, contents: "Process: DuckDuckGo [123]", creationDate: creationDate)

        let report = LegacyCrashReport(url: url, fileManager: fileManager)

        #expect(report.creationDate == creationDate)
    }

    @Test("JSON crash report exposes the file creation date", .timeLimit(.minutes(1)))
    func jsonCrashReportExposesFileCreationDate() {
        let fileManager = MockFileManager()
        let creationDate = Date(timeIntervalSince1970: 1_700_000_000)
        let url = FileManager.userDiagnosticReports.appendingPathComponent("DuckDuckGo-report.ips")
        fileManager.registerFile(at: url, in: FileManager.userDiagnosticReports, contents: "{}", creationDate: creationDate)

        let report = JSONCrashReport(url: url, fileManager: fileManager)

        #expect(report.creationDate == creationDate)
    }

    // MARK: - Saved exception message (CrashLogMessageExtractor)

    private static let ipsReportTime = "2026-12-01 12:49:11.00 +0600"   // 06:49:11Z

    /// A diagnostics directory with the given `(file name, content)` entries and a report file registered in a mock file manager.
    private func report(fileExtension: String,
                        content: String,
                        diagnostics: [(name: String, content: String)]) throws -> (url: URL, fileManager: MockFileManager, extractor: CrashLogMessageExtractor, cleanup: () -> Void) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for diagnostic in diagnostics {
            try diagnostic.content.write(to: directory.appendingPathComponent(diagnostic.name), atomically: true, encoding: .utf8)
        }
        let fileManager = MockFileManager()
        let url = FileManager.userDiagnosticReports.appendingPathComponent("DuckDuckGo-report.\(fileExtension)")
        fileManager.registerFile(at: url, in: FileManager.userDiagnosticReports, contents: content, creationDate: Date())
        let extractor = CrashLogMessageExtractor(diagnosticsDirectory: directory)
        return (url, fileManager, extractor, { try? FileManager.default.removeItem(at: directory) })
    }

    private static func ips(pid: Int?, timestamp: String? = ipsReportTime) -> String {
        let header = timestamp.map { #"{"app_name":"DuckDuckGo","timestamp":"\#($0)","bundleID":"com.duckduckgo.macos.browser"}"# }
            ?? #"{"app_name":"DuckDuckGo","bundleID":"com.duckduckgo.macos.browser"}"#
        let process = pid.map { "\"pid\" : \($0)," } ?? ""
        return header + "\n{\(process)\"procName\":\"DuckDuckGo\"}"
    }

    private static func legacy(pid: Int?, dateTime: String? = "2026-12-01 12:49:11.123 +0600") -> String {
        var lines = ["Process:               DuckDuckGo \(pid.map { "[\($0)]" } ?? "")".trimmingCharacters(in: .whitespaces)]
        if let dateTime { lines.append("Date/Time:             \(dateTime)") }
        lines.append("Exception Type:        EXC_CRASH (SIGABRT)")
        return lines.joined(separator: "\n")
    }

    private static func diagnostic(written: String = "2026-12-01T06:49:05Z", pid: Int = 4504, message: String = "boom") -> (name: String, content: String) {
        ("\(written)-\(pid).log", #"{"message":"\#(message)","stackTrace":["0 throw site"]}"#)
    }

    @Test("IPS crash report gets the message of the diagnostic written by its pid", .timeLimit(.minutes(1)))
    func ipsReportGetsTheMessageOfItsPid() throws {
        let fixture = try report(fileExtension: "ips", content: Self.ips(pid: 4504), diagnostics: [Self.diagnostic()])
        defer { fixture.cleanup() }

        let content = try #require(JSONCrashReport(url: fixture.url, fileManager: fixture.fileManager, crashLogMessageExtractor: fixture.extractor).content)

        #expect(content.contains(#""message":"boom""#))
        #expect(content.contains(#""stackTrace":["0 throw site"]"#))
    }

    @Test("IPS crash report of a pid that wrote no diagnostic does not get the message of another crash", .timeLimit(.minutes(1)))
    func ipsReportOfAnotherPidDoesNotGetTheMessage() throws {
        // an ObjC exception crash (pid 4504) at 06:49:05Z, then a fatalError (pid 4807) whose report is written at 06:49:21Z
        let fixture = try report(fileExtension: "ips", content: Self.ips(pid: 4807, timestamp: "2026-12-01 12:49:21.00 +0600"), diagnostics: [Self.diagnostic()])
        defer { fixture.cleanup() }

        let content = try #require(JSONCrashReport(url: fixture.url, fileManager: fixture.fileManager, crashLogMessageExtractor: fixture.extractor).content)

        #expect(!content.contains("boom"))
    }

    @Test("IPS crash report written minutes after the crash still gets the message of its pid", .timeLimit(.minutes(1)))
    func ipsReportWrittenLateIsMatchedByPid() throws {
        // diagnostic at 12:39:05 +0600 is 10 minutes older than the report time
        let fixture = try report(fileExtension: "ips", content: Self.ips(pid: 4504, timestamp: "2026-12-01 12:49:11.00 +0600"), diagnostics: [Self.diagnostic(written: "2026-12-01T06:39:05Z")])
        defer { fixture.cleanup() }

        let content = try #require(JSONCrashReport(url: fixture.url, fileManager: fixture.fileManager, crashLogMessageExtractor: fixture.extractor).content)

        #expect(content.contains(#""message":"boom""#))
    }

    @Test("IPS crash report does not get the message of a diagnostic written days ago by a process with the same pid", .timeLimit(.minutes(1)))
    func ipsReportDoesNotGetAnOldDiagnosticOfAReusedPid() throws {
        let fixture = try report(fileExtension: "ips", content: Self.ips(pid: 4504), diagnostics: [Self.diagnostic(written: "2026-11-26T06:49:05Z")])
        defer { fixture.cleanup() }

        let content = try #require(JSONCrashReport(url: fixture.url, fileManager: fixture.fileManager, crashLogMessageExtractor: fixture.extractor).content)

        #expect(!content.contains("boom"))
    }

    @Test("IPS crash report without a pid gets the diagnostic written shortly before the report", .timeLimit(.minutes(1)))
    func ipsReportWithoutPidIsMatchedByTime() throws {
        let fixture = try report(fileExtension: "ips", content: Self.ips(pid: nil), diagnostics: [Self.diagnostic()])
        defer { fixture.cleanup() }

        let content = try #require(JSONCrashReport(url: fixture.url, fileManager: fixture.fileManager, crashLogMessageExtractor: fixture.extractor).content)

        #expect(content.contains(#""message":"boom""#))
    }

    @Test("IPS crash report without a pid does not get a diagnostic written long before it", .timeLimit(.minutes(1)))
    func ipsReportWithoutPidDoesNotGetAnOldDiagnostic() throws {
        let fixture = try report(fileExtension: "ips", content: Self.ips(pid: nil), diagnostics: [Self.diagnostic(written: "2026-12-01T06:40:00Z")])
        defer { fixture.cleanup() }

        let content = try #require(JSONCrashReport(url: fixture.url, fileManager: fixture.fileManager, crashLogMessageExtractor: fixture.extractor).content)

        #expect(!content.contains("boom"))
    }

    @Test("IPS crash report without a pid and a valid timestamp is left untouched", .timeLimit(.minutes(1)))
    func ipsReportWithoutPidAndTimestampIsUntouched() throws {
        let original = Self.ips(pid: nil, timestamp: nil)
        let fixture = try report(fileExtension: "ips", content: original, diagnostics: [Self.diagnostic()])
        defer { fixture.cleanup() }

        let content = try #require(JSONCrashReport(url: fixture.url, fileManager: fixture.fileManager, crashLogMessageExtractor: fixture.extractor).content)

        #expect(content == original)
    }

    @Test("IPS crash report with an unparseable timestamp is matched by pid only", .timeLimit(.minutes(1)))
    func ipsReportWithUnparseableTimestampIsMatchedByPid() throws {
        let fixture = try report(fileExtension: "ips", content: Self.ips(pid: 4504, timestamp: "yesterday"), diagnostics: [Self.diagnostic()])
        defer { fixture.cleanup() }

        let content = try #require(JSONCrashReport(url: fixture.url, fileManager: fixture.fileManager, crashLogMessageExtractor: fixture.extractor).content)

        #expect(content.contains(#""message":"boom""#))
    }

    @Test("Crash reports are left untouched when the saved diagnostic is invalid", .timeLimit(.minutes(1)), arguments: ["not json", "", "{}", #"{"message":"","stackTrace":[]}"#])
    func reportsAreUntouchedWhenTheDiagnosticIsInvalid(diagnosticContent: String) throws {
        let invalid = [(name: "2026-12-01T06:49:05Z-4504.log", content: diagnosticContent)]
        let ips = try report(fileExtension: "ips", content: Self.ips(pid: 4504), diagnostics: invalid)
        defer { ips.cleanup() }
        let legacy = try report(fileExtension: "crash", content: Self.legacy(pid: 4504), diagnostics: invalid)
        defer { legacy.cleanup() }

        let ipsContent = try #require(JSONCrashReport(url: ips.url, fileManager: ips.fileManager, crashLogMessageExtractor: ips.extractor).content)
        let legacyContent = try #require(LegacyCrashReport(url: legacy.url, fileManager: legacy.fileManager, crashLogMessageExtractor: legacy.extractor).content)

        #expect(ipsContent == Self.ips(pid: 4504))
        #expect(legacyContent == Self.legacy(pid: 4504))
    }
}
