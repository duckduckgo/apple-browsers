//
//  UserScriptsProvider.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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
import WebKit

@MainActor
public protocol UserScriptsProvider: AnyObject {

    var userScripts: [UserScript] { get }
    func loadWKUserScripts() async -> [WKUserScript]

    /// Scripts from `userScripts` that keep running in subframes when the user content controller's frame scope
    /// is `essentialInSubframes`. The others then run in the main frame only.
    /// `UserContentController` lives in BrowserServicesKit and sees only this protocol, not the app's script
    /// properties, so the app names these scripts here.
    var essentialProtections: [UserScript] { get }

    /// The script from `userScripts` that `loadWKUserScripts()` made `wkUserScript` from. A limited frame scope copies
    /// `wkUserScript` into that script's content world, which `WKUserScript` doesn't expose. Without it the script
    /// keeps its frame scope.
    func userScript(for wkUserScript: WKUserScript) -> UserScript?

}

public extension UserScriptsProvider {

    var essentialProtections: [UserScript] { [] }

    func userScript(for wkUserScript: WKUserScript) -> UserScript? { nil }

}
