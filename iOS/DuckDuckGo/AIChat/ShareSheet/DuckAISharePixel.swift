//
//  DuckAISharePixel.swift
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

import Core
import Foundation
import PixelKit

/// What the Ask Duck.ai share sheet flow reports.
protocol DuckAIShareInstrumentation {
    func shareReceived(_ content: DuckAISharedContent)
    func duckAIDisabledPromptShown()
    func duckAIDisabledPromptTurnedOn()
    func attachFailed(_ reason: DuckAISharePixel.AttachFailure)
}

struct DuckAISharePixelReporter: DuckAIShareInstrumentation {

    let pixelFiring: (any PixelKitFiring)?

    init(pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    func shareReceived(_ content: DuckAISharedContent) {
        pixelFiring?.fire(DuckAISharePixel.received(content), frequency: .dailyAndCount)
    }

    func duckAIDisabledPromptShown() {
        pixelFiring?.fire(DuckAISharePixel.duckAIDisabledPromptShown, frequency: .dailyAndCount)
    }

    func duckAIDisabledPromptTurnedOn() {
        pixelFiring?.fire(DuckAISharePixel.duckAIDisabledPromptTurnedOn, frequency: .dailyAndCount)
    }

    func attachFailed(_ reason: DuckAISharePixel.AttachFailure) {
        pixelFiring?.fire(DuckAISharePixel.attachFailed(reason), frequency: .dailyAndCount)
    }
}

enum DuckAISharePixel: PixelKit.Event {

    enum AttachFailure: String {
        /// The share's folder or manifest couldn't be read.
        case contentUnavailable = "content_unavailable"
        /// A shared file couldn't be read or decoded.
        case fileUnreadable = "file_unreadable"
        /// No model takes the shared files, the attachment limits turned some away, or nothing on this device
        /// takes files (iPad with neither the full-tab chat input nor the Search / Duck.ai toggle).
        case notAttached = "not_attached"
    }

    case received(DuckAISharedContent)
    case duckAIDisabledPromptShown
    case duckAIDisabledPromptTurnedOn
    case attachFailed(AttachFailure)

    var name: String {
        switch self {
        case .received: return "aichat_share-sheet_received"
        case .duckAIDisabledPromptShown: return "aichat_share-sheet_disabled-prompt_shown"
        case .duckAIDisabledPromptTurnedOn: return "aichat_share-sheet_disabled-prompt_turned-on"
        case .attachFailed: return "aichat_share-sheet_attach_failed"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .received(let content):
            return ["kind": Self.kind(of: content), "file_count": Self.fileCountBucket(content.files.count)]
        case .attachFailed(let reason):
            return ["reason": reason.rawValue]
        case .duckAIDisabledPromptShown, .duckAIDisabledPromptTurnedOn:
            return nil
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    var error: NSError? { nil }

    /// `text` when nothing but text or a link was shared.
    static func kind(of content: DuckAISharedContent) -> String {
        let kinds = Set(content.files.compactMap(\.kind))
        switch (kinds.contains(.image), kinds.contains(.pdf)) {
        case (true, true): return "mixed"
        case (true, false): return "image"
        case (false, true): return "pdf"
        case (false, false): return "text"
        }
    }

    static func fileCountBucket(_ count: Int) -> String {
        switch count {
        case ...0: return "0"
        case 1: return "1"
        case 2...5: return "2-5"
        default: return "6+"
        }
    }
}
