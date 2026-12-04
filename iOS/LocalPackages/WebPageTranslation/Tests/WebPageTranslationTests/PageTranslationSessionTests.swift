//
//  PageTranslationSessionTests.swift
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
import Testing
@testable import WebPageTranslation

@MainActor
@Suite
struct PageTranslationSessionTests {

    private final class FakeBridge: PageTranslationBridging {
        var units: [PageTranslationUnit] = []
        var extractError: Error?
        var applied: [(updates: [PageTranslationUpdate], source: String, target: String, documentID: UUID)] = []
        let documentID = UUID()
        /// With `suspendsApply`, each apply waits until `resumeApply()`.
        var suspendsApply = false
        private var applyContinuation: CheckedContinuation<Void, Never>?

        /// When set, the n-th apply reports `writes[n]` written instead of every update.
        var writes: [Int] = []
        /// The 0-based apply that throws.
        var applyFailsOnCall: Int?
        var isApplySuspended: Bool { applyContinuation != nil }

        func resumeApply() {
            applyContinuation?.resume()
            applyContinuation = nil
        }

        func extract() async throws -> (units: [PageTranslationUnit], documentID: UUID) {
            if let extractError { throw extractError }
            return (units, documentID)
        }

        func apply(_ updates: [PageTranslationUpdate], from source: String, to target: String, in documentID: UUID) async throws -> Int {
            applied.append((updates, source, target, documentID))
            if applied.count - 1 == applyFailsOnCall {
                throw ExtractFailure()
            }
            if suspendsApply {
                await withCheckedContinuation { applyContinuation = $0 }
            }
            return writes.isEmpty ? updates.count : writes[applied.count - 1]
        }
    }

    /// Answers with each unit's text plus " (en)"; with `suspends`, waits until `resume()`.
    private final class FakeTranslator: PageTranslating, @unchecked Sendable {
        var suspends = false
        /// The 0-based call that throws.
        var failsOnCall: Int?
        private(set) var calls: [(units: [PageTranslationUnit], pairID: String)] = []
        private var continuation: CheckedContinuation<Void, Never>?

        var isSuspended: Bool { continuation != nil }

        func translate(_ units: [PageTranslationUnit], pairID: String) async throws -> [PageTranslationUpdate] {
            calls.append((units, pairID))
            if calls.count - 1 == failsOnCall {
                throw ExtractFailure()
            }
            if suspends {
                await withCheckedContinuation { continuation = $0 }
            }
            return units.map { PageTranslationUpdate(id: $0.id, text: "\($0.text) (en)") }
        }

        func resume() {
            continuation?.resume()
            continuation = nil
        }

        /// The pair is installed unless a test gives `prepare` a download to report: `downloadProgress`, then
        /// `downloadError` or the end, or a download held open with `holdsDownload` until the session stops listening.
        var downloadProgress: [Double] = []
        var downloadError: Error?
        var holdsDownload = false
        private(set) var stoppedListening = false
        private(set) var isDownloadHeld = false

        /// Whether the pair's model is already in memory when a translation starts.
        var isModelLoaded = true

        func isLoaded(_ pairID: String) async -> Bool { isModelLoaded }

        func needsDownload(_ pairID: String) async -> Bool {
            !downloadProgress.isEmpty || downloadError != nil || holdsDownload
        }

        func prepare(_ pairID: String) -> AsyncThrowingStream<Double, Error> {
            AsyncThrowingStream { continuation in
                guard !downloadProgress.isEmpty || downloadError != nil || holdsDownload else {
                    continuation.yield(1)
                    continuation.finish()
                    return
                }
                downloadProgress.forEach { continuation.yield($0) }
                if holdsDownload {
                    continuation.onTermination = { [weak self] _ in self?.stoppedListening = true }
                    isDownloadHeld = true
                    return
                }
                continuation.finish(throwing: downloadError)
            }
        }
    }

    private final class ProgressSpy: PageTranslationProgress {
        var events: [String] = []
        var states: [PageTranslationSession.State] = []
        var failures: [PageTranslationFailure] = []

        /// Also records each state in `events`, so a test can check where it falls among the progress calls.
        var recordsStatesInEvents = false

        func translationStateDidChange(_ state: PageTranslationSession.State) {
            states.append(state)
            if recordsStatesInEvents { events.append("state:\(state)") }
        }
        func translationDidFail(_ failure: PageTranslationFailure) { failures.append(failure) }
        func translationDidProgress(_ progress: PageTranslationSession.Progress) {
            switch progress {
            case .downloading(let fraction): events.append("downloading \(fraction)")
            case .translating(let fraction): events.append("translating \(fraction)")
            }
        }
        func translationDidFinish() { events.append("finish") }
    }

    private struct ExtractFailure: Error {}

    private let bridge = FakeBridge()
    private let translator = FakeTranslator()
    private let progress = ProgressSpy()
    private let offer = TranslationOffer(source: "fr", target: "en", pairID: "fr-en-base", downloadBytes: 0)
    private let recorder = EventRecorder()

    private func makeSession(characterLimit: @escaping () -> Int = { 2000 }) -> PageTranslationSession {
        PageTranslationSession(bridge: bridge, translator: translator, batchCharacterLimit: characterLimit, progress: progress,
                               report: recorder.report)
    }

    /// The failure events reported, as `stage partial pairID`.
    private var reportedFailures: [String] {
        recorder.events.compactMap {
            switch $0 {
            case .translationFailed(let stage, let partial, let pairID, _): return "\(stage.rawValue) \(partial) \(pairID)"
            case .downloadFailed(let pairID, let reason, _): return "download \(reason.rawValue) \(pairID)"
            default: return nil
            }
        }
    }

    /// The timing events reported, as `name pairID detail`, durations left out.
    private var reportedTimings: [String] {
        recorder.events.compactMap {
            switch $0 {
            case .downloadCompleted(let pairID, let duration, let bytes):
                return duration >= 0 ? "download \(pairID) \(bytes)" : nil
            case .viewportTranslated(let pairID, let duration, let coldEngine, let units):
                return duration >= 0 ? "viewport \(pairID) cold:\(coldEngine) units:\(units)" : nil
            case .pageTranslated(let pairID, let duration, let coldEngine, let units, let written):
                return duration >= 0 ? "page \(pairID) cold:\(coldEngine) units:\(units) written:\(written)" : nil
            default: return nil
            }
        }
    }

    @available(iOS 16, macOS 13, *)
    @Test("a download reports its completion with the offer's size", .timeLimit(.minutes(1)))
    func downloadReportsCompletedWithOfferBytes() async {
        bridge.units = units(visible: [1])
        translator.downloadProgress = [0.5, 1]
        let session = PageTranslationSession(bridge: bridge, translator: translator, batchCharacterLimit: { 2000 }, progress: progress,
                                             report: recorder.report)

        session.start(TranslationOffer(source: "fr", target: "en", pairID: "fr-en-base", downloadBytes: 42))
        await waitUntilDone(session)

        #expect(reportedTimings.first == "download fr-en-base 42")
    }

    @available(iOS 16, macOS 13, *)
    @Test("the viewport is reported once, when its units are written, then the whole page; cold when the model wasn't loaded",
          .timeLimit(.minutes(1)), arguments: [true, false])
    func viewportReportedOnceWhenVisiblePartDone(modelLoaded: Bool) async {
        bridge.units = units(visible: [1, 2, 3])
        translator.isModelLoaded = modelLoaded
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        let cold = !modelLoaded
        #expect(reportedTimings == ["viewport fr-en-base cold:\(cold) units:5", "page fr-en-base cold:\(cold) units:5 written:5"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a page with no units reports no timing", .timeLimit(.minutes(1)))
    func emptyPageReportsNoTiming() async {
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(reportedTimings.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("a failed extract reports the extract stage, with nothing written", .timeLimit(.minutes(1)))
    func extractFailureReportsExtractStage() async {
        bridge.extractError = ExtractFailure()
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(reportedFailures == ["extract false fr-en-base"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a failed translation reports the translate stage", .timeLimit(.minutes(1)))
    func translateFailureReportsTranslateStage() async {
        bridge.units = units(visible: [1])
        translator.failsOnCall = 0
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(reportedFailures == ["translate false fr-en-base"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("an apply that fails after one was written reports a partial failure", .timeLimit(.minutes(1)))
    func midwayFailureReportsPartial() async {
        bridge.units = units(visible: [1])
        bridge.applyFailsOnCall = 1
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(reportedFailures == ["apply true fr-en-base"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a failed download reports a download failure, not a translation failure", .timeLimit(.minutes(1)))
    func downloadFailureReportsDownloadFailed() async {
        translator.downloadProgress = [0.5]
        translator.downloadError = URLError(.timedOut)
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(reportedFailures == ["download other fr-en-base"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a cancelled translation reports nothing", .timeLimit(.minutes(1)))
    func cancelReportsNothing() async {
        bridge.units = units(visible: [1])
        translator.suspends = true
        let session = makeSession()

        session.start(offer)
        while !translator.isSuspended { await Task.yield() }
        session.cancel()
        translator.resume()
        await waitUntilDone(session)

        #expect(recorder.events.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("a successful translation reports no failure", .timeLimit(.minutes(1)))
    func successReportsNoFailure() async {
        bridge.units = units(visible: [1])
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(reportedFailures.isEmpty)
    }

    private func waitUntilDone(_ session: PageTranslationSession) async {
        while session.isTranslating {
            await Task.yield()
        }
    }

    /// Five one-character units, ids 1 to 5; `visible` lists the ones in the viewport.
    private func units(visible: Set<Int>) -> [PageTranslationUnit] {
        (1...5).map { PageTranslationUnit(id: $0, text: "\($0)", html: false, vp: visible.contains($0) ? 1 : 0) }
    }

    @available(iOS 16, macOS 13, *)
    @Test("start extracts, translates and applies to the extracted document", .timeLimit(.minutes(1)))
    func startExtractsTranslatesAndApplies() async {
        bridge.units = [PageTranslationUnit(id: 1, text: "Bonjour", html: false, vp: 1),
                        PageTranslationUnit(id: 2, text: "Merci", html: false, vp: 0)]
        let session = makeSession()

        session.start(offer)
        #expect(session.isTranslating)
        await waitUntilDone(session)

        #expect(translator.calls.map(\.pairID) == ["fr-en-base", "fr-en-base"])
        #expect(bridge.applied.flatMap(\.updates) == [PageTranslationUpdate(id: 1, text: "Bonjour (en)"),
                                                      PageTranslationUpdate(id: 2, text: "Merci (en)")])
        #expect(bridge.applied.allSatisfy { $0.source == "fr" && $0.target == "en" && $0.documentID == bridge.documentID })
    }

    @available(iOS 16, macOS 13, *)
    @Test("batches are translated and applied one at a time, visible units first", .timeLimit(.minutes(1)))
    func appliesOneBatchAtATimeVisibleFirst() async {
        bridge.units = units(visible: [5])
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(translator.calls.map { $0.units.map(\.id) } == [[5], [1, 2], [3, 4]])
        #expect(bridge.applied.map { $0.updates.map(\.id) } == [[5], [1, 2], [3, 4]])
    }

    @available(iOS 16, macOS 13, *)
    @Test("progress moves after each applied batch, then finishes, with all units visible or none",
          .timeLimit(.minutes(1)), arguments: [Set(1...5), []])
    func reportsProgressPerBatch(visible: Set<Int>) async {
        bridge.units = units(visible: visible)
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.events == ["translating 0.4", "translating 0.8", "translating 1.0", "finish"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("progress tracks the whole page, visible units first", .timeLimit(.minutes(1)))
    func tracksTheWholePageVisibleFirst() async {
        bridge.units = units(visible: [5])
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.events == ["translating 0.2", "translating 0.6", "translating 1.0", "finish"])
        #expect(bridge.applied.count == 3)
    }

    @available(iOS 16, macOS 13, *)
    @Test("the batch character limit is read when a translation starts", .timeLimit(.minutes(1)))
    func readsBatchCharacterLimitAtStart() async {
        bridge.units = units(visible: [])
        var limit = 2
        let session = makeSession(characterLimit: { limit })
        limit = 100

        session.start(offer)
        await waitUntilDone(session)

        #expect(bridge.applied.count == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("cancel stops before the next apply and reports no progress", .timeLimit(.minutes(1)))
    func cancelDoesNotFinishProgress() async {
        bridge.units = units(visible: [5])
        translator.suspends = true
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        while !translator.isSuspended {
            await Task.yield()
        }
        session.cancel()
        translator.resume()
        await waitUntilDone(session)

        #expect(translator.calls.count == 1)
        #expect(bridge.applied.isEmpty)
        #expect(progress.events.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("an apply that returns after a cancel reports no progress", .timeLimit(.minutes(1)))
    func applyAfterCancelReportsNothing() async {
        bridge.units = units(visible: [5])
        bridge.suspendsApply = true
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        while !bridge.isApplySuspended {
            await Task.yield()
        }
        session.cancel()
        bridge.resumeApply()
        await waitUntilDone(session)

        #expect(bridge.applied.count == 1)
        #expect(progress.events.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("the download and the translation each report progress from zero", .timeLimit(.minutes(1)))
    func downloadThenTranslateEachFillFromZero() async {
        bridge.units = units(visible: Set(1...5))
        translator.downloadProgress = [0.5, 1]
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.events == ["downloading 0.5", "downloading 1.0", "translating 0.0", "translating 1.0", "finish"])
        #expect(bridge.applied.count == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("cancelling during the download stops the session without a finish", .timeLimit(.minutes(1)))
    func cancelDuringDownloadStopsTheSession() async {
        bridge.units = units(visible: [5])
        translator.downloadProgress = [0.5]
        translator.holdsDownload = true
        let session = makeSession()

        session.start(offer)
        // Stops when the time limit cancels the test, so a session that never downloads fails instead of hanging.
        while (!translator.isDownloadHeld || progress.events.isEmpty) && !Task.isCancelled {
            await Task.yield()
        }
        session.cancel()
        await waitUntilDone(session)

        #expect(translator.stoppedListening)
        #expect(translator.calls.isEmpty)
        #expect(bridge.applied.isEmpty)
        #expect(progress.events == ["downloading 0.5"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a failed download ends the translation and reports a finish", .timeLimit(.minutes(1)))
    func downloadFailureFinishesQuietly() async {
        bridge.units = units(visible: [5])
        translator.downloadProgress = [0.5]
        translator.downloadError = PageTranslatorError.notInstalled("fr-en-base")
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(translator.calls.isEmpty)
        #expect(bridge.applied.isEmpty)
        #expect(progress.events == ["downloading 0.5", "finish"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a cancel after a batch was applied reports no finish", .timeLimit(.minutes(1)))
    func cancelReportsNoFinish() async {
        bridge.units = units(visible: [])
        bridge.suspendsApply = true
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        while !bridge.isApplySuspended {
            await Task.yield()
        }
        bridge.resumeApply()
        while !(bridge.isApplySuspended && bridge.applied.count == 2) {
            await Task.yield()
        }
        session.cancel()
        bridge.resumeApply()
        await waitUntilDone(session)

        #expect(progress.events == ["translating 0.4"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("finish comes after the final state change", .timeLimit(.minutes(1)))
    func finishFollowsTheFinalState() async {
        bridge.units = units(visible: [5])
        progress.recordsStatesInEvents = true
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.events.suffix(2) == ["state:fullyTranslated", "finish"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a page with no units finishes at once", .timeLimit(.minutes(1)))
    func zeroUnitsFinishes() async {
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(translator.calls.isEmpty)
        #expect(progress.events == ["finish"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("an error ends the translation and reports a finish", .timeLimit(.minutes(1)))
    func errorFinishesProgress() async {
        bridge.extractError = ExtractFailure()
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(translator.calls.isEmpty)
        #expect(bridge.applied.isEmpty)
        #expect(progress.events == ["finish"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("start while translating is ignored", .timeLimit(.minutes(1)))
    func startWhileTranslatingIsIgnored() async {
        bridge.units = [PageTranslationUnit(id: 1, text: "Bonjour", html: false, vp: 1)]
        translator.suspends = true
        let session = makeSession()

        session.start(offer)
        while !translator.isSuspended {
            await Task.yield()
        }
        session.start(offer)
        translator.resume()
        await waitUntilDone(session)

        #expect(translator.calls.count == 1)
        #expect(bridge.applied.count == 1)
    }

    @available(iOS 16, macOS 13, *)
    @Test("the visible units applying makes the page partly translated, then the rest fully translated", .timeLimit(.minutes(1)))
    func partlyThenFullyTranslated() async {
        bridge.units = units(visible: [5])
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.states == [.translating, .partiallyTranslated, .fullyTranslated])
        #expect(session.state == .fullyTranslated)
    }

    @available(iOS 16, macOS 13, *)
    @Test("nothing written goes back to idle when the translation ends", .timeLimit(.minutes(1)))
    func idleWhenNothingWasWritten() async {
        bridge.units = units(visible: [5])
        bridge.writes = [0, 0, 0]
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.states == [.translating, .idle])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a later batch that writes after an empty viewport makes the page partly translated", .timeLimit(.minutes(1)))
    func translatedWhenALaterBatchWrites() async {
        bridge.units = units(visible: [5])
        bridge.writes = [0, 2, 0]
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.states == [.translating, .partiallyTranslated, .fullyTranslated])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a failure after something was written leaves the page partly translated", .timeLimit(.minutes(1)))
    func failureAfterAWriteIsViewportTranslated() async {
        bridge.units = units(visible: [])
        translator.failsOnCall = 1
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.states == [.translating, .partiallyTranslated])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a failure before anything was written goes back to idle", .timeLimit(.minutes(1)))
    func failureBeforeAWriteGoesBackToIdle() async {
        bridge.extractError = ExtractFailure()
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.states == [.translating, .idle])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a page with no units goes back to idle", .timeLimit(.minutes(1)))
    func noUnitsGoesBackToIdle() async {
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.states == [.translating, .idle])
    }

    @available(iOS 16, macOS 13, *)
    @Test("an apply that returns after a cancel leaves the page idle", .timeLimit(.minutes(1)))
    func applyAfterCancelStaysIdle() async {
        bridge.units = units(visible: [5])
        bridge.suspendsApply = true
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        while !bridge.isApplySuspended {
            await Task.yield()
        }
        bridge.resumeApply()
        while bridge.applied.count < 2 || !bridge.isApplySuspended {
            await Task.yield()
        }
        session.cancel()
        bridge.resumeApply()
        await waitUntilDone(session)

        #expect(progress.states == [.translating, .partiallyTranslated, .idle])
    }

    @available(iOS 16, macOS 13, *)
    @Test("cancel goes back to idle", .timeLimit(.minutes(1)))
    func cancelGoesBackToIdle() async {
        bridge.units = units(visible: [5])
        translator.suspends = true
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        while !translator.isSuspended {
            await Task.yield()
        }
        session.cancel()
        translator.resume()
        await waitUntilDone(session)

        #expect(progress.states == [.translating, .idle])
        #expect(progress.failures.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("a failed download reports why", .timeLimit(.minutes(1)), arguments: [
        (URLError(.notConnectedToInternet) as Error, PageTranslationFailure.offline),
        (URLError(.dataNotAllowed), .offline),
        (CocoaError(.fileReadUnknown, userInfo: [NSUnderlyingErrorKey: URLError(.notConnectedToInternet)]), .offline),
        (URLError(.networkConnectionLost), .downloadFailed),
        (CocoaError(.fileWriteOutOfSpace), .notEnoughStorage),
        (URLError(.cannotWriteToFile, userInfo: [NSUnderlyingErrorKey: POSIXError(.ENOSPC)]), .notEnoughStorage),
        (URLError(.timedOut), .downloadFailed),
        (PageTranslatorError.notInstalled("fr-en-base"), .downloadFailed)
    ])
    func downloadFailureReportsWhy(error: Error, failure: PageTranslationFailure) async {
        bridge.units = units(visible: [5])
        translator.downloadError = error
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.failures == [failure])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a failure before anything was written reports that the page wasn't translated", .timeLimit(.minutes(1)))
    func failureBeforeAWriteReportsTranslationFailed() async {
        bridge.extractError = ExtractFailure()
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.failures == [.translationFailed])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a page with nothing to translate reports that the page wasn't translated", .timeLimit(.minutes(1)))
    func noUnitsReportsTranslationFailed() async {
        let session = makeSession()

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.failures == [.translationFailed])
    }

    @available(iOS 16, macOS 13, *)
    @Test("a failure after something was written reports nothing", .timeLimit(.minutes(1)))
    func failureAfterAWriteReportsNothing() async {
        bridge.units = units(visible: [])
        translator.failsOnCall = 1
        let session = makeSession(characterLimit: { 2 })

        session.start(offer)
        await waitUntilDone(session)

        #expect(progress.failures.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("cancelling during the download reports nothing", .timeLimit(.minutes(1)))
    func cancelDuringDownloadReportsNothing() async {
        translator.downloadProgress = [0.5]
        translator.holdsDownload = true
        let session = makeSession()

        session.start(offer)
        while !translator.isDownloadHeld && !Task.isCancelled {
            await Task.yield()
        }
        session.cancel()
        await waitUntilDone(session)

        #expect(progress.failures.isEmpty)
    }
}
