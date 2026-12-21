//
//  OpenedWithIntentSignal.swift
//  AppEnvironment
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

/// Lets code the system creates outside the app's dependency graph (App Intents, scene callbacks) report
/// that the app is being opened with intent, so launch modals stay away.
///
/// The app sets `handler` once at launch. Extensions that compile the same intents never set it, so `send()`
/// does nothing there. Unlike `AppDependencyManager`, a missing registration can't crash.
@MainActor
public enum OpenedWithIntentSignal {

    public static var handler: (@MainActor () -> Void)?

    public static func send() {
        handler?()
    }

}
