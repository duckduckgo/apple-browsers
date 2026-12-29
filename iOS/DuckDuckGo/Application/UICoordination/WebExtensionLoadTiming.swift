//
//  WebExtensionLoadTiming.swift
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

import UIKit

/// When the app's deferred web extension load may start.
enum WebExtensionLoadTiming: Equatable {
    /// Start the load now.
    case now
    /// Stay pending; the next foreground transition retries.
    case nextForeground
    /// Stay pending until protected data is available, because the extension archive can't be read before then.
    case protectedDataAvailable

    static func resolve(applicationState: UIApplication.State,
                        isProtectedDataAvailable: Bool,
                        isProtectedDataGateEnabled: Bool) -> WebExtensionLoadTiming {
        // WebKit loads each extension synchronously on the main thread. Started in the background,
        // the load can still be running when the system suspends or terminates the app.
        if applicationState == .background {
            return .nextForeground
        }
        if isProtectedDataGateEnabled, !isProtectedDataAvailable {
            return .protectedDataAvailable
        }
        return .now
    }
}
