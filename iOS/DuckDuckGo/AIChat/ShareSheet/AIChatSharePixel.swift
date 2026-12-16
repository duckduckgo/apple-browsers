//
//  AIChatSharePixel.swift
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

import BrowserPrivacy
import Foundation
import PixelKit

/// What the Ask Duck.ai share sheet flow reports.
protocol AIChatShareInstrumentation {
    func shareReceived(_ content: AIChatSharedContent)
    func attachFailed(_ reason: AIChatSharePixel.AttachFailure)
}

struct AIChatSharePixelReporter: AIChatShareInstrumentation {

    let pixelFiring: (any PixelKitFiring)?

    init(pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    func shareReceived(_ content: AIChatSharedContent) {
        pixelFiring?.fire(AIChatSharePixel.received(content), frequency: .dailyAndCount)
    }

    func attachFailed(_ reason: AIChatSharePixel.AttachFailure) {
        pixelFiring?.fire(AIChatSharePixel.attachFailed(reason), frequency: .dailyAndCount)
    }
}

enum AIChatSharePixel: PixelKit.Event {

    enum AttachFailure: String {
        /// The share's folder or manifest couldn't be read.
        case contentUnavailable = "content_unavailable"
        /// A shared file couldn't be read or decoded.
        case fileUnreadable = "file_unreadable"
        /// No model takes the shared files, a PDF was rejected, or this iPad has no full-tab Duck.ai chat input.
        case notAttached = "not_attached"
        /// More images than the tier's limit.
        case overLimit = "over_limit"
        /// Duck.ai's model list didn't load, so the files couldn't be checked or attached.
        case modelsUnavailable = "models_unavailable"
    }

    case received(AIChatSharedContent)
    case attachFailed(AttachFailure)

    var name: String {
        switch self {
        case .received: return "aichat_share-sheet_received"
        case .attachFailed: return "aichat_share-sheet_attach_failed"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .received(let content):
            return ["kind": Self.kind(of: content), "file_count": Self.fileCountBucket(content.files.count)]
        case .attachFailed(let reason):
            return ["reason": reason.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { nil }

    var error: NSError? { nil }

    /// `text` when nothing but text or a link was shared. The share sheet doesn't offer Ask Duck.ai for images and PDFs
    /// together.
    static func kind(of content: AIChatSharedContent) -> String {
        let kinds = content.files.compactMap(\.kind)
        if kinds.contains(.image) { return "image" }
        if kinds.contains(.pdf) { return "pdf" }
        return "text"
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
