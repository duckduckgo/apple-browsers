//
//  EncryptionKeyUnavailableAlert.swift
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

import CoreFoundation
import Foundation
import Security

/// Shown while `Application` is still being initialized. AppKit traps when an `NSAlert` is created
/// that early, so this uses the system's own alert, which needs no `NSApplication`.
enum EncryptionKeyUnavailableAlert {

    /// Blocks until the user answers.
    static func runModal(error: Error) -> StartupEncryptionKeyLoader.Answer {
        var response: CFOptionFlags = 0
        let result = CFUserNotificationDisplayAlert(0,
                                                    kCFUserNotificationStopAlertLevel,
                                                    nil,
                                                    nil,
                                                    nil,
                                                    UserText.encryptionKeyUnavailableTitle as CFString,
                                                    message(for: error) as CFString,
                                                    UserText.encryptionKeyUnavailableTryAgain as CFString,
                                                    UserText.quit as CFString,
                                                    nil,
                                                    &response)
        return answer(result: result, response: response)
    }

    static func answer(result: Int32, response: CFOptionFlags) -> StartupEncryptionKeyLoader.Answer {
        guard result == 0 else { return .notAsked(alertError: result) }
        // The low two bits hold the button; the rest are flags.
        return response & 0x3 == kCFUserNotificationDefaultResponse ? .tryAgain : .quit
    }

    static func message(for error: Error) -> String {
        // A key that was read but is malformed has no Keychain error to show.
        guard let status = (error as? EncryptionKeyStoreError)?.status, status != errSecSuccess else {
            return UserText.encryptionKeyUnavailableMessage
        }
        let reason = SecCopyErrorMessageString(status, nil) as String?
        return UserText.encryptionKeyUnavailableMessage + "\n\n" + [reason, "(\(status))"].compactMap { $0 }.joined(separator: " ")
    }
}
