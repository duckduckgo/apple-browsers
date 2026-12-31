//
//  Instruments.swift
//  Core
//
//  Copyright © 2019 DuckDuckGo. All rights reserved.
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
import os

#if DEBUG || ALPHA
import AppStatistics

/// Only the intervals requested by the local UI performance suite emit signposts.
@MainActor
final class BrowserPerformanceInterval {
    static let launch = BrowserPerformanceInterval("LaunchToSearchFocus")
    static let launchKeyboard = BrowserPerformanceInterval("LaunchToKeyboard")
    static let launchNavigation = BrowserPerformanceInterval("LaunchToPageReady")
    static let restore = BrowserPerformanceInterval("LaunchToRestoredPage")
    static let external = BrowserPerformanceInterval("LaunchToExternalPage")
    static let resume = BrowserPerformanceInterval("ResumeToAppReady")
    static let resumeExternal = BrowserPerformanceInterval("ResumeToSharedPage")
    static let resumeKeyboard = BrowserPerformanceInterval("ResumeToKeyboard")
    static let resumeNavigation = BrowserPerformanceInterval("ResumeToPageReady")
    static let navigation = BrowserPerformanceInterval("SubmitToPageReady")
    static let firstEdit = BrowserPerformanceInterval("FirstEditToPageReady")
    static let suggestion = BrowserPerformanceInterval("FirstEditToSuggestion")
    static let addressBar = BrowserPerformanceInterval("AddressBarToKeyboard")
    static let searchTap = BrowserPerformanceInterval("SearchTapToKeyboard")
    static let searchTapNavigation = BrowserPerformanceInterval("SearchTapToPageReady")
    static let openSwitcher = BrowserPerformanceInterval("OpenTabSwitcher")
    static let menu = BrowserPerformanceInterval("OpenBrowsingMenu")
    static let settings = BrowserPerformanceInterval("MenuToSettings")
    static let fireConfirmation = BrowserPerformanceInterval("OpenFireConfirmation")
    static let selectedPage = BrowserPerformanceInterval("SelectTabToPage")
    static let selectedTabReady = BrowserPerformanceInterval("SelectTabToReady")
    static let directTabPage = BrowserPerformanceInterval("DirectTabToPage")
    static let directTabSelection = BrowserPerformanceInterval("DirectTabToSelection")
    static let directTabReady = BrowserPerformanceInterval("DirectTabToReady")
    static let newTab = BrowserPerformanceInterval("NewTabToKeyboard")
    static let newTabNavigation = BrowserPerformanceInterval("NewTabToPageReady")
    static let switchTab = BrowserPerformanceInterval("SelectTabToDismissal")
    static let back = BrowserPerformanceInterval("BackToPage")
    static let forward = BrowserPerformanceInterval("ForwardToPage")
    static let linkPreview = BrowserPerformanceInterval("LinkMenuToPreview")
    static let openLinkPage = BrowserPerformanceInterval("OpenLinkToPage")
    static let openLinkReady = BrowserPerformanceInterval("OpenLinkToReady")

    static func beginSearchTap() {
        searchTap?.begin(oncePerLaunch: true)
        searchTapNavigation?.begin(oncePerLaunch: true)
    }

    func beginSubmission(to url: URL, usesCover: Bool, isAIChatEnabled: Bool) {
        begin()
        // A full-width iPad uses no cover. Match the final URL, including the browser's search parameters.
        guard !usesCover else { return }
        let target = url.isDuckDuckGoSearch ? url.applyingDuckAIParams(isAIChatEnabled: isAIChatEnabled).applyingSearchHeaderParams() : url
        destination = target.absoluteString
    }

    static func endSubmission() {
        guard navigation?.state != nil else { return }
        navigation?.end()
        firstEdit?.end()
        newTabNavigation?.end()
        searchTapNavigation?.end()
        resumeNavigation?.end()
        launchNavigation?.end()
    }

    static func pageLoad(to url: URL) -> BrowserPerformanceInterval? {
        [restore, external, resumeExternal, back, forward, selectedPage, directTabPage, linkPreview, openLinkPage, navigation].compactMap { $0 }.first {
            $0.state != nil && $0.destination == url.absoluteString
        }
    }

    static func beginDirectTabSwitch() {
        directTabReady?.begin()
        directTabSelection?.begin()
        directTabPage?.begin()
    }

    static func endDirectTabSelection() {
        directTabSelection?.end()
        endDirectSwitchIfReady()
    }

    static func endDirectSwitchIfReady() {
        guard let directTabReady, directTabSelection?.state == nil, directTabPage?.state == nil else { return }
        directTabReady.end()
    }

    /// A tab can finish drawing while the switcher still covers it.
    static func endTabSelectionIfReady() {
        guard let selectedTabReady, switchTab?.state == nil, selectedPage?.state == nil else { return }
        selectedTabReady.end()
    }

    private let name: StaticString
    private var destination: String?
    private let signposter = OSSignposter(subsystem: "com.duckduckgo.instrumentation", category: "BrowserPerformance")
    private var state: OSSignpostIntervalState?
    private var hasStarted = false

    private init?(_ name: StaticString) {
        let environment = ProcessInfo.processInfo.environment
        let requested = environment["DDG_PERFORMANCE_METRIC"]
        guard requested?.components(separatedBy: ",").contains(name.description) == true else { return nil }
        self.name = name
        destination = environment["DDG_PERFORMANCE_URL_\(name)"]
    }

    func begin(oncePerLaunch: Bool = false) {
        guard state == nil, !oncePerLaunch || !hasStarted else { return }
        hasStarted = true
        state = signposter.beginInterval(name, id: signposter.makeSignpostID())
    }

    func end() {
        guard let state else { return }
        signposter.endInterval(name, state)
        self.state = nil
    }
}
#endif

public class Instruments {

    public enum TimedEvent: String {
        case fetchingContentBlockerData

        case loadingDisconnectMeStore
        case loadingEasylistStore

        case tabInitialisation

        case clearingData

        case injectScripts
    }

    static public let shared = Instruments()

    static var eventsLog = OSLog(subsystem: "com.duckduckgo.instrumentation", category: "Events")

    public func startTimedEvent(_ event: TimedEvent, info: String? = nil) -> Any? {
        if #available(iOSApplicationExtension 12.0, *) {
            let id = OSSignpostID(log: Instruments.eventsLog)

            os_signpost(.begin,
                        log: Instruments.eventsLog,
                        name: "Timed Event",
                        signpostID: id,
                        "Event: %@ info: %@", event.rawValue, info ?? "")
            return id
        }
        return nil
    }

    public func endTimedEvent(for spid: Any?, result: String? = nil) {
        if #available(iOSApplicationExtension 12.0, *),
            let id = spid as? OSSignpostID {
            os_signpost(.end,
                        log: Instruments.eventsLog,
                        name: "Timed Event",
                        signpostID: id,
                        "Result: %@", result ?? "")
        }
    }
}
