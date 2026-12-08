//
//  UIApplicationExtension.swift
//  DuckDuckGo
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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
import Subscription

extension UIApplication {

    enum TerminationError: Error {

        case insufficientDiskSpace
        case unrecoverableState

    }

    // MARK: notification settings

    private static let notificationSettingsURL = URL(string: UIApplication.openNotificationSettingsURLString)

    func openAppNotificationSettings() async -> Bool {
        guard
            let url = UIApplication.notificationSettingsURL,
            self.canOpenURL(url) else { return false }
        return await self.open(url)
    }

    // MARK: foreground scene windows

    var foregroundSceneWindows: [UIWindow] {
        guard let scene = UIApplication.shared.connectedScenes.first(where: {
            $0.activationState != .background
        }) as? UIWindowScene else {
            return []
        }

        return scene.windows
    }

    var firstKeyWindow: UIWindow? {
        return foregroundSceneWindows.first(where: \.isKeyWindow)
    }

}
