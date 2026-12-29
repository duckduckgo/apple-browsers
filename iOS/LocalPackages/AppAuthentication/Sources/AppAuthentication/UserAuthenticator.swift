//
//  UserAuthenticator.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import Combine
import Common
import Foundation
import LocalAuthentication
import os.log

open class UserAuthenticator {

    public enum AuthError: Error, Equatable {
        case noAuthAvailable
        case failedToAuthenticate
        case systemError(NSError)

        public init(evaluationError: Error?) {
            guard let laError = evaluationError as? LAError else {
                self = .failedToAuthenticate
                return
            }
            switch laError.code {
            case .userCancel, .appCancel, .systemCancel, .userFallback, .authenticationFailed:
                self = .failedToAuthenticate
            default:
                self = .systemError(laError as NSError)
            }
        }
    }

    public enum AuthenticationState {
        case loggedIn, loggedOut, notAvailable
    }

    public struct Notifications {
        public static let invalidateContext = Notification.Name("com.duckduckgo.app.UserAuthenticator.invalidateContext")
    }

    private var context = LAContext()
    private static let evaluationLock = NSLock()
    private static var activeEvaluations = 0
    private var reason: String
    private var cancelTitle: String
    @Published public private(set) var state = AuthenticationState.loggedOut

    public init(reason: String, cancelTitle: String) {
        self.reason = reason
        self.cancelTitle = cancelTitle
    }

    public func logOut() {
        state = .loggedOut
    }

    public func canAuthenticate() -> Bool {
        var error: NSError?
        let canAuthenticate = LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
        return canAuthenticate
    }

    public func canAuthenticateViaBiometrics() -> Bool {
        var error: NSError?
        let canAuthenticate = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return canAuthenticate
    }

    public static var isAuthenticationInProgress: Bool {
        evaluationLock.withLock { activeEvaluations > 0 }
    }

    public static func evaluateDeviceOwnerAuthentication(using context: LAContext,
                                                         localizedReason: String,
                                                         reply: @escaping (Bool, Error?) -> Void) {
        evaluationLock.withLock { activeEvaluations += 1 }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: localizedReason) { success, error in
            evaluationLock.withLock { activeEvaluations -= 1 }
            reply(success, error)
        }
    }

    open func authenticate(completion: ((AuthError?) -> Void)? = nil) {

        if state == .loggedIn {
            completion?(nil)
            return
        }

        context = LAContext()
        context.localizedCancelTitle = cancelTitle
        context.interactionNotAllowed = false
        context.localizedReason = reason

        if canAuthenticate() {
            let reason = reason
            Self.evaluateDeviceOwnerAuthentication(using: context, localizedReason: reason) { [weak self] success, error in

                DispatchQueue.main.async {
                    if success {
                        self?.state = .loggedIn
                        completion?(nil)
                    } else {
                        Logger.general.error("Failed to authenticate: \(error?.localizedDescription ?? "nil", privacy: .public)")
                        completion?(AuthError(evaluationError: error))
                    }
                }
            }
        } else {
            state = .notAvailable
            completion?(.noAuthAvailable)
        }
    }

    public func invalidateContext() {
        context.invalidate()
    }

}
