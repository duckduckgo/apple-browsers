//
//  MultiTabAttachmentPixel.swift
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
import PixelKit

struct MultiTabPixelAttribution {
    let surface: UnifiedToggleInputPixelSurface
    let pageType: UnifiedToggleInputPromptPageType
}

struct MultiTabAttachmentPixel: PixelKit.Event {
    enum Action: String {
        case pickerShown = "tab_picker_shown"
        case pickerCanceled = "tab_picker_canceled"
        case attached = "tab_attached"
        case removed = "tab_removed"
    }

    let action: Action
    let source: TabAttachmentOrigin
    let attribution: MultiTabPixelAttribution

    var name: String { "aichat_unified_input_\(action.rawValue)" }
    var parameters: [String: String]? {
        ["surface": attribution.surface.rawValue, "page_type": attribution.pageType.rawValue, "source": source.pixelValue]
    }
    var standardParameters: [PixelKitStandardParameter]? { nil }
}

private extension TabAttachmentOrigin {
    var pixelValue: String {
        switch self {
        case .recentTabs: return "recent_tabs"
        case .tabPicker: return "tab_picker"
        case .mention: return "mention"
        }
    }
}

struct MultiTabSentPixel: PixelKit.Event {
    let count: Int
    let attribution: MultiTabPixelAttribution

    var name: String { "aichat_unified_input_tabs_sent" }
    var parameters: [String: String]? {
        ["surface": attribution.surface.rawValue, "page_type": attribution.pageType.rawValue,
         "payload_tab_count": tabCountBucket(count)]
    }
    var standardParameters: [PixelKitStandardParameter]? { nil }
}

struct MultiTabSubmissionIncompletePixel: PixelKit.Event {
    enum Outcome: String {
        case partial
        case all
    }

    let outcome: Outcome
    let attribution: MultiTabPixelAttribution

    var name: String { "aichat_unified_input_tabs_submission_incomplete" }
    var parameters: [String: String]? {
        ["surface": attribution.surface.rawValue, "page_type": attribution.pageType.rawValue, "outcome": outcome.rawValue]
    }
    var standardParameters: [PixelKitStandardParameter]? { nil }
}

/// One visible picker session, independent of filtering updates and duplicate dismissal callbacks.
/// Both events use the attribution captured when the picker becomes visible.
@MainActor
final class MultiTabPickerPixelSession {
    private let attributionProvider: () -> MultiTabPixelAttribution?
    private let report: (MultiTabAttachmentPixel.Action, MultiTabPixelAttribution) -> Void
    private var isShown = false
    private var attribution: MultiTabPixelAttribution?

    init(attributionProvider: @escaping () -> MultiTabPixelAttribution?,
         report: @escaping (MultiTabAttachmentPixel.Action, MultiTabPixelAttribution) -> Void) {
        self.attributionProvider = attributionProvider
        self.report = report
    }

    func show() {
        guard !isShown else { return }
        isShown = true
        attribution = attributionProvider()
        if let attribution {
            report(.pickerShown, attribution)
        }
    }

    func finish(didChoose: Bool = false) {
        guard isShown else { return }
        isShown = false
        let shownAttribution = attribution
        attribution = nil
        if !didChoose, let shownAttribution {
            report(.pickerCanceled, shownAttribution)
        }
    }
}

/// Why a page or tab the user chose to attach left the input with an error instead of a chip.
enum PageContextAttachFailure: Equatable {
    case unreadable(PageContextExtractionOutcome.FailureReason)
    case tooLarge

    /// Anything but the document size ceiling reads as unreadable; a read with no reported outcome counts as `deserializeFailed`.
    init(_ outcome: PageContextExtractionOutcome?) {
        switch outcome {
        case .prevented(PageContextExtractionOutcome.documentTooLargeCategory): self = .tooLarge
        case .failure(let reason): self = .unreadable(reason)
        default: self = .unreadable(.deserializeFailed)
        }
    }
}

/// Valued like the desktop `aichat_addressbar_page_context_error_shown`, so one dashboard covers every platform.
struct PageContextErrorShownPixel: PixelKit.Event {
    let failure: PageContextAttachFailure
    let tabCount: Int
    let surface: UnifiedToggleInputPixelSurface

    var name: String { "aichat_unified_input_page_context_error_shown" }
    var parameters: [String: String]? {
        switch failure {
        case .unreadable(let reason):
            ["surface": surface.rawValue, "error": "cant_read_page", "reason": Self.desktopReason(reason), "tab_count": tabCountBucket(tabCount)]
        case .tooLarge:
            ["surface": surface.rawValue, "error": "file_too_large", "reason": "document_too_large", "tab_count": tabCountBucket(tabCount)]
        }
    }
    var standardParameters: [PixelKitStandardParameter]? { nil }

    /// Reasons outside the desktop list are sent as `deserialize_failed`, as macOS does.
    private static func desktopReason(_ reason: PageContextExtractionOutcome.FailureReason) -> String {
        switch reason {
        case .timeout, .emptyContent, .deserializeFailed, .noWebView, .tabEvicted, .documentUnavailable, .navigationFailed:
            reason.rawValue
        default:
            PageContextExtractionOutcome.FailureReason.deserializeFailed.rawValue
        }
    }
}

private func tabCountBucket(_ count: Int) -> String {
    count == 1 ? "one" : count < 4 ? "some" : "many"
}
