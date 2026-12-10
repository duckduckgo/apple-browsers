//
//  UnifiedInputTabState.swift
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

/// Per-tab unified address-bar AI configuration. Persisted with the tab via
/// NSCoding so reopening the app restores the tab's selected model/reasoning/tool
/// rather than falling back to global defaults.
public struct UnifiedInputTabState: Equatable {
    public var selectedModelID: String?
    public var selectedReasoningMode: AIChatReasoningMode?
    public var selectedTool: AIChatRAGTool?

    public init(
        selectedModelID: String? = nil,
        selectedReasoningMode: AIChatReasoningMode? = nil,
        selectedTool: AIChatRAGTool? = nil
    ) {
        self.selectedModelID = selectedModelID
        self.selectedReasoningMode = selectedReasoningMode
        self.selectedTool = selectedTool
    }
}

/// One-shot: a Duck.ai tab opened for a new chat starts with its input focused, optionally with a tool picked
/// or with content shared from the share sheet waiting in it.
struct DuckAINewChatInputRequest: Equatable {
    var tool: AIChatRAGTool?
    var createImageEntryPoint: CreateImageEntryPoint?
    var sharedContent: AIChatSharedContent?
}

protocol UnifiedInputTabStateProviding: AnyObject {
    var uid: String { get }
    var unifiedInputState: UnifiedInputTabState { get set }
}
