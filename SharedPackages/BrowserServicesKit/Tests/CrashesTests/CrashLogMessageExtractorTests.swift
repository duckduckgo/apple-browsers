//
//  CrashLogMessageExtractorTests.swift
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

@testable import Crashes
import CxxCrashHandler
import MetricKit
import XCTest

/// Counter for the `@convention(c)` uncaught exception handler spy, which cannot capture context.
private var uncaughtExceptionHandlerCallCount = 0

final class CrashLogMessageExtractorTests: XCTestCase {

    private var fileManager: FileManagerMock!
    private var extractor: CrashLogMessageExtractor!
    private let formatter = ISO8601DateFormatter()

    override func setUp() {
        fileManager = FileManagerMock()
        extractor = CrashLogMessageExtractor(fileManager: fileManager)
    }

    func testWhenNoDiagnosticsDirectory_noCrashDiagnosticReturned() {
        fileManager.contents = []
        let r = extractor.crashDiagnostic(for: Date(), pid: 1)
        XCTAssertNil(r)
    }

    func testWhenFileManagerThrows_noCrashDiagnosticReturned() {
        fileManager.error = CocoaError(CocoaError.Code.fileNoSuchFile)
        let r = extractor.crashDiagnostic(for: Date(), pid: 1)
        XCTAssertNil(r)
    }

    func testWhenMultipleDiagnosticsNearTimestamp_closestIsChosen() {
        fileManager.contents = [
            "2024-07-05T09:36:15Z-101.log",
            "2024-07-05T09:36:56Z-102.log",
            "2024-07-05T09:36:11Z-103.log", // <- closest to the crash timestamp
            "2024-07-05T08:36:15Z-104.log",
            "2024-07-05T010:36:15Z-105.log",
        ]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2024-07-05T09:36:00Z"), pid: nil)

        XCTAssertEqual(r?.url, fileManager.diagnosticsDirectory.appendingPathComponent(fileManager.contents[2]))
        XCTAssertEqual(r?.timestamp, formatter.date(from: "2024-07-05T09:36:11Z"))
        XCTAssertEqual(r?.pid, 103)
    }

    // The crash report is written some seconds after the crash, the diagnostic precedes it.
    func testWhenReportIsWrittenAfterTheCrash_diagnosticBeforeItIsChosen() {
        fileManager.contents = ["2026-10-19T11:20:39Z-519.log"]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2026-10-19T11:21:00Z"), pid: nil)

        XCTAssertEqual(r?.pid, 519)
        XCTAssertEqual(r?.timestamp, formatter.date(from: "2026-10-19T11:20:39Z"))
    }

    func testWhenTwoDiagnosticsAreEquidistant_latestIsChosen() {
        fileManager.contents = [
            "2026-10-19T11:20:50Z-519.log",
            "2026-10-19T11:21:10Z-520.log", // <- same distance, later
        ]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2026-10-19T11:21:00Z"), pid: nil)

        XCTAssertEqual(r?.pid, 520)
    }

    func testWhenDiagnosticIsOutsideTheToleranceWindow_noCrashDiagnosticReturned() {
        fileManager.contents = [
            "2026-10-19T11:20:27Z-519.log", // 33s before the reported minute
            "2026-10-19T11:21:31Z-520.log", // 31s after the reported minute
        ]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2026-10-19T11:21:00Z"), pid: nil)

        XCTAssertNil(r)
    }

    // The file is written before the abort and its name is truncated to whole seconds: a crash at 11:20:29.9
    // produces `11:20:29Z` while the report timestamp is ≥ 11:20:30 — 31s apart.
    func testWhenDiagnosticIsWrittenJustOverHalfAMinuteBeforeTheReport_diagnosticIsChosen() {
        fileManager.contents = ["2026-10-19T11:20:29Z-519.log"]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2026-10-19T11:21:00Z"), pid: nil)

        XCTAssertEqual(r?.pid, 519)
    }

    // macOS crash reports carry the real pid; a delayed report timestamp must not drop the pid-matched diagnostic.
    func testWhenPidMatches_timestampDistanceDoesNotRejectDiagnostic() {
        fileManager.contents = ["2026-10-19T11:20:05Z-519.log"]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2026-10-19T11:24:40Z"), pid: 519)

        XCTAssertEqual(r?.pid, 519)
    }

    // Crash loop: an NSException crash at 11:33:10 (report written at 11:33:30) followed by an unrelated crash
    // at 11:33:46 (report written at 11:34:10). The second report must not pick up the first crash's message.
    func testWhenAnotherCrashHappensLaterInTheSameMinute_itsReportDoesNotGetTheEarlierDiagnostic() {
        fileManager.contents = ["2026-10-19T11:33:10Z-659.log"]

        XCTAssertEqual(extractor.crashDiagnostic(for: formatter.date(from: "2026-10-19T11:33:30Z"), pid: nil)?.pid, 659)
        XCTAssertNil(extractor.crashDiagnostic(for: formatter.date(from: "2026-10-19T11:34:10Z"), pid: nil))
    }

    // macOS crash loop (verified e2e): an ObjC exception crash in pid 71163 writes a diagnostic at 12:47:05, then a
    // `fatalError` in pid 71499 at 12:47:21 writes none. The fatalError report must not get the diagnostic of pid 71163.
    func testWhenPidIsKnownButHasNoDiagnostic_diagnosticOfAnotherPidWithinTimeWindowIsNotChosen() {
        fileManager.contents = ["2026-11-30T12:47:05Z-71163.log"]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2026-11-30T12:47:29Z"), pid: 71499)

        XCTAssertNil(r)
    }

    func testWhenPidMatchesAndOtherFilesAreCloserInTime_pidMatchWins() {
        fileManager.contents = [
            "2026-10-19T11:20:59Z-700.log", // closest in time, different pid
            "2026-10-19T11:18:30Z-519.log", // <- matching pid
        ]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2026-10-19T11:21:00Z"), pid: 519)

        XCTAssertEqual(r?.pid, 519)
    }

    func testWhenMultipleDiagnosticsNearTimestampAndPid_closestWithMatchingPidIsChosen() {
        fileManager.contents = [
            "2024-07-05T09:36:15Z-101.log", // <- closest to the crash timestamp with matching pid
            "2024-07-05T09:36:11Z-102.log",
            "2024-07-05T09:36:21Z-101.log",
            "2024-07-05T08:36:15Z-101.log",
            "2024-07-05T010:36:15Z-101.log",
        ]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2024-07-05T09:36:00Z"), pid: 101)

        XCTAssertEqual(r?.url, fileManager.diagnosticsDirectory.appendingPathComponent(fileManager.contents[0]))
        XCTAssertEqual(r?.timestamp, formatter.date(from: "2024-07-05T09:36:15Z"))
        XCTAssertEqual(r?.pid, 101)
    }

    // Tests the `throw;` path — the only safe way to drive it is from inside a C++ catch block.
    //
    // `_currentCxxExceptionInsideCatchBlock()` throws a `std::runtime_error` and then calls
    // `currentCxxException()` from the resulting catch block.  With an active exception and a
    // real catch context, `__cxa_current_exception_type()` returns non-null, the ObjC guard is
    // false, and `throw;` / `catch(std::exception& exc)` runs as intended.
    func testCurrentCxxException_withActiveCxxExceptionInCatchBlock_returnsExceptionWithDescription() {
        let exception = _currentCxxExceptionInsideCatchBlock()
        XCTAssertNotNil(exception)
        XCTAssertEqual(exception?.reason, "test cxx exception")
    }

    // Tests that callStackSymbols on the returned exception is the throw-site stack captured by
    // captureStackTrace, NOT the call stack of whoever later calls currentCxxException().
    //
    // This exercises the full chain:
    //   captureStackTrace (simulates __cxa_throw hook) → stores stack in thread dictionary
    //   currentCxxException() → reads thread dictionary → attaches to NSException.reserved
    //
    // Without the hook the thread dictionary is empty and callStackSymbols would be nil.
    func testCurrentCxxException_withCapturedThrowSiteStack_returnsThrowSiteStackNotHandlerStack() {
        var throwSiteStack: NSArray?
        let exception = _currentCxxExceptionWithCapturedThrowSiteStack(&throwSiteStack)

        XCTAssertNotNil(exception, "expected a non-nil NSException")
        XCTAssertNotNil(throwSiteStack, "captureStackTrace should have stored a stack trace")
        XCTAssertFalse(throwSiteStack?.count == 0, "throw-site stack must not be empty")

        // The exception's callStackSymbols must be exactly the stack captured at throw time.
        let exceptionStack = exception?.callStackSymbols as? [String]
        XCTAssertEqual(exceptionStack, throwSiteStack as? [String],
                       "callStackSymbols must match the throw-site snapshot, not the catch-site stack")

        // Sanity: the throw-site helper function itself must appear in the captured stack,
        // confirming it is the throw-site trace and not the handler's trace.
        let containsThrowSite = exceptionStack?.contains {
            $0.contains("currentCxxExceptionWithCapturedThrowSiteStack")
        } ?? false
        XCTAssertTrue(containsThrowSite,
                      "throw-site function must appear in callStackSymbols; got: \(exceptionStack ?? [])")
    }

    // Concrete crash scenario (regression test for commit ab01ecc697)
    //
    // Trigger: an ObjC NSException *subclass* propagates through a noexcept C++ boundary
    // → std::terminate is called → handleTerminateOnCxxException invokes currentCxxException()
    // with the ObjC exception still active.
    //
    // Key: `_currentCxxExceptionForObjCExceptionSubclass` throws an instance of
    // `TestNSExceptionSubclass : NSException` — a real ObjC subclass — so that
    // `__cxa_current_exception_type()->name()` returns `"TestNSExceptionSubclass"`,
    // NOT `"NSException"`.  (Throwing `[NSException exceptionWithName:NSRangeException ...]`
    // would NOT reproduce this: that's still class NSException, so tinfo->name() == "NSException"
    // and the old strcmp would have passed it anyway.)
    //
    // Old behaviour (strcmp check):
    //   strcmp("TestNSExceptionSubclass", "NSException") != 0
    //   → fell through to throw; → __cxa_rethrow with no catch context
    //   → std::terminate again → infinite recursion → stack overflow
    //
    // New behaviour (isObjCException vtable check):
    //   isObjCException() compares the vtable pointer (shared by ALL ObjC exception classes)
    //   → returns YES for any subclass regardless of name
    //   → returns nil immediately, never touching throw;
    // Reproduces the real crash: measures recursion depth when currentCxxException() is
    // called from inside a std::terminate handler with a real ObjC NSException subclass active.
    //
    // `_measureTerminateRecursionDepth()` throws `TestNSExceptionSubclass : NSException`
    // through a noexcept boundary so std::terminate fires with the subclass as the active
    // but *uncaught* exception — the exact state of the production crash.  A custom
    // terminate handler calls currentCxxException() and escapes via longjmp.
    //
    // With isObjCException() fix:
    //   currentCxxException() detects the ObjC vtable → returns nil, never touches throw;
    //   → handler fires exactly once → depth == 1.
    //
    // Without the fix (old strcmp check) on Darwin 25+ / iOS:
    //   strcmp("TestNSExceptionSubclass", "NSException") != 0 → reaches throw;
    //   → __cxa_rethrow with no catch context → std::terminate fires again
    //   → handler called recursively → depth > 1.
    //
    // Without the fix on macOS (test host):
    //   throw; rethrows into currentCxxException's own catch(NSException*) block instead of
    //   re-triggering std::terminate.  The handler detects the non-nil return value and
    //   simulates the recursive call, giving the same depth > 1 result.
    func testCurrentCxxException_inTerminateContext_doesNotRecurseForObjCSubclass() {
        let depth = Int(_measureTerminateRecursionDepth())
        XCTAssertEqual(depth, 1,
                       "currentCxxException() must return nil for ObjC exception subclasses " +
                       "without calling throw;; depth \(depth) > 1 means isObjCException() " +
                       "failed and throw; triggered recursive std::terminate")
    }

    func testCurrentCxxException_forObjCExceptionSubclass_returnsNilWithoutCallingThrow() {
        // Under the old strcmp check this would return non-nil (fell through to throw;,
        // recursing into std::terminate).  With isObjCException() it must return nil.
        let result = _currentCxxExceptionForObjCExceptionSubclass()
        XCTAssertNil(result,
                     "ObjC exception subclass must be detected by isObjCException() and return nil; " +
                     "a non-nil result means the vtable check failed, which would have caused throw; " +
                     "to fire and triggered infinite recursion via std::terminate")
    }

    // Regression test — null tinfo guard
    //
    // Before the fix, calling currentCxxException() when __cxa_current_exception_type() returns
    // null (no active C++ exception) would reach `throw;` with nothing to rethrow.  On
    // Apple's libc++abi (Darwin 25+) that calls std::terminate immediately, crashing the process.
    // After the fix the early `if (!tinfo) { return nil; }` fires instead.
    //
    // This test would crash the test runner (via std::terminate → abort) without the tinfo guard.
    func testCurrentCxxException_whenNoActiveException_returnsNilInsteadOfCrashing() {
        XCTAssertNil(NSException.currentCxxException())
    }

    // Regression test — re-entrancy guard
    //
    // Crash scenario on Darwin 25+:
    //   handleCxxTerminate()          ← std::terminate fires; our handler is called
    //     isHandlingTermination = true
    //     currentCxxException()       ← throw; triggers another std::terminate
    //       handleCxxTerminate()      ← re-entrant call
    //         currentCxxException()   ← throw; triggers yet another std::terminate
    //           ...                   ← stack overflow
    //
    // We reproduce the re-entrant call by setting isHandlingTermination = true and then
    // calling handleCxxTerminate() directly — exactly what happens when Darwin 25+ calls
    // std::terminate from inside throw; mid-handler.
    //
    // Without the guard: the re-entrant call would run the full handler body again (and
    // again), causing a stack overflow.  With the guard: the call is short-circuited and
    // nextCppTerminateHandler is invoked exactly once.
    func testHandleCxxTerminate_reEntrancyGuard_shortCircuitsRecursiveTerminate() {
        let savedFlag = CrashLogMessageExtractor.isHandlingTermination
        defer { CrashLogMessageExtractor.isHandlingTermination = savedFlag }

        var terminateCallCount = 0
        let savedHandler = CrashLogMessageExtractor.nextCppTerminateHandler
        CrashLogMessageExtractor.nextCppTerminateHandler = { terminateCallCount += 1 }
        defer { CrashLogMessageExtractor.nextCppTerminateHandler = savedHandler }

        // Simulate the re-entrant std::terminate invocation: the flag is already true because
        // the outer handleCxxTerminate call set it before reaching currentCxxException().
        CrashLogMessageExtractor.isHandlingTermination = true
        CrashLogMessageExtractor.handleCxxTerminate()

        // Guard must fire immediately → nextCppTerminateHandler called exactly once → no recursion.
        XCTAssertEqual(terminateCallCount, 1,
                       "re-entrant terminate must call nextCppTerminateHandler once then stop; " +
                       "callCount > 1 means the guard is broken")
        // Flag remains set — we are still logically inside the outer crash handler.
        XCTAssertTrue(CrashLogMessageExtractor.isHandlingTermination)
    }

    // Real std::terminate context with a real C++ exception.
    //
    // Verifies the production path end to end on the current libc++abi: an uncaught
    // `std::runtime_error` reaches `std::terminate`, the handler calls
    // `currentCxxException()` (which executes `throw;`), and that `throw;` is caught
    // inside `currentCxxException` instead of re-triggering `std::terminate`.
    // Both ways of reaching terminate are covered: a `noexcept` frame and a throw with
    // no handler anywhere on the thread's stack (`__cxa_throw` → `failed_throw`).
    func testCurrentCxxException_inRealTerminateHandler_rethrowIsCaughtAndHandlerFiresOnce() {
        for viaNoexcept in [true, false] {
            var callCount: Int32 = 0
            let exception = _currentCxxExceptionInTerminateHandler(viaNoexcept, &callCount)
            XCTAssertEqual(callCount, 1, "viaNoexcept=\(viaNoexcept): terminate handler must fire exactly once")
            XCTAssertEqual(exception?.reason, "terminate probe exception", "viaNoexcept=\(viaNoexcept)")
        }
    }

    // A C++ exception converted to NSException was never raised, so it has no
    // callStackReturnAddresses. AppKit‘s NSApplicationUncaughtExceptionHandler asserts on
    // that in -[NSException(HIServices) hashString], so the terminate path must write the
    // diagnostic without forwarding the exception to the next uncaught exception handler.
    func testHandleCxxTerminate_cxxException_writesDiagnosticWithoutCallingNextUncaughtExceptionHandler() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let savedDirectory = CrashLogMessageExtractor.diagnosticsDirectory
        let savedHandler = CrashLogMessageExtractor.nextUncaughtExceptionHandler
        let savedTerminateHandler = CrashLogMessageExtractor.nextCppTerminateHandler
        let savedFlag = CrashLogMessageExtractor.isHandlingTermination
        var terminateCallCount = 0
        CrashLogMessageExtractor.diagnosticsDirectory = dir
        CrashLogMessageExtractor.nextCppTerminateHandler = { terminateCallCount += 1 }
        CrashLogMessageExtractor.isHandlingTermination = false
        CrashLogMessageExtractor.nextUncaughtExceptionHandler = { _ in uncaughtExceptionHandlerCallCount += 1 }
        uncaughtExceptionHandlerCallCount = 0
        defer {
            CrashLogMessageExtractor.diagnosticsDirectory = savedDirectory
            CrashLogMessageExtractor.nextUncaughtExceptionHandler = savedHandler
            CrashLogMessageExtractor.nextCppTerminateHandler = savedTerminateHandler
            CrashLogMessageExtractor.isHandlingTermination = savedFlag
            try? fm.removeItem(at: dir)
        }

        _performInsideCxxCatchBlock {
            CrashLogMessageExtractor.handleCxxTerminate()
        }

        XCTAssertEqual(uncaughtExceptionHandlerCallCount, 0)
        XCTAssertEqual(terminateCallCount, 1)
        let pid = ProcessInfo().processIdentifier
        let diagnostic = try XCTUnwrap(CrashLogMessageExtractor(diagnosticsDirectory: dir).crashDiagnostic(for: nil, pid: pid))
        XCTAssertTrue(try diagnostic.diagnosticData().message.contains("test cxx exception"))
    }

    // MARK: - Crash report (.ips/.crash) lookup: invalid and boundary inputs

    func testWhenTimestampAndPidAreBothUnknown_nilIsReturnedEvenWithDiagnostics() {
        fileManager.contents = ["2026-10-19T11:20:39Z-519.log"]

        XCTAssertNil(extractor.crashDiagnostic(for: nil, pid: nil))
    }

    func testWhenOnlyPidIsKnownAndSeveralDiagnosticsOfThePidExist_latestIsChosen() {
        fileManager.contents = [
            "2026-10-19T09:00:00Z-519.log",
            "2026-10-19T11:20:39Z-519.log", // <- latest
            "2026-10-19T11:30:00Z-520.log",
        ]

        let r = extractor.crashDiagnostic(for: nil, pid: 519)

        XCTAssertEqual(r?.timestamp, formatter.date(from: "2026-10-19T11:20:39Z"))
    }

    // A known pid is bounded by the report time: ReportCrash may write the report late (up to `maxCrashReportDelay`),
    // but a reused pid must not pick up an old diagnostic, and a diagnostic cannot be written after the report.
    func testWhenPidIsKnown_diagnosticOfThePidMustBeWithinTheReportDelayWindow() {
        let report = formatter.date(from: "2026-11-30T12:48:30Z")!

        fileManager.contents = ["2026-11-30T11:48:30Z-4321.log"] // -1h
        XCTAssertEqual(extractor.crashDiagnostic(for: report, pid: 4321)?.pid, 4321)
        fileManager.contents = ["2026-11-30T11:48:29Z-4321.log"] // -1h 1s
        XCTAssertNil(extractor.crashDiagnostic(for: report, pid: 4321))
        fileManager.contents = ["2026-11-30T12:49:00Z-4321.log"] // +30s
        XCTAssertEqual(extractor.crashDiagnostic(for: report, pid: 4321)?.pid, 4321)
        fileManager.contents = ["2026-11-30T12:49:01Z-4321.log"] // +31s
        XCTAssertNil(extractor.crashDiagnostic(for: report, pid: 4321))
    }

    func testWhenPidIsReusedAfterDays_oldDiagnosticOfThePidIsNotChosen() {
        fileManager.contents = ["2026-11-25T09:00:00Z-4321.log"]

        XCTAssertNil(extractor.crashDiagnostic(for: formatter.date(from: "2026-11-30T12:48:30Z"), pid: 4321))
    }

    func testWhenDiagnosticOfThePidIsWrittenAnHourAfterTheReport_itIsNotChosen() {
        fileManager.contents = ["2026-11-30T13:48:30Z-4321.log"]

        XCTAssertNil(extractor.crashDiagnostic(for: formatter.date(from: "2026-11-30T12:48:30Z"), pid: 4321))
    }

    func testWhenReportIsWrittenTenMinutesAfterTheCrash_diagnosticOfThePidIsChosen() {
        fileManager.contents = [
            "2026-11-30T12:38:00Z-4321.log", // <- the crash
            "2026-11-30T12:47:50Z-4400.log", // another process crashed right before the late report was written
        ]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2026-11-30T12:48:30Z"), pid: 4321)

        XCTAssertEqual(r?.pid, 4321)
    }

    func testWhenPidHasSeveralDiagnosticsAndOnlyOldOnesAreOutsideTheWindow_theOneInsideIsChosen() {
        fileManager.contents = [
            "2026-11-25T09:00:00Z-4321.log", // reused pid, days ago
            "2026-11-30T12:47:55Z-4321.log", // <- the crash
        ]

        let r = extractor.crashDiagnostic(for: formatter.date(from: "2026-11-30T12:48:30Z"), pid: 4321)

        XCTAssertEqual(r?.timestamp, formatter.date(from: "2026-11-30T12:47:55Z"))
    }

    func testWhenOnlyTimestampIsKnown_windowEdges() {
        let report = formatter.date(from: "2026-11-30T12:48:00Z")!

        fileManager.contents = ["2026-11-30T12:47:28Z-1.log"] // -32s
        XCTAssertEqual(extractor.crashDiagnostic(for: report, pid: nil)?.pid, 1)
        fileManager.contents = ["2026-11-30T12:47:27Z-1.log"] // -33s
        XCTAssertNil(extractor.crashDiagnostic(for: report, pid: nil))
        fileManager.contents = ["2026-11-30T12:48:30Z-1.log"] // +30s
        XCTAssertEqual(extractor.crashDiagnostic(for: report, pid: nil)?.pid, 1)
        fileManager.contents = ["2026-11-30T12:48:31Z-1.log"] // +31s
        XCTAssertNil(extractor.crashDiagnostic(for: report, pid: nil))
    }

    // Files that do not follow `<ISO 8601 time>-<pid>.log` are ignored, whatever the lookup.
    func testWhenDirectoryContainsInvalidFileNames_theyAreIgnored() {
        fileManager.contents = [
            ".DS_Store",
            "crash.log",
            "2026-10-19T11:20:39Z.log",              // no pid
            "2026-10-19T11:20:39Z-abc.log",          // pid is not a number
            "2026-10-19T11:20:39Z-519.txt",          // wrong extension
            "2026-13-45T25:61:61Z-519.log",          // not a date
            "2026-10-19T11:20:39Z-519.log",          // <- the only valid one
            "2026-10-19T11:20:39Z-519.log.bak",
        ]
        let report = formatter.date(from: "2026-10-19T11:20:50Z")

        XCTAssertEqual(extractor.crashDiagnostic(for: report, pid: nil)?.pid, 519)
        XCTAssertEqual(extractor.crashDiagnostic(for: nil, pid: 519)?.pid, 519)
        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: report!, pid: nil)?.pid, 519)
    }

    func testWhenDirectoryContainsOnlyInvalidFileNames_nilIsReturned() {
        fileManager.contents = [".DS_Store", "crash.log", "2026-10-19T11:20:39Z-abc.log"]
        let report = formatter.date(from: "2026-10-19T11:20:50Z")

        XCTAssertNil(extractor.crashDiagnostic(for: report, pid: nil))
        XCTAssertNil(extractor.crashDiagnostic(for: report, pid: 519))
        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: report!, pid: 519))
    }

    // ── MetricKit report lookup ──────────────────────────────────────────────────
    //
    // `timeStampBegin` is the time MetricKit processed the crash report truncated to the minute, e2e (iPhone 12 mini,
    // iOS 26.7.1, macOS 26 debug builds): a crash at 12:48:47 reported right away is 12:48:00.

    func testMetricKitLookup_whenCrashIsInTheFirstHalfOfTheReportMinute_diagnosticIsChosen() {
        fileManager.contents = ["2026-11-30T12:48:10Z-72235.log"]

        let r = extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-11-30T12:48:00Z")!, pid: nil)

        XCTAssertEqual(r?.pid, 72235)
    }

    func testMetricKitLookup_whenCrashIsInTheSecondHalfOfTheReportMinute_diagnosticIsChosen() {
        fileManager.contents = ["2026-11-30T12:48:47Z-2055.log"]

        let r = extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-11-30T12:48:00Z")!, pid: nil)

        XCTAssertEqual(r?.pid, 2055)
    }

    func testMetricKitLookup_whenCrashPrecedesTheReportMinute_diagnosticIsChosen() {
        fileManager.contents = ["2026-11-30T12:47:40Z-2055.log"] // crash 12:47:40, report processed 12:48:05

        let r = extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-11-30T12:48:00Z")!, pid: nil)

        XCTAssertEqual(r?.pid, 2055)
    }

    func testMetricKitLookup_whenDiagnosticIsNewerThanTheReportMinute_itIsNotChosen() {
        fileManager.contents = ["2026-11-30T12:49:05Z-2055.log"]

        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-11-30T12:48:00Z")!, pid: nil))
        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-11-30T12:48:00Z")!, pid: 2055))
    }

    // Crash loop in one minute: ObjC exception at 13:15:05 (pid 2316) and C++ exception at 13:15:20 (pid 2325), both
    // reported as 13:15:00. The pid of each report picks its own diagnostic.
    func testMetricKitLookup_whenTwoCrashesAreReportedInTheSameMinute_pidPicksTheOwnDiagnostic() {
        fileManager.contents = [
            "2026-11-30T13:15:20Z-2325.log",
            "2026-11-30T13:15:05Z-2316.log",
        ]
        let reportTimestamp = formatter.date(from: "2026-11-30T13:15:00Z")!

        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: reportTimestamp, pid: 2316)?.pid, 2316)
        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: reportTimestamp, pid: 2325)?.pid, 2325)
    }

    func testMetricKitLookup_whenPidIsUnknownAndSeveralDiagnosticsInTheReportMinute_oldestIsChosen() {
        fileManager.contents = [
            "2026-11-30T13:15:20Z-2325.log",
            "2026-11-30T13:15:05Z-2316.log",
        ]

        let r = extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-11-30T13:15:00Z")!, pid: nil)

        XCTAssertEqual(r?.pid, 2316)
    }

    // macOS on a slow host: crashes at 13:59:09 (pid 74951) and 14:00:26 (pid 78270), crash reports processed at
    // 14:03:40 — nothing within the window of the reported minute, so the pid identifies the diagnostic.
    func testMetricKitLookup_whenReportIsProcessedLate_pidIdentifiesTheDiagnostic() {
        fileManager.contents = [
            "2026-10-20T13:58:19Z-69367.log",
            "2026-10-20T14:00:26Z-78270.log",
            "2026-10-20T13:59:09Z-74951.log",
        ]
        let reportTimestamp = formatter.date(from: "2026-10-20T14:04:00Z")!

        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: reportTimestamp, pid: 74951)?.pid, 74951)
        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: reportTimestamp, pid: 78270)?.pid, 78270)
    }

    // Review finding: crashes at 13:59:09 (pid 74951) and 14:00:26 (pid 78270) and a third one at 14:03:10 (pid 80001),
    // all reports processed at 14:03:40 (reported as 14:03:00). The file of pid 80001 is the only one in the report
    // minute, but the reports of the first two crashes must still get their own diagnostics.
    func testMetricKitLookup_whenAnotherPidIsInTheReportMinuteButOwnDiagnosticIsOlder_ownDiagnosticIsChosen() {
        fileManager.contents = [
            "2026-10-20T13:59:09Z-74951.log",
            "2026-10-20T14:00:26Z-78270.log",
            "2026-10-20T14:03:10Z-80001.log",
        ]
        let reportTimestamp = formatter.date(from: "2026-10-20T14:03:00Z")!

        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: reportTimestamp, pid: 74951)?.pid, 74951)
        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: reportTimestamp, pid: 78270)?.pid, 78270)
        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: reportTimestamp, pid: 80001)?.pid, 80001)
    }

    // The reported pid is the one of the app launched before the report was processed (e2e: crash 519, pid 546) and
    // that launch wrote no diagnostic: the diagnostic of the report minute is used.
    func testMetricKitLookup_whenPidHasNoDiagnosticAnywhere_diagnosticInTheReportMinuteIsChosen() {
        fileManager.contents = ["2026-10-19T11:20:39Z-519.log"]

        let r = extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-10-19T11:20:00Z")!, pid: 546)

        XCTAssertEqual(r?.pid, 519)
    }

    func testMetricKitLookup_whenSeveralDiagnosticsOfThePidExistOutsideTheReportMinute_latestIsChosen() {
        fileManager.contents = [
            "2026-10-18T09:00:00Z-612.log",
            "2026-10-19T09:00:00Z-612.log", // <- latest of the pid
            "2026-10-17T09:00:00Z-612.log",
        ]

        let r = extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-10-19T11:20:00Z")!, pid: 612)

        XCTAssertEqual(r?.timestamp, formatter.date(from: "2026-10-19T09:00:00Z"))
    }

    // Window edges (file written relative to the report minute start): 32s before is the first accepted second,
    // the last second of the minute (+59s) is accepted, +60s is not.
    func testMetricKitLookup_windowEdges() {
        let report = formatter.date(from: "2026-11-30T12:48:00Z")!

        fileManager.contents = ["2026-11-30T12:47:28Z-1.log"] // -32s
        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: report, pid: nil)?.pid, 1)
        fileManager.contents = ["2026-11-30T12:47:27Z-1.log"] // -33s
        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: report, pid: nil))
        fileManager.contents = ["2026-11-30T12:48:59Z-1.log"] // +59s
        XCTAssertEqual(extractor.crashDiagnostic(forMetricKitReportAt: report, pid: nil)?.pid, 1)
        fileManager.contents = ["2026-11-30T12:49:00Z-1.log"] // +60s
        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: report, pid: nil))
    }

    func testMetricKitLookup_whenPidDiagnosticIsNewerThanTheReportMinute_itIsNotChosenEvenWithKnownPid() {
        fileManager.contents = ["2026-11-30T12:49:30Z-1.log"]

        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-11-30T12:48:00Z")!, pid: 1))
    }

    func testMetricKitLookup_whenThereAreNoDiagnostics_nilIsReturnedForAnyPid() {
        fileManager.contents = []
        let report = formatter.date(from: "2026-11-30T12:48:00Z")!

        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: report, pid: nil))
        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: report, pid: 1))
    }

    func testMetricKitLookup_whenDirectoryCannotBeRead_nilIsReturned() {
        fileManager.error = CocoaError(CocoaError.Code.fileNoSuchFile)

        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: formatter.date(from: "2026-11-30T12:48:00Z")!, pid: 1))
    }

    func testMetricKitLookup_whenReportIsProcessedLateAndPidIsUnknownOrHasNoDiagnostic_noDiagnosticIsChosen() {
        fileManager.contents = ["2026-10-20T13:59:09Z-74951.log"]
        let reportTimestamp = formatter.date(from: "2026-10-20T14:04:00Z")!

        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: reportTimestamp, pid: nil))
        XCTAssertNil(extractor.crashDiagnostic(forMetricKitReportAt: reportTimestamp, pid: 80000))
    }

    // ── Integration tests: exception → writeDiagnostic → readable file ───────────
    //
    // These verify that the extractor serves its end-to-end purpose for the three
    // exception kinds it must handle: pure C++, plain NSException, and an NSException
    // subclass (as thrown by system frameworks like WebKit).
    //
    // Each test drives the real write → read cycle so we know the exception name,
    // reason, and stack trace survive the full pipeline, not just isolated components.

    // C++ exception path: currentCxxException() extracts name/reason from a live
    // std::runtime_error and the result is correctly persisted and recovered.
    func testExtractorPipeline_cxxException_writesAndReadsCorrectDiagnostic() throws {
        let dir = FileManager.default.temporaryDirectory
        let referenceDate = Date()
        let ext = CrashLogMessageExtractor(diagnosticsDirectory: dir, dateProvider: { referenceDate })

        guard let exception = _currentCxxExceptionInsideCatchBlock() else {
            XCTFail("expected currentCxxException to return an NSException for an active std::runtime_error")
            return
        }
        try ext.writeDiagnostic(for: exception)

        guard let diag = ext.crashDiagnostic(for: referenceDate, pid: ProcessInfo().processIdentifier) else {
            XCTFail("diagnostic file not found after write")
            return
        }
        let data = try diag.diagnosticData()
        // The C++ exception name is the mangled type name; reason is exc.what().
        XCTAssertTrue(data.message.contains("test cxx exception"),
                      "diagnostic message must contain the C++ exception reason; got: \(data.message)")
        XCTAssertFalse(data.message.isEmpty)
    }

    // NSException path: a plain NSException thrown via @throw → writeDiagnostic → readable.
    func testExtractorPipeline_nsException_writesAndReadsCorrectDiagnostic() throws {
        let dir = FileManager.default.temporaryDirectory
        let referenceDate = Date()
        let ext = CrashLogMessageExtractor(diagnosticsDirectory: dir, dateProvider: { referenceDate })

        let exception = NSException(name: NSExceptionName("TestNSException"),
                                    reason: "plain NSException test reason",
                                    userInfo: ["key": "value"])
        try ext.writeDiagnostic(for: exception)

        guard let diag = ext.crashDiagnostic(for: referenceDate, pid: ProcessInfo().processIdentifier) else {
            XCTFail("diagnostic file not found after write")
            return
        }
        let data = try diag.diagnosticData()
        XCTAssertTrue(data.message.contains("TestNSException"))
        XCTAssertTrue(data.message.contains("plain NSException test reason"))
        XCTAssertTrue(data.message.contains("key: value"))
    }

    // NSException subclass path: a real ObjC subclass of NSException (as thrown by system
    // frameworks) arrives via NSUncaughtExceptionHandler → writeDiagnostic → readable.
    func testExtractorPipeline_nsExceptionSubclass_writesAndReadsCorrectDiagnostic() throws {
        let dir = FileManager.default.temporaryDirectory
        let referenceDate = Date()
        let ext = CrashLogMessageExtractor(diagnosticsDirectory: dir, dateProvider: { referenceDate })

        // Use a Swift subclass of NSException — same scenario as a WebKit NSRangeException
        // subclass arriving through the NSUncaughtExceptionHandler.
        final class TestSwiftExceptionSubclass: NSException {}
        let exception = TestSwiftExceptionSubclass(name: NSExceptionName("TestSwiftExceptionSubclass"),
                                                   reason: "NSException subclass test reason",
                                                   userInfo: nil)
        try ext.writeDiagnostic(for: exception)

        guard let diag = ext.crashDiagnostic(for: referenceDate, pid: ProcessInfo().processIdentifier) else {
            XCTFail("diagnostic file not found after write")
            return
        }
        let data = try diag.diagnosticData()
        XCTAssertTrue(data.message.contains("TestSwiftExceptionSubclass"),
                      "subclass name must appear in diagnostic message; got: \(data.message)")
        XCTAssertTrue(data.message.contains("NSException subclass test reason"))
    }

    func testCrashDiagnosticWritingAndReading() throws {
        let fm = FileManager.default
        let referenceDate = Date()
        let date = formatter.string(from: referenceDate)
        let fileName = "\(date)-\(ProcessInfo().processIdentifier).log"
        let dir = fm.temporaryDirectory
        let url = dir.appendingPathComponent(fileName)
        extractor = CrashLogMessageExtractor(diagnosticsDirectory: dir, dateProvider: { referenceDate })

        let exception =  NSException(name: NSExceptionName(rawValue: "TestException"), reason: "Test crash message /with/file/path", userInfo: ["key1": "value1"])
        exception.setValue(["callStackSymbols": [
            "0   CoreFoundation                      0x00000001930072ec __exceptionPreprocess + 176,",
            "1   libobjc.A.dylib                     0x0000000192aee788 objc_exception_throw + 60,",
            "2   AppKit                              0x00000001968dc20c -[NSTableRowData _availableRowViewWhileUpdatingAtRow:] + 0,",
        ]], forKey: "reserved")

        try extractor.writeDiagnostic(for: exception)

        guard let diag = extractor.crashDiagnostic(for: referenceDate, pid: ProcessInfo().processIdentifier) else {
            XCTFail("could not find crash diagnostic")
            return
        }
        XCTAssertEqual(diag.url, url)
        XCTAssertEqual(formatter.string(from: diag.timestamp), date)
        XCTAssertEqual(diag.pid, ProcessInfo().processIdentifier)

        let r = try diag.diagnosticData()
        let resultJson = try JSONSerialization.jsonObject(with: JSONEncoder().encode(r))
        XCTAssertEqual(resultJson as! NSDictionary, [
            "message": """
            TestException: Test crash message <removed>
            key1: value1
            """,
            "stackTrace": [
                "0   CoreFoundation                      0x00000001930072ec __exceptionPreprocess + 176,",
                "1   libobjc.A.dylib                     0x0000000192aee788 objc_exception_throw + 60,",
                "2   AppKit                              0x00000001968dc20c -[NSTableRowData _availableRowViewWhileUpdatingAtRow:] + 0,",
            ]
        ] as NSDictionary)
    }

}

private class FileManagerMock: FileManager {

    var error: Error?
    var contents = [String]()

    override func contentsOfDirectory(atPath path: String) throws -> [String] {
        XCTAssertEqual(path, self.diagnosticsDirectory.path)
        if let error {
            throw error
        }
        return contents
    }

}
