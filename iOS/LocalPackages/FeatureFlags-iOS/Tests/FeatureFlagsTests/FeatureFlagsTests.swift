//
//  FeatureFlagsTests.swift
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

import FeatureFlags_iOS
import Foundation
import PrivacyConfig
import PrivacyConfigTestsUtils
import XCTest

final class FeatureFlagsTests: XCTestCase {

    func testDebounceLogic2026UsesIOSBrowserConfigAndIsEnabledByDefault() {
        let flag = FeatureFlag.debounceLogic2026
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? iOSBrowserConfigSubfeature, .debounceLogic2026)
        XCTAssertEqual(subfeature.parent, .iOSBrowserConfig)
        XCTAssertEqual(subfeature.rawValue, "debounceLogic2026")
        guard case .enabled = flag.defaultValue else {
            XCTFail("Expected enabled default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testIdleReturnLaunchWaitProtectionIsARemoteKillSwitchEnabledByDefault() {
        let flag = FeatureFlag.idleReturnLaunchWaitProtection
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? iOSBrowserConfigSubfeature, .idleReturnLaunchWaitProtection)
        XCTAssertEqual(subfeature.parent, .iOSBrowserConfig)
        XCTAssertEqual(subfeature.rawValue, "idleReturnLaunchWaitProtection")
        guard case .enabled = flag.defaultValue else {
            XCTFail("Expected enabled default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testContextualOnboardingTimeLimitUsesIOSBrowserConfigAndInternalOnlyDefault() {
        let flag = FeatureFlag.contextualOnboardingTimeLimit
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? iOSBrowserConfigSubfeature, .contextualOnboardingTimeLimit)
        XCTAssertEqual(subfeature.parent, .iOSBrowserConfig)
        XCTAssertEqual(subfeature.parent.rawValue, "iOSBrowserConfig")
        XCTAssertEqual(subfeature.rawValue, "contextualOnboardingTimeLimit")
        guard case .internalOnly = flag.defaultValue else {
            XCTFail("Expected internal-only default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testLocalModelsUsesTheSharedSubfeatureAndInternalOnlyDefault() {
        let flag = FeatureFlag.aiChatLocalModels
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? AIChatSubfeature, .localModels)
        XCTAssertEqual(subfeature.parent, .aiChat)
        XCTAssertEqual(subfeature.rawValue, "localModels")
        guard case .internalOnly = flag.defaultValue else {
            XCTFail("Expected internal-only default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testAttachmentPrivacyUsesRemoteKillSwitchAndInternalOnlyDefault() {
        let flag = FeatureFlag.unifiedToggleInputAttachmentPrivacy
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? AIChatSubfeature, .unifiedToggleInputAttachmentPrivacy)
        XCTAssertEqual(subfeature.parent, .aiChat)
        guard case .internalOnly = flag.defaultValue else {
            XCTFail("Expected internal-only default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testPastedTextUsesItsOwnRemoteKillSwitchAndInternalOnlyDefault() {
        let flag = FeatureFlag.unifiedToggleInputPastedText
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? AIChatSubfeature, .unifiedToggleInputPastedText)
        XCTAssertEqual(subfeature.parent, .aiChat)
        XCTAssertEqual(subfeature.rawValue, "unifiedToggleInputPastedText")
        guard case .internalOnly = flag.defaultValue else {
            XCTFail("Expected internal-only default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testKeyboardEdgeSweepUsesItsOwnRemoteKillSwitchAndInternalOnlyDefault() {
        let flag = FeatureFlag.unifiedToggleInputKeyboardEdgeSweep
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? AIChatSubfeature, .unifiedToggleInputKeyboardEdgeSweep)
        XCTAssertEqual(subfeature.parent, .aiChat)
        XCTAssertEqual(subfeature.rawValue, "unifiedToggleInputKeyboardEdgeSweep")
        guard case .internalOnly = flag.defaultValue else {
            XCTFail("Expected internal-only default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testIPadAttachmentPrivacyUsesItsOwnRemoteKillSwitchAndInternalOnlyDefault() {
        let flag = FeatureFlag.aiChatAttachmentPrivacyIPad
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? AIChatSubfeature, .iPadAttachmentPrivacy)
        XCTAssertEqual(subfeature.parent, .aiChat)
        XCTAssertEqual(subfeature.rawValue, "iPadAttachmentPrivacy")
        guard case .internalOnly = flag.defaultValue else {
            XCTFail("Expected internal-only default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testAddressBarRecentChatsUsesItsOwnRemoteKillSwitchAndIsEnabledByDefault() {
        let flag = FeatureFlag.aiChatAddressBarRecentChats
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? AIChatSubfeature, .addressBarRecentChats)
        XCTAssertEqual(subfeature.parent, .aiChat)
        XCTAssertEqual(subfeature.rawValue, "addressBarRecentChats")
        guard case .enabled = flag.defaultValue else {
            XCTFail("Expected enabled default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testChromeMenuButtonIPadUsesItsOwnRemoteFlagAndIsInternalOnlyByDefault() {
        let flag = FeatureFlag.aiChatChromeMenuButtonIPad
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? AIChatSubfeature, .iPadChromeMenuButton)
        XCTAssertEqual(subfeature.parent, .aiChat)
        XCTAssertEqual(subfeature.rawValue, "iPadChromeMenuButton")
        guard case .internalOnly = flag.defaultValue else {
            XCTFail("Expected internal-only default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testContextualSidebarIPadUsesItsOwnRemoteFlagAndIsInternalOnlyByDefault() {
        let flag = FeatureFlag.ipadAIChatContextSidebar
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? AIChatSubfeature, .iPadContextualSidebar)
        XCTAssertEqual(subfeature.parent, .aiChat)
        XCTAssertEqual(subfeature.rawValue, "iPadContextualSidebar")
        guard case .internalOnly = flag.defaultValue else {
            XCTFail("Expected internal-only default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testWhenSubfeatureIsMissingThenProvidedDefaultValueIsReturned() {
        let configData = """
        {
            "features": {},
            "unprotectedTemporary": []
        }
        """.data(using: .utf8)!
        let manager = PrivacyConfigurationManager(
            fetchedETag: nil,
            fetchedData: nil,
            embeddedDataProvider: MockEmbeddedDataProvider(data: configData, etag: "test"),
            localProtection: MockDomainsProtectionStore(),
            internalUserDecider: MockInternalUserDecider())
        let config = manager.privacyConfig
        let subfeature = iOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests

        XCTAssertFalse(config.isSubfeatureEnabled(subfeature, defaultValue: false))
        XCTAssertTrue(config.isSubfeatureEnabled(subfeature, defaultValue: true))
    }

    func testWhenReadingIOSBrowserConfigSubfeatureThenParentAndRawValueAreStable() {
        let subfeature = iOSBrowserConfigSubfeature.tabEvictionOnMemoryWarning

        XCTAssertEqual(subfeature.parent, .iOSBrowserConfig)
        XCTAssertEqual(subfeature.rawValue, "tabEvictionOnMemoryWarning")
    }

    func testTabEvictionFlagsAreDefaultEnabledRemoteReleasableAndLocallyOverridable() {
        let cases: [(FeatureFlag, iOSBrowserConfigSubfeature)] = [
            (.tabEvictionOnMemoryWarning, .tabEvictionOnMemoryWarning),
            (.tabLRUEviction, .tabLRUEviction)
        ]

        for (flag, expectedSubfeature) in cases {
            guard case let .remoteReleasable(subfeature) = flag.source else {
                XCTFail("Expected remote-releasable source for \(flag.rawValue)")
                continue
            }
            XCTAssertEqual((subfeature as? iOSBrowserConfigSubfeature)?.rawValue, expectedSubfeature.rawValue)
            guard case .enabled = flag.defaultValue else {
                XCTFail("Expected enabled default for \(flag.rawValue)")
                continue
            }
            XCTAssertTrue(flag.supportsLocalOverriding)
        }
    }

    func testLegacyDeviceRenamePatchFlagIsDefaultEnabledAndRemoteReleasable() {
        let flag = FeatureFlag.syncCanUsePatchEndpointForLegacyDeviceRename
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }

        XCTAssertEqual((subfeature as? SyncSubfeature)?.rawValue,
                       SyncSubfeature.canUsePatchEndpointForLegacyDeviceRename.rawValue)
        guard case .enabled = flag.defaultValue else {
            XCTFail("Expected enabled default")
            return
        }
        XCTAssertTrue(flag.supportsLocalOverriding)
    }

    func testNewTabPageRedesignNewUsersIsARemoteKillSwitchEnabledByDefault() {
        let flag = FeatureFlag.newTabPageRedesignNewUsers
        guard case let .remoteReleasable(subfeature) = flag.source else {
            XCTFail("Expected remote-releasable source")
            return
        }
        XCTAssertEqual(subfeature as? iOSBrowserConfigSubfeature, .newTabPageRedesignNewUsers)
        XCTAssertEqual(subfeature.parent, .iOSBrowserConfig)
        guard case .enabled = flag.defaultValue else {
            XCTFail("Expected enabled default")
            return
        }
        XCTAssertNil(flag.cohortType)
        XCTAssertTrue(flag.supportsLocalOverriding)
    }
}
