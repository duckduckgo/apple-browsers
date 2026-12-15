//
//  OptOutAssistanceObserving.swift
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
import WebKit

/// Follows an assisted opt-out, so the app can show the broker page and tell the user when it's their turn.
@MainActor
public protocol OptOutAssistanceObserving: AnyObject {
    func attemptDidCreate(webView: WKWebView)
    func attemptWillRun(_ action: Action)
    func attemptNeedsUser(actionID: String)
    /// The page reported the user's step done. The next action starts only after the runner's wait between actions.
    func attemptUserTurnEnded(actionID: String)
}
