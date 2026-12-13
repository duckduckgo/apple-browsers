//
//  CustomConfigurationURLProvider.swift
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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
import PrivacyConfig

public protocol ConfigurationURLProviding {
    func url(for configuration: Configuration) -> URL
}

public protocol CustomConfigurationURLSetting {
    func setCustomURL(_ url: URL?, for configuration: Configuration) throws
    /// Overrides the URL for this launch only. Nothing is persisted.
    func setSessionURL(_ url: URL, for configuration: Configuration)
    var isCustomURLEnabled: Bool { get }
    func isURLOverridden(for configuration: Configuration) -> Bool
}

public enum URLSettingError: LocalizedError {
    case notInternalUser

    public var errorDescription: String? {
        switch self {
        case .notInternalUser:
            return "Not an internal user"
        }
    }
}

public typealias CustomConfigurationURLProviding = ConfigurationURLProviding & CustomConfigurationURLSetting

public class ConfigurationURLProvider: CustomConfigurationURLProviding {

    private let defaultProvider: ConfigurationURLProviding
    private let internalUserDecider: InternalUserDecider
    private var store: CustomConfigurationURLStoring
    private var sessionURLs = [Configuration: URL]()

    public var isCustomURLEnabled: Bool {
        internalUserDecider.isInternalUser
    }

    public init(defaultProvider: ConfigurationURLProviding, internalUserDecider: InternalUserDecider, store: CustomConfigurationURLStoring) {
        self.defaultProvider = defaultProvider
        self.internalUserDecider = internalUserDecider
        self.store = store
    }

    public func url(for configuration: Configuration) -> URL {
        let defaultURL = defaultProvider.url(for: configuration)
        guard isCustomURLEnabled else { return defaultURL }
        if let sessionURL = sessionURLs[configuration] { return sessionURL }

        return savedURL(for: configuration) ?? defaultURL
    }

    /// Return the persisted override even when a temporary session URL takes precedence.
    public func savedURL(for configuration: Configuration) -> URL? {
        store[keyPath: configuration.customURLKeyPath]
    }

    public func setCustomURL(_ url: URL?, for configuration: Configuration) throws {
        guard isCustomURLEnabled else { throw URLSettingError.notInternalUser }
        store[keyPath: configuration.customURLKeyPath] = url
    }

    public func setSessionURL(_ url: URL, for configuration: Configuration) {
        sessionURLs[configuration] = url
    }

    public func isURLOverridden(for configuration: Configuration) -> Bool {
        sessionURLs[configuration] != nil || savedURL(for: configuration) != nil
    }
}
