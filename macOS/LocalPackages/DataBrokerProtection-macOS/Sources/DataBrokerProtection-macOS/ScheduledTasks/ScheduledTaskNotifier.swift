//
//  ScheduledTaskNotifier.swift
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
import UserNotifications

protocol ScheduledTaskNotifying {
    func notify(title: String, body: String, url: String?)
}

struct ScheduledTaskNotifier: ScheduledTaskNotifying {

    /// The agent's existing notification delegate opens this URL when the user clicks the notification.
    static let urlUserInfoKey = "scheduledTaskURL"

    /// Opening this URL launches or activates the browser (the app registers the scheme) and does nothing else.
    static let openBrowserURL = "databrokerprotection://scheduled_task_ready"

    func notify(title: String, body: String, url: String?) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.interruptionLevel = .active
            if let url { content.userInfo = [Self.urlUserInfoKey: url] }
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }
}
