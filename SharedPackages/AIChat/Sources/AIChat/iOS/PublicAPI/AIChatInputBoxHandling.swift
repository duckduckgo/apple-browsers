//
//  AIChatInputBoxHandling.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

#if os(iOS)
import Combine
import SwiftUI

public protocol AIChatInputBoxHandling {
    var didPressFireButton: PassthroughSubject<Void, Never> { get }
    var didPressNewChatButton: PassthroughSubject<Void, Never> { get }
    var didSubmitPrompt: PassthroughSubject<String, Never> { get }
    var didSubmitQuery: PassthroughSubject<String, Never> { get }
    var didPressStopGeneratingButton: PassthroughSubject<Void, Never> { get }
    var didPressCustomizeResponsesButton: PassthroughSubject<Void, Never> { get }
    /// Sends `true` when the native input gains focus and `false` when it loses it.
    var didChangeInputFocus: PassthroughSubject<Bool, Never> { get }

    var persistedModelId: String? { get }
    var persistedReasoningEffort: AIChatReasoningEffort? { get }

    var aiChatStatusPublisher: Published<AIChatStatusValue>.Publisher { get }
    var aiChatInputBoxVisibilityPublisher: Published<AIChatInputBoxVisibility>.Publisher { get }
    var aiChatStatus: AIChatStatusValue { get set }
    var aiChatInputBoxVisibility: AIChatInputBoxVisibility { get set }

    /// Set by the FE's `disableChatInput` (cleared by `enableChatInput`) while the subscription
    /// recovery card is active for the current chat.
    var isSubmitBlockedByRecoveryCard: Bool { get set }

    /// Set from the handoff until the page next loads without one: the page holds the handed-off prompt
    /// behind its own Terms of Service card, which a native disclaimer would only repeat.
    var isTermsOfServiceShownOnPage: Bool { get set }

    /// The page's latest `voiceInChatAvailability` for the bound chat; `nil` until it says.
    var voiceInChatAvailability: AIChatVoiceInChatAvailability? { get set }
    /// What the page last said about its promos (`aiChatPromoVisibility`): `nil` until it says anything, which
    /// counts as a promo that may still appear.
    var isAIChatPromoVisible: Bool? { get set }

    var attachmentUsagePublisher: Published<AIChatAttachmentUsage?>.Publisher { get }
    var attachmentUsage: AIChatAttachmentUsage? { get set }

    func editPrompt(_ request: EditPromptRequest) async -> EditPromptReply
    func cancelEdit()
}

public extension AIChatInputBoxHandling {
    func editPrompt(_ request: EditPromptRequest) async -> EditPromptReply { .cancelled }
    func cancelEdit() {}
}

public enum AIChatStatusValue: String, Codable {
    case startStreamNewPrompt = "start_stream:new_prompt"
    case startStreamRestartStream = "start_stream:restart_stream"
    case loading
    case streaming
    case error
    case ready
    case blocked
    case unknown

    /// The page can report statuses this version doesn't know yet. Those decode as `.unknown` instead of failing;
    /// a missing or non-string status still throws.
    public init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = AIChatStatusValue(rawValue: rawValue) ?? .unknown
    }
}

public enum AIChatInputBoxVisibility: String, Codable {
    case hidden
    case visible
    case unknown
}

/// Whether the page lets voice continue the chat that's open, from its `voiceInChatAvailability` message.
public enum AIChatVoiceInChatAvailability: Equatable {
    case available
    /// The app shows its own text for the reason; the page's `message` is ignored.
    case unavailable(Reason)

    public enum Reason: String {
        case files
        case encryptedModel
        case unsupportedContent
        /// Any other reason, including ones this version doesn't know.
        case unavailable
    }

    /// Reads `{ isAvailable, reason? }`; `nil` when `isAvailable` is missing.
    public init?(params: Any) {
        guard let params = params as? [String: Any], let isAvailable = params["isAvailable"] as? Bool else { return nil }
        if isAvailable {
            self = .available
        } else {
            let reason = (params["reason"] as? String).flatMap(Reason.init(rawValue:)) ?? .unavailable
            self = .unavailable(reason)
        }
    }
}

public struct AIChatStatus: Codable {
    public let status: AIChatStatusValue
    public let attachments: AIChatAttachmentUsage?
}

public struct AIChatAttachmentUsage: Codable, Equatable {
    public let imagesUsed: Int
    public let filesUsed: Int
    public let fileSizeBytesUsed: Int

    public init(imagesUsed: Int, filesUsed: Int, fileSizeBytesUsed: Int) {
        self.imagesUsed = imagesUsed
        self.filesUsed = filesUsed
        self.fileSizeBytesUsed = fileSizeBytesUsed
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        imagesUsed = try container.decodeIfPresent(Int.self, forKey: .imagesUsed) ?? 0
        filesUsed = try container.decodeIfPresent(Int.self, forKey: .filesUsed) ?? 0
        fileSizeBytesUsed = try container.decodeIfPresent(Int.self, forKey: .fileSizeBytesUsed) ?? 0
    }
}
#endif
