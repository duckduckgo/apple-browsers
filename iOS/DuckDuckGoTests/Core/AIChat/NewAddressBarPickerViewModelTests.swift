//
//  NewAddressBarPickerViewModelTests.swift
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

import AppExtensionTelemetry
import XCTest
import AIChat
import AppTelemetry
@testable import DuckDuckGo
@_spi(Testing) import PixelKit

final class NewAddressBarPickerViewModelTests: XCTestCase {
    private var aiChatSettings: ObservingMockAIChatSettingsProvider!
    private var pixelKitMock: PixelKitMock!
    private var confirmCalls: [Bool]!
    private var sut: NewAddressBarPickerViewModel!

    override func setUp() {
        super.setUp()
        aiChatSettings = ObservingMockAIChatSettingsProvider()
        pixelKitMock = PixelKitMock()
        confirmCalls = []
        sut = NewAddressBarPickerViewModel(
            aiChatSettings: aiChatSettings,
            pixelFiring: pixelKitMock,
            onConfirm: { [weak self] isDuckAISelected in
                self?.confirmCalls.append(isDuckAISelected)
            }
        )
    }

    override func tearDown() {
        aiChatSettings = nil
        pixelKitMock = nil
        confirmCalls = nil
        sut = nil
        super.tearDown()
    }

    func testDefaultSelectionIsAIEnabled() {
        XCTAssertTrue(sut.isDuckAISelected)
    }

    func testWhenConfirmAndAISelectedThenEnablesAIAndFiresConfirmPixelWithSearchAndAI() {
        sut.isDuckAISelected = true
        sut.confirm()
        XCTAssertEqual(aiChatSettings.lastEnableAIChatSearchInputValue, true)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name, Pixel.Event.aiChatNewAddressBarPickerV2Confirmed.name)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.additionalParameters?[PixelParameters.selection], "search_and_ai")
        XCTAssertEqual(confirmCalls, [true])
    }

    func testWhenConfirmAndSearchOnlySelectedThenDisablesAIAndFiresConfirmPixelWithSearchOnly() {
        sut.isDuckAISelected = false
        sut.confirm()
        XCTAssertEqual(aiChatSettings.lastEnableAIChatSearchInputValue, false)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.pixel.name, Pixel.Event.aiChatNewAddressBarPickerV2Confirmed.name)
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.additionalParameters?[PixelParameters.selection], "search_only")
        XCTAssertEqual(confirmCalls, [false])
    }
}

// MARK: - ObservingMockAIChatSettingsProvider

private final class ObservingMockAIChatSettingsProvider: MockAIChatSettingsProvider {
    var enableAIChatSearchInputUserSettingsCalled = false
    var lastEnableAIChatSearchInputValue: Bool?

    override func enableAIChatSearchInputUserSettings(enable: Bool) {
        enableAIChatSearchInputUserSettingsCalled = true
        lastEnableAIChatSearchInputValue = enable
        super.enableAIChatSearchInputUserSettings(enable: enable)
    }
}
