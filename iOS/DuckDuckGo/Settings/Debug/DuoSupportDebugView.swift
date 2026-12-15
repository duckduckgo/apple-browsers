//
//  DuoSupportDebugView.swift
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

import SwiftUI
import Core
import Persistence

/// Debug choices for iPhone Duo layouts.
struct DuoSupportDebugView: View {

    @StateObject private var storage = ObservableKeyedStorage<DuoSupportDebugKeys>(storage: UserDefaults.app)

    var body: some View {
        List {
            Section(footer: Text(verbatim: "Moves back, forward, Fire, tabs and the menu into the vertical status bar on the front screen, and on the inner screen when its vertical bar is on.")) {
                Toggle(isOn: Binding(
                    get: { storage.verticalBarControls ?? false },
                    set: {
                        storage.verticalBarControls = $0
                        if $0 {
                            storage.horizontalBrowsingStatusBar = false
                        }
                        NotificationCenter.default.post(name: .duoSupportSettingsDidChange, object: nil)
                    })) {
                    Text(verbatim: "Outer screen vertical bar")
                }
            }
            Section(footer: Text(verbatim: "Keeps the vertical status bar on the inner screen. When off, the status bar runs along the top, as in Safari.")) {
                Toggle(isOn: Binding(
                    get: { storage.innerScreenVerticalBar ?? false },
                    set: {
                        storage.innerScreenVerticalBar = $0
                        NotificationCenter.default.post(name: .duoSupportSettingsDidChange, object: nil)
                    })) {
                    Text(verbatim: "Inner screen vertical bar")
                }
            }
            Section(footer: Text(verbatim: "Shows the status bar along the top of the front screen, so web pages use its full width.")) {
                Toggle(isOn: Binding(
                    get: { storage.horizontalBrowsingStatusBar ?? false },
                    set: {
                        storage.horizontalBrowsingStatusBar = $0
                        if $0 {
                            storage.verticalBarControls = false
                        }
                        NotificationCenter.default.post(name: .duoSupportSettingsDidChange, object: nil)
                    })) {
                    Text(verbatim: "Outer screen horizontal status bar")
                }
            }
        }
        .navigationTitle(Text(verbatim: "Duo Support"))
    }
}
