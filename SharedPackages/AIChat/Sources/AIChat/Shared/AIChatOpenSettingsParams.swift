//
//  AIChatOpenSettingsParams.swift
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

/// Params for `submitOpenSettingsAction`, telling the Duck.ai Settings modal where to open.
/// Without them the modal opens at its top level.
public struct AIChatOpenSettingsParams: Encodable, Equatable {

    public let section: String
    public let action: String

    public init(section: String, action: String) {
        self.section = section
        self.action = action
    }

    /// The Chats section with the default model picker open.
    public static let defaultModelPicker = AIChatOpenSettingsParams(section: "chats", action: "openDefaultModelPicker")

    /// The Chats section with the shared chat links manager open.
    public static let sharedLinks = AIChatOpenSettingsParams(section: "chats", action: "openSharedLinks")
}
