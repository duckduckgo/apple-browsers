//
//  PageTranslationSession.swift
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
import os.log

/// The page side of a translation: its text out, the translations back in.
@MainActor
public protocol PageTranslationBridging: AnyObject {
    func extract() async throws -> (units: [PageTranslationUnit], documentID: UUID)
    func apply(_ updates: [PageTranslationUpdate], from source: String, to target: String, in documentID: UUID) async throws -> Int
}

public protocol PageTranslating: Sendable {
    /// Whether the pair's model is in memory, so translating it won't load it first.
    func isLoaded(_ pairID: String) async -> Bool
    func needsDownload(_ pairID: String) async -> Bool
    /// Makes the pair ready to translate, reporting download progress from 0 to 1; only 1 when it's installed.
    func prepare(_ pairID: String) -> AsyncThrowingStream<Double, Error>
    func translate(_ units: [PageTranslationUnit], pairID: String) async throws -> [PageTranslationUpdate]
}

extension PageTranslator: PageTranslating {}

/// Where a translation shows its progress.
@MainActor
public protocol PageTranslationProgress: AnyObject {
    func translationDidProgress(_ progress: PageTranslationSession.Progress)
    /// Called once when a translation ends, after its last state change; never after `cancel()`.
    func translationDidFinish()
    func translationStateDidChange(_ state: PageTranslationSession.State)
    /// Only when nothing was written: a page that's partly translated stays as it is, without an error.
    func translationDidFail(_ failure: PageTranslationFailure)
}

/// Why a translation wrote nothing.
public enum PageTranslationFailure: Equatable, Sendable {
    case offline
    case notEnoughStorage
    case downloadFailed
    /// The pair was ready, but nothing on the page was translated.
    case translationFailed

    /// A lost connection mid-download stays `downloadFailed`, with Retry, since it often comes back.
    init(downloadError error: Error) {
        // The cause can sit under another error, so the whole chain of underlying errors is checked.
        let errors = Array(sequence(first: error as NSError) { $0.userInfo[NSUnderlyingErrorKey] as? NSError })
        if errors.contains(where: Self.isOffline) {
            self = .offline
        } else if errors.contains(where: Self.isOutOfSpace) {
            self = .notEnoughStorage
        } else {
            self = .downloadFailed
        }
    }

    private static func isOffline(_ error: NSError) -> Bool {
        error.domain == NSURLErrorDomain && [NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed].contains(error.code)
    }

    /// A full disk has no error of its own: it shows up as a Cocoa or POSIX error.
    private static func isOutOfSpace(_ error: NSError) -> Bool {
        (error.domain == NSCocoaErrorDomain && error.code == NSFileWriteOutOfSpaceError)
            || (error.domain == NSPOSIXErrorDomain && error.code == Int(ENOSPC))
    }
}

/// Translates one tab's page: extracts its text, then translates and writes it back one batch at a time,
/// visible text first. The bridge stops a translation when the page changes, by failing its requests with
/// `CancellationError`; `cancel()` stops it when the tab starts leaving the page.
@MainActor
public final class PageTranslationSession {

    private let bridge: PageTranslationBridging
    private let translator: PageTranslating
    private let batchCharacterLimit: () -> Int
    private let report: PageTranslationEventReporter
    private weak var progress: PageTranslationProgress?
    private var task: Task<Void, Never>?
    /// How many translations the page has written, across batches.
    private var written = 0
    /// Where a translation is, so a failure says which step failed.
    private var stage = PageTranslationEvent.Stage.extract

    public enum State: Equatable {
        case idle
        /// Downloading, or the visible part isn't written yet.
        case translating
        /// Some text is written: the visible part is done and the rest may still be translating, or it failed partway.
        case partiallyTranslated
        /// Every batch was written.
        case fullyTranslated
    }

    public private(set) var state = State.idle

    /// Each phase reports from 0 to 1. A download is reported only when the pair isn't installed.
    public enum Progress: Equatable {
        case downloading(Double)
        /// The share of the page's units written so far.
        case translating(Double)
    }

    var isTranslating: Bool { task != nil }

    /// - Parameter batchCharacterLimit: read when each translation starts, so a config update applies to the next one.
    public init(bridge: PageTranslationBridging,
                translator: PageTranslating,
                batchCharacterLimit: @escaping () -> Int,
                progress: PageTranslationProgress,
                report: @escaping PageTranslationEventReporter = { _ in }) {
        self.bridge = bridge
        self.translator = translator
        self.batchCharacterLimit = batchCharacterLimit
        self.progress = progress
        self.report = report
    }

    /// Ignored while a translation is running.
    public func start(_ offer: TranslationOffer) {
        guard task == nil else { return }
        written = 0
        setState(.translating)
        task = Task {
            await translate(offer)
            task = nil
        }
    }

    /// Stops before the next batch and reports no more progress, nor a finish.
    public func cancel() {
        task?.cancel()
        setState(.idle)
    }

    private func translate(_ offer: TranslationOffer) async {
        var translatedAll = false
        var isPreparing = true
        var failure = PageTranslationFailure.translationFailed
        stage = .extract
        do {
            let downloaded = try await prepare(offer)
            isPreparing = false
            if downloaded {
                // Reading and batching a big page takes a while; the download is done, so stop showing it.
                progress?.translationDidProgress(.translating(0))
            }
            let start = Self.now
            let coldEngine = await !translator.isLoaded(offer.pairID)
            let (units, documentID) = try await bridge.extract()
            var pageProgress = PageProgress(tracking: units)
            let limit = batchCharacterLimit()
            // Measuring every HTML unit takes long enough on a big page to stall scrolling, so batching runs off the main actor.
            let batches = await Task.detached { PageTranslationBatches.make(units, characterLimit: limit) }.value
            for batch in batches {
                written += try await translateAndApply(batch, offer: offer, in: documentID)
                advance(&pageProgress, past: batch)
                if pageProgress.isVisiblePartDone && written > 0 && !Task.isCancelled {
                    visiblePartDidTranslate(offer, since: start, coldEngine: coldEngine, units: units.count)
                }
            }
            translatedAll = true
            if written > 0 && !Task.isCancelled {
                report(.pageTranslated(pairID: offer.pairID, duration: Self.now - start, coldEngine: coldEngine, units: units.count,
                                       written: written))
            }
            Logger.webPageTranslation.info("Page translation: applied \(self.written, privacy: .public) of \(units.count, privacy: .public) units")
        } catch is CancellationError {
            Logger.webPageTranslation.info("Page translation cancelled")
            setState(.idle)
            return
        } catch {
            logFailure(error)
            if isPreparing {
                failure = PageTranslationFailure(downloadError: error)
                report(.downloadFailed(pairID: offer.pairID, reason: .init(error), error: error))
            } else {
                report(.translationFailed(stage: stage, partial: written > 0, pairID: offer.pairID, error: error))
            }
        }
        if written == 0 || Task.isCancelled {
            setState(.idle)
        } else {
            setState(translatedAll ? .fullyTranslated : .partiallyTranslated)
        }
        if !Task.isCancelled {
            progress?.translationDidFinish()
        }
        if written == 0 && !Task.isCancelled {
            progress?.translationDidFail(failure)
        }
    }

    /// The first time, the page turns partly translated and the viewport's time is reported.
    private func visiblePartDidTranslate(_ offer: TranslationOffer, since start: TimeInterval, coldEngine: Bool, units: Int) {
        guard state != .partiallyTranslated else { return }
        setState(.partiallyTranslated)
        report(.viewportTranslated(pairID: offer.pairID, duration: Self.now - start, coldEngine: coldEngine, units: units))
    }

    /// Waits for the pair's model, reporting its download if it has one; an installed pair reports only 1.
    /// - Returns: whether it had to download.
    private func prepare(_ offer: TranslationOffer) async throws -> Bool {
        let start = Self.now
        var downloads = false
        for try await fraction in translator.prepare(offer.pairID) {
            downloads = downloads || fraction < 1
            if downloads {
                progress?.translationDidProgress(.downloading(fraction))
            }
        }
        // A cancel ends the stream rather than throwing; the download carries on for whoever asks next.
        try Task.checkCancellation()
        if downloads {
            report(.downloadCompleted(pairID: offer.pairID, duration: Self.now - start, bytes: offer.downloadBytes))
        }
        return downloads
    }

    /// - Returns: how many of the batch's translations the page wrote.
    private func translateAndApply(_ batch: [PageTranslationUnit], offer: TranslationOffer, in documentID: UUID) async throws -> Int {
        try Task.checkCancellation()
        stage = .translate
        let updates = try await translator.translate(batch, pairID: offer.pairID)
        try Task.checkCancellation()
        stage = .apply
        return try await bridge.apply(updates, from: offer.source, to: offer.target, in: documentID)
    }

    private func advance(_ pageProgress: inout PageProgress, past batch: [PageTranslationUnit]) {
        guard !Task.isCancelled else { return }
        pageProgress.add(batch)
        progress?.translationDidProgress(.translating(pageProgress.fraction))
    }

    private func setState(_ newState: State) {
        guard state != newState else { return }
        state = newState
        progress?.translationStateDidChange(newState)
    }

    /// Seconds since boot: unlike the wall clock, it never jumps while a translation runs.
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func logFailure(_ error: Error) {
        // TranslateKit's errors aren't LocalizedError, so the reason is only in the description; it may quote the page.
        Logger.webPageTranslation.error("""
            Page translation failed: \(error.localizedDescription, privacy: .public) \
            \(String(describing: error), privacy: .private)
            """)
    }
}

/// Progress counts every unit on the page. The visible units are counted apart, since writing them is what makes
/// the page partly translated. A page with nothing visible counts all its units as visible.
private struct PageProgress {

    private let isVisible: (PageTranslationUnit) -> Bool
    private let total: Int
    private let visibleTotal: Int
    private var done = 0
    private var visibleDone = 0

    init(tracking units: [PageTranslationUnit]) {
        let isVisible: (PageTranslationUnit) -> Bool = units.contains(where: \.isVisible) ? { $0.isVisible } : { _ in true }
        self.isVisible = isVisible
        self.total = units.count
        self.visibleTotal = units.filter(isVisible).count
    }

    /// Never true for a page with no units.
    var isVisiblePartDone: Bool { visibleTotal > 0 && visibleDone == visibleTotal }

    var fraction: Double { Double(done) / Double(total) }

    mutating func add(_ batch: [PageTranslationUnit]) {
        done += batch.count
        visibleDone += batch.filter(isVisible).count
    }
}
