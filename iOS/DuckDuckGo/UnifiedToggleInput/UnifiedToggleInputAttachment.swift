//
//  UnifiedToggleInputAttachment.swift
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
import Foundation
import UIKit

struct UnifiedToggleInputInvalidFileAttachment: Identifiable {
    let id: UUID
    let fileName: String
    let mimeType: String
    let fileSizeBytes: Int
    let validationMessage: String
    let sourceURL: URL?

    init(
        id: UUID = UUID(),
        fileName: String,
        mimeType: String,
        fileSizeBytes: Int,
        validationMessage: String,
        sourceURL: URL? = nil
    ) {
        self.id = id
        self.fileName = fileName
        self.mimeType = mimeType
        self.fileSizeBytes = fileSizeBytes
        self.validationMessage = validationMessage
        self.sourceURL = sourceURL
    }
}

enum TabAttachmentOrigin: Equatable {
    case recentTabs
    case tabPicker
    case mention
}

enum TabAttachmentSelectionResult: Equatable {
    /// Applied the requested attachment change.
    case changed
    /// The attachment already matched the requested state.
    case unchanged
    /// The request could not be applied.
    case rejected

    var isSuccessful: Bool { self != .rejected }
}

/// A tab attachment or a page captured from a link preview.
///
/// `id` is the attachment's own identity, because the enum's `id` is a `UUID` while a tab is
/// identified by a `String`. `tabId` carries the tab's identity: two tabs can hold the same URL
/// and the same title, and both must be attachable.
struct UnifiedToggleInputTabAttachment: Identifiable, Equatable {
    let id: UUID
    let tabId: TabUID
    let title: String
    let url: URL
    let favicon: UIImage?
    let source: TabAttachmentOrigin
    let isFromTabSwitcher: Bool
    let linkPreview: AIChatPageContextData?

    init(id: UUID = UUID(), tabId: TabUID, title: String, url: URL, favicon: UIImage? = nil,
         source: TabAttachmentOrigin, isFromTabSwitcher: Bool = false, linkPreview: AIChatPageContextData? = nil) {
        self.id = id
        self.tabId = tabId
        self.title = title
        self.url = url
        self.favicon = favicon
        self.source = source
        self.isFromTabSwitcher = isFromTabSwitcher
        self.linkPreview = linkPreview
    }

    init?(linkPreview: AIChatPageContextData) {
        guard let tabId = linkPreview.tabId, let url = URL(string: linkPreview.url), linkPreview.hasAttachedPage else { return nil }
        self.init(tabId: tabId, title: linkPreview.title.isEmpty ? url.absoluteString : linkPreview.title,
                  url: url, source: .tabPicker, linkPreview: linkPreview)
    }
}

enum UnifiedToggleInputAttachment: Identifiable {
    case image(AIChatImageAttachment)
    case file(AIChatFileAttachment)
    case invalidFile(UnifiedToggleInputInvalidFileAttachment)
    case tab(UnifiedToggleInputTabAttachment)
    case pastedText(AIChatPastedText)

    var id: UUID {
        switch self {
        case .image(let attachment):
            return attachment.id
        case .file(let attachment):
            return attachment.id
        case .invalidFile(let attachment):
            return attachment.id
        case .tab(let attachment):
            return attachment.id
        case .pastedText(let pastedText):
            return pastedText.id
        }
    }

    var fileName: String {
        switch self {
        case .image(let attachment):
            return attachment.fileName
        case .file(let attachment):
            return attachment.fileName
        case .invalidFile(let attachment):
            return attachment.fileName
        case .tab(let attachment):
            return attachment.title
        case .pastedText(let pastedText):
            return pastedText.title
        }
    }

    var pastedText: AIChatPastedText? {
        guard case .pastedText(let pastedText) = self else { return nil }
        return pastedText
    }

    var isUploadAttachment: Bool {
        switch self {
        case .image, .file, .invalidFile: return true
        case .tab, .pastedText: return false
        }
    }

    var tabAttachment: UnifiedToggleInputTabAttachment? {
        guard case .tab(let attachment) = self else { return nil }
        return attachment
    }

    var isTab: Bool {
        if case .tab = self {
            return true
        }
        return false
    }

    var fileSizeBytes: Int {
        switch self {
        case .image, .tab, .pastedText:
            return 0
        case .file(let attachment):
            return attachment.fileSizeBytes
        case .invalidFile(let attachment):
            return attachment.fileSizeBytes
        }
    }

    var isImage: Bool {
        if case .image = self {
            return true
        }
        return false
    }

    var isFile: Bool {
        switch self {
        case .file, .invalidFile:
            return true
        case .image, .tab, .pastedText:
            return false
        }
    }

    var isInvalid: Bool {
        if case .invalidFile = self {
            return true
        }
        return false
    }

    var validationMessage: String? {
        guard case .invalidFile(let attachment) = self else { return nil }
        return attachment.validationMessage
    }

    var fileAttachment: AIChatFileAttachment? {
        guard case .file(let attachment) = self else { return nil }
        return attachment
    }

    var mimeType: String? {
        switch self {
        case .image, .tab, .pastedText:
            return nil
        case .file(let attachment):
            return attachment.mimeType
        case .invalidFile(let attachment):
            return attachment.mimeType
        }
    }

    var image: UIImage? {
        guard case .image(let attachment) = self else { return nil }
        return attachment.image
    }

}

extension Sequence where Element == UnifiedToggleInputAttachment {

    var hasLinkPreview: Bool {
        contains { $0.tabAttachment?.linkPreview != nil }
    }

    /// The prompt wide event's `attachments_selected` on iPhone and iPad. A paste is prompt text, so it doesn't count.
    var hasAttachmentsSelected: Bool {
        contains { $0.pastedText == nil }
    }
}
