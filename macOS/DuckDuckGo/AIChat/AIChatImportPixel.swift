//
//  AIChatImportPixel.swift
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

import PixelKit

/// The native surface that sent the user to Duck.ai's chat import. A new surface adds a case here and its value to the
/// pixel definition.
enum AIChatImportEntryPoint: String {
    case mainMenu = "main_menu"
    case moreOptionsMenu = "more_options_menu"
    /// Declared ahead of its caller so the Settings row ships without touching the pixel.
    case settings
}

/// The import itself runs on Duck.ai, so native only sees the start. Comparing these starts with the web's own
/// completion event shows how many users each entry point loses on the way.
enum AIChatImportPixel: PixelKit.Event {

    /// Event Trigger: The user picks an import entry point and the import opens in a new tab.
    case importStarted(entryPoint: AIChatImportEntryPoint)

    var namePrefix: PixelKitNamePrefix { .none }

    var name: String {
        switch self {
        case .importStarted: "aichat_import_started_macos"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .importStarted(let entryPoint): ["entry_point": entryPoint.rawValue]
        }
    }

    var standardParameters: [PixelKitStandardParameter]? { [.pixelSource] }
}
