//
//  WebContentHealthPixel.swift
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

import AIChat
import Core
import Foundation
import PixelKit
import WebKit

enum WebContentHealthPixel: PixelKit.Event {

    enum Surface: String, Codable {
        case search
        case duckai
        case other

        init(url: URL?) {
            // A Duck.ai chat URL also carries a search query, so check it first.
            if url?.isDuckAIURL == true {
                self = .duckai
            } else if url?.isDuckDuckGoSearch == true {
                self = .search
            } else {
                self = .other
            }
        }
    }

    /// What the page and app looked like when WebKit reported the hang. Yes/no only, so no URL leaves the device.
    struct PageContext: Codable {
        let surface: Surface
        let isLoading: Bool
        let isDesktopMode: Bool
        let isProtected: Bool
        let hasWebExtension: Bool

        var parameters: [String: String] {
            ["surface": surface.rawValue,
             "loading": String(isLoading),
             "desktop_mode": String(isDesktopMode),
             "protections": String(isProtected),
             "web_extension": String(hasWebExtension)]
        }
    }

    /// How a preview snapshot ended.
    enum SnapshotResult: String {
        /// The first attempt (`afterScreenUpdates = true`) answered in time.
        case success
        /// The first attempt timed out; the fallback (`afterScreenUpdates = false`) returned an image.
        case retryImage = "retry-image"
        /// The first attempt timed out; the fallback returned without an image.
        case retryNoImage = "retry-no-image"
        /// The first attempt timed out and so did the fallback.
        case retryTimeout = "retry-timeout"

        var isTimeout: Bool {
            switch self {
            case .success: return false
            case .retryImage, .retryNoImage, .retryTimeout: return true
            }
        }
    }

    case terminationReloadResult(outcome: TerminationReloadMonitor.Outcome,
                                 attempt: TerminationReloadMonitor.Attempt,
                                 reducedReload: Bool,
                                 blankFrameOptimizations: BlankFrameOptimizationsCohort)
    case unresponsive(context: PageContext, appState: String)
    case unresponsiveResult(outcome: WebContentFreezeMonitor.Outcome,
                            duration: WebContentFreezeMonitor.DurationBucket,
                            attempts: WebContentFreezeMonitor.AttemptsBucket,
                            appState: String,
                            leftTab: Bool,
                            context: PageContext)
    case previewSnapshotTimeout(result: SnapshotResult, unresponsive: Bool, appState: String)

    var name: String {
        switch self {
        case .terminationReloadResult: return "web-content_termination-reload-result"
        case .unresponsive: return "web-content_unresponsive-2"
        case .unresponsiveResult: return "web-content_unresponsive-result"
        case .previewSnapshotTimeout: return "web-content_preview-snapshot-timeout"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .terminationReloadResult(let outcome, let attempt, let reducedReload, let blankFrameOptimizations):
            return ["outcome": outcome.rawValue,
                    "recovery": attempt.recovery.rawValue,
                    "mode": attempt.mode.rawValue,
                    "termination": attempt.termination.rawValue,
                    "reduced_reload": String(reducedReload),
                    "blank_frame_optimizations": blankFrameOptimizations.rawValue]
        case .unresponsive(let context, let appState):
            return context.parameters.merging(["app_state": appState]) { $1 }
        case .unresponsiveResult(let outcome, let duration, let attempts, let appState, let leftTab, let context):
            return context.parameters.merging(["outcome": outcome.rawValue,
                                               "duration": duration.rawValue,
                                               "attempts": attempts.rawValue,
                                               "app_state": appState,
                                               "left_tab": String(leftTab)]) { $1 }
        case .previewSnapshotTimeout(let result, let unresponsive, let appState):
            return ["result": result.rawValue, "unresponsive": String(unresponsive), "app_state": appState]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }
    var namePrefix: PixelKitNamePrefix { .none }

}

/// Reports how the reload after a web content process termination ended: the first navigation that finishes or
/// fails after `begin`, or another termination before either. The reload without protections from the tab termination
/// error page is reported the same way.
struct TerminationReloadMonitor {

    enum Recovery: String {
        /// Reloaded from the termination callback.
        case immediate
        /// Reloaded when the app became active, after a termination in the background.
        case deferred
    }

    enum Outcome: String {
        case finished
        case failed
        case terminated
    }

    enum Mode: String {
        /// Reloaded with all user scripts.
        case normal
        /// Reloaded with only essential user scripts in subframes.
        case reduced
        /// Reloaded with user scripts in the main frame only: the reload without protections from the error page, and
        /// termination reloads of the page after it.
        case mainFrameOnly = "main_frame_only"
    }

    /// Which termination of the tab this reload follows, counted within the error page's time window.
    enum Termination: String {
        case first = "1"
        case second = "2"
        case thirdOrLater = "3-plus"

        init(count: Int) {
            switch count {
            case ...1: self = .first
            case 2: self = .second
            default: self = .thirdOrLater
            }
        }
    }

    /// What the reload was, reported with its result.
    struct Attempt: Equatable {
        let recovery: Recovery
        let mode: Mode
        let termination: Termination
    }

    /// How the page was last reloaded after a termination or from the error page, reported with the next error page.
    enum LastReload: String {
        case normal
        case reduced
        case mainFrameOnly = "main_frame_only"
        /// The Reload button on the error page.
        case errorPageReload = "error_page_reload"
        /// No reload since the last error page.
        case none

        init(_ mode: Mode) {
            switch mode {
            case .normal: self = .normal
            case .reduced: self = .reduced
            case .mainFrameOnly: self = .mainFrameOnly
            }
        }
    }

    private(set) var pendingAttempt: Attempt?
    private(set) var lastReload: LastReload = .none
    private let pixelFiring: (any PixelKitFiring)?
    private let isReducedReloadOn: () -> Bool
    private let blankFrameOptimizations: () -> BlankFrameOptimizationsCohort

    init(pixelFiring: (any PixelKitFiring)?,
         isReducedReloadOn: @escaping () -> Bool,
         blankFrameOptimizations: @escaping () -> BlankFrameOptimizationsCohort) {
        self.pixelFiring = pixelFiring
        self.isReducedReloadOn = isReducedReloadOn
        self.blankFrameOptimizations = blankFrameOptimizations
    }

    mutating func begin(_ attempt: Attempt) {
        pendingAttempt = attempt
        lastReload = LastReload(attempt.mode)
    }

    mutating func didReloadFromErrorPage() {
        lastReload = .errorPageReload
    }

    /// Returns the last reload for the error page being shown and clears it, so the next error page reports only
    /// reloads after this one.
    mutating func takeLastReload() -> LastReload {
        defer { lastReload = .none }
        return lastReload
    }

    mutating func didFinish() {
        end(.finished)
    }

    mutating func didFail(with error: Error) {
        // A cancelled reload keeps the result pending, so if the user then navigates elsewhere, that navigation's
        // result is reported for the reload. Tracking the reload's WKNavigation would fix this.
        let error = error as NSError
        let isCancellation = (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == WKError.WebKitErrorDomain && error.code == WKError.Code.frameLoadInterruptedByPolicyChange.rawValue)
        guard !isCancellation else { return }
        end(.failed)
    }

    mutating func didTerminate() {
        end(.terminated)
    }

    private mutating func end(_ outcome: Outcome) {
        guard let attempt = pendingAttempt else { return }
        pendingAttempt = nil
        let pixel = WebContentHealthPixel.terminationReloadResult(outcome: outcome,
                                                                  attempt: attempt,
                                                                  reducedReload: isReducedReloadOn(),
                                                                  blankFrameOptimizations: blankFrameOptimizations())
        pixelFiring?.fire(pixel, frequency: .dailyAndCount)
    }

}
