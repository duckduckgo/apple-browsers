//
//  SpecialErrorPageNavigationHandler+SSL.swift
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

import Foundation
import Common
import FoundationExtensions
import PrivacyConfig
import SpecialErrorPages
import AppTelemetry
import PixelKit

protocol SSLSpecialErrorPageNavigationHandling {
    func handleServerTrustChallenge(_ challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void)
    func makeNewRequestURLAndSpecialErrorDataIfEnabled(error: NSError) -> SSLSpecialError?
    func errorPageVisited(errorType: SSLErrorType)
}

final class SSLErrorPageNavigationHandler {
    private var shouldBypassSSLError = false

    private let urlCredentialCreator: URLCredentialCreating
    private let storageCache: StorageCache

    init(
        urlCredentialCreator: URLCredentialCreating = URLCredentialCreator(),
        storageCache: StorageCache = AppDependencyProvider.shared.storageCache
    ) {
        self.urlCredentialCreator = urlCredentialCreator
        self.storageCache = storageCache
    }
}

// MARK: - SSLSpecialErrorPageNavigationHandling

extension SSLErrorPageNavigationHandler: SSLSpecialErrorPageNavigationHandling {

    func handleServerTrustChallenge(_ challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard shouldBypassSSLError,
              let credential = urlCredentialCreator.urlCredentialFrom(trust: challenge.protectionSpace.serverTrust) else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        shouldBypassSSLError = false
        completionHandler(.useCredential, credential)
    }

    func makeNewRequestURLAndSpecialErrorDataIfEnabled(error: NSError) -> SSLSpecialError? {
        guard error.isServerCertificateUntrusted,
              let errorType = error.sslErrorType,
              let failedURL = error.failedUrl,
              let host = failedURL.host
        else {
            return nil
        }

        let errorData = SpecialErrorData.ssl(
            type: errorType,
            domain: host,
            eTldPlus1: storageCache.tld.eTLDplus1(host) ?? host
        )

        return SSLSpecialError(type: errorType, error: SpecialErrorModel(url: failedURL, errorData: errorData))
    }

    func errorPageVisited(errorType: SSLErrorType) {
        PixelKit.fire(Pixel.Event.certificateWarningDisplayed(errorType.pixelParameter))
    }

}

// MARK: - SSLErrorPageNavigationHandler

extension SSLErrorPageNavigationHandler: SpecialErrorPageActionHandler {

    func leaveSite() {
        PixelKit.fire(Pixel.Event.certificateWarningLeaveClicked)
    }

    func visitSite() {
        shouldBypassSSLError = true
    }

    func advancedInfoPresented() {
        PixelKit.fire(Pixel.Event.certificateWarningAdvancedClicked)
    }
    
}
