//
//  AIChatTabAttachment.swift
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
import AppKit
import Foundation

/// A tab the user has attached as page-content context to the duck.ai omnibar prompt.
/// `id` is the tab's UUID (matching `AIChatTabMetadata.tabId`); on submit the duck.ai web
/// app uses this to fetch the page contents via the existing `getAIChatTabContent` bridge.
struct AIChatTabAttachment: Identifiable {
    /// The tab's UUID. Stable while the tab is open; lost when the tab is closed.
    let id: String
    /// Identifies this act of attaching. Detaching and reattaching the same tab makes a new one, so
    /// a submission in flight can tell its own attachment from a later one for the same tab.
    let instanceID: UUID
    let title: String
    let url: URL
    /// Resolved favicon for native rendering. `nil` when unavailable; the UI falls back to a
    /// generic page glyph in that case.
    let favicon: NSImage?
    /// The read started when the user attached this tab; `nil` until one is started.
    let pageRead: AIChatTabPageRead?

    init(id: String, title: String, url: URL, favicon: NSImage?, instanceID: UUID = UUID(), pageRead: AIChatTabPageRead? = nil) {
        self.id = id
        self.title = title
        self.url = url
        self.favicon = favicon
        self.instanceID = instanceID
        self.pageRead = pageRead
    }

    func withPageRead(_ pageRead: AIChatTabPageRead) -> AIChatTabAttachment {
        AIChatTabAttachment(id: id, title: title, url: url, favicon: favicon, instanceID: instanceID, pageRead: pageRead)
    }
}

enum AIChatTabReadFailure: Error, Equatable {
    case unreadable(PageContextExtractionOutcome.FailureReason)
    case tooLarge
    /// The tab is a PDF that a picked file with the same bytes would fail with this error.
    case invalidFile(AIChatAttachmentValidator.FileValidationError)
}

extension AIChatTabReadFailure {
    /// Nil for a PDF that fails the picked-file checks: those report `fileValidationFailed`, and the pixel's `error` enum has no value for them.
    var pixelError: String? {
        switch self {
        case .unreadable: "cant_read_page"
        case .tooLarge: "file_too_large"
        case .invalidFile: nil
        }
    }

    /// Script and post failures are reported as `deserialize_failed`, the one value the Windows pixel has for a read that came back unusable.
    var pixelReason: String? {
        switch self {
        case .invalidFile: nil
        case .tooLarge: "document_too_large"
        case .unreadable(let reason):
            switch reason {
            case .timeout, .emptyContent, .noWebView, .tabEvicted, .documentUnavailable: reason.rawValue
            default: PageContextExtractionOutcome.FailureReason.deserializeFailed.rawValue
            }
        }
    }
}

/// A tab's page content, read once when it is attached so Send can reuse it.
@MainActor
final class AIChatTabPageRead {
    typealias Outcome = Result<AIChatPageContextData, AIChatTabReadFailure>

    /// Set before `value` returns, so a finished read can be checked without awaiting.
    private(set) var outcome: Outcome?
    /// Where the user picked this tab among other picks; `nil` for a read Send started.
    let pickOrder: Int?
    /// The user removed this tab, so Send ignores how its read ends.
    var isCancelled = false
    /// The PDF this read returned, which counts as a file; set before the read reports.
    var file: AIChatAttachmentValidator.FileDescriptor?
    private var task: Task<Outcome, Never>!

    init(pickOrder: Int? = nil, _ read: @escaping @MainActor (AIChatTabPageRead) async -> Outcome) {
        self.pickOrder = pickOrder
        task = Task { [weak self] in
            guard let self else { return .failure(.unreadable(.tabEvicted)) }
            let outcome = await read(self)
            self.outcome = outcome
            return outcome
        }
    }

    var value: Outcome {
        get async { await task.value }
    }

    var succeeded: Bool {
        if case .success = outcome { return true }
        return false
    }
}

extension AIChatTabAttachment: Equatable {
    /// Compares attachments by id/title/url and uses *identity* for the favicon image.
    /// `NSImage` doesn't conform to `Equatable`, and the persistence layer needs to detect
    /// "did this list actually change" to skip redundant publisher emissions; identity is
    /// sufficient because we never mutate an `NSImage` instance once attached.
    static func == (lhs: AIChatTabAttachment, rhs: AIChatTabAttachment) -> Bool {
        lhs.id == rhs.id
            && lhs.title == rhs.title
            && lhs.url == rhs.url
            && lhs.favicon === rhs.favicon
            // A new read must reach the draft store, whose setter skips equal lists.
            && lhs.pageRead === rhs.pageRead
    }
}

/// Resolves what the "Add Tabs" modal's confirmed selection means for the current attachments.
/// Removals are scoped to the tabs the modal actually offered, so an attachment that dropped out of
/// the picker (navigated to an excluded URL, closed, moved windows) survives an untouched confirm.
enum AIChatTabSelectionDiff {

    static func compute(current: [AIChatTabAttachment],
                        selected: [AIChatTabAttachment],
                        offered: [AIChatTabAttachment]) -> (remove: [String], add: [AIChatTabAttachment]) {
        let selectedIds = Set(selected.map(\.id))
        let offeredIds = Set(offered.map(\.id))
        let currentIds = Set(current.map(\.id))
        let remove = current
            .filter { offeredIds.contains($0.id) && !selectedIds.contains($0.id) }
            .map(\.id)
        let add = selected.filter { !currentIds.contains($0.id) }
        return (remove, add)
    }
}
