//
//  StartupEncryptionKeyLoader.swift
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

import CryptoKit
import Foundation
import Security
import Utilities

/// Reads the app's encryption key at launch.
///
/// Nothing can start without the key, and generating a new one while the real one is only
/// unreadable would make the user's data undecryptable. So a failed read is waited out when it
/// can end on its own, and otherwise handed to the user.
@MainActor
struct StartupEncryptionKeyLoader {

    enum Outcome {
        /// `firstFailureStatus` is set when the key was read only after an earlier attempt failed.
        case loaded(SymmetricKey, firstFailureStatus: OSStatus?)
        /// The user dismissed the Keychain prompt.
        case cancelled
        /// The user chose to quit after being told the key can't be read.
        case gaveUp
        /// The key can't be read and the user couldn't be told.
        case failedSilently(Error, alertError: Int32)
    }

    enum Answer: Equatable {
        case tryAgain
        case quit
        /// The alert couldn't be shown, so nobody made a choice.
        case notAsked(alertError: Int32)
    }

    private enum ReadResult {
        case success(SymmetricKey)
        case cancelled
        case failure(Error)
    }

    /// Waiting doesn't fix these, and for the first three every new attempt may prompt again.
    static let statusesNotWorthWaitingOut: Set<OSStatus> = [
        errSecAuthFailed,
        errAuthorizationDenied,
        errAuthorizationCanceled,
        errSecInvalidKeychain,
        // The item was read, but its contents aren't a key.
        errSecSuccess,
        OSStatus(errSecErrnoBase) + EPERM,
        OSStatus(errSecErrnoBase) + ENOENT,
        OSStatus(errSecErrnoBase) + EACCES,
        OSStatus(errSecErrnoBase) + ENOSPC
    ]

    static let retryInterval: TimeInterval = 6
    static let retryWindow: TimeInterval = 60

    let keyStore: EncryptionKeyStoring
    var now: () -> Date = Date.init
    let wait: (TimeInterval) -> Void
    /// Called at most once per launch, before the user is first asked what to do.
    let reportFailure: (Error) -> Void
    let askUser: (Error) -> Answer

    func load() -> Outcome {
        var firstFailureStatus: OSStatus?
        var didReportFailure = false
        var retryWindow = Self.retryWindow

        while true {
            switch readKeyWaitingForKeychain(for: retryWindow, firstFailureStatus: &firstFailureStatus) {
            case .success(let key):
                return .loaded(key, firstFailureStatus: firstFailureStatus)
            case .cancelled:
                return .cancelled
            case .failure(let error):
                if !didReportFailure {
                    didReportFailure = true
                    reportFailure(error)
                }
                switch askUser(error) {
                case .tryAgain:
                    // Someone who just clicked Try Again needs an answer now, not another silent minute.
                    retryWindow = 0
                case .quit:
                    return .gaveUp
                case .notAsked(let alertError):
                    return .failedSilently(error, alertError: alertError)
                }
            }
        }
    }

    private func readKeyWaitingForKeychain(for retryWindow: TimeInterval, firstFailureStatus: inout OSStatus?) -> ReadResult {
        // A read can block while a Keychain prompt is up, so bound the total wait
        // rather than the number of attempts.
        var deadline = now().addingTimeInterval(retryWindow)

        while true {
            do {
                return .success(try keyStore.readKey())
            } catch {
                let status = (error as? EncryptionKeyStoreError)?.status
                firstFailureStatus = firstFailureStatus ?? status

                if status == errSecUserCanceled {
                    return .cancelled
                }
                if let status, Self.statusesNotWorthWaitingOut.contains(status) {
                    return .failure(error)
                }

                if status == errSecInDarkWake {
                    // The Mac is only half awake and can't show the unlock prompt. Nobody is there to
                    // answer it either, so wait for a full wake, however long the Mac sleeps until then.
                    deadline = now().addingTimeInterval(retryWindow)
                } else if now() >= deadline {
                    return .failure(error)
                }
                wait(Self.retryInterval)
            }
        }
    }
}
