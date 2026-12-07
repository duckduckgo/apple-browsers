//
//  NewSyncedDeviceCardText.swift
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

struct NewSyncedDeviceCardText {
    let title: String
    let message: String

    init(events: [PendingDeviceActivity]) {
        var seen = Set<String>()
        let uniqueNames = events.map(\.deviceName).filter { seen.insert($0).inserted }
        let nameLimit = 8
        var names = Array(uniqueNames.prefix(nameLimit))
        if uniqueNames.count > nameLimit {
            names.append(String(format: UserText.newSyncedDevicesMore, uniqueNames.count - nameLimit))
        }

        title = uniqueNames.count == 1 ? UserText.newSyncedDeviceTitle : UserText.newSyncedDevicesTitle
        message = String(format: UserText.newSyncedDevicesMessage, ListFormatter.localizedString(byJoining: names))
    }
}
