//
//  DuckAIRecentChatsWidgetDataTests.swift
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

import AIChat
import Core
@_spi(Testing) import PixelKit
import UIKit
import XCTest
@testable import DuckDuckGo

final class DuckAIRecentChatsWidgetStateTests: XCTestCase {

    private let chat = DuckAIRecentChatsSnapshot.Chat(id: "1", title: "Trip", lastEdit: Date(), isPinned: false)

    func testWhenDuckAIIsOffThenTheWidgetIsDisabledEvenWithChats() {
        XCTAssertEqual(DuckAIRecentChatsWidgetState(snapshot: .init(chats: [chat]), isAIChatEnabled: false), .disabled)
    }

    func testWhenThereIsNoSnapshotThenTheWidgetIsEmpty() {
        XCTAssertEqual(DuckAIRecentChatsWidgetState(snapshot: nil, isAIChatEnabled: true), .empty)
    }

    func testWhenTheSnapshotHasNoChatsThenTheWidgetIsEmpty() {
        XCTAssertEqual(DuckAIRecentChatsWidgetState(snapshot: .init(chats: []), isAIChatEnabled: true), .empty)
    }

    func testWhenTheSnapshotHasChatsThenTheWidgetShowsThem() {
        XCTAssertEqual(DuckAIRecentChatsWidgetState(snapshot: .init(chats: [chat]), isAIChatEnabled: true), .chats([chat]))
    }
}

final class DuckAIRecentChatAgeTests: XCTestCase {

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private let now = ISO8601DateFormatter().date(from: "2026-12-09T15:00:00Z")!

    func testWhenEditedRecentlyThenTheAgeIsBucketedByMinutesThenHours() {
        XCTAssertEqual(age(secondsAgo: 30), .now)
        XCTAssertEqual(age(secondsAgo: 5 * 60), .minutes(5))
        XCTAssertEqual(age(secondsAgo: 2 * 3600 + 59), .hours(2))
        XCTAssertEqual(age(secondsAgo: 23 * 3600), .hours(23))
    }

    func testWhenEditedOverADayAgoThenTheAgeIsYesterdayThenWeekdayThenDate() {
        XCTAssertEqual(age(secondsAgo: 25 * 3600), .yesterday)
        let threeDaysAgo = now.addingTimeInterval(-3 * 86400)
        XCTAssertEqual(age(secondsAgo: 3 * 86400), .thisWeek(threeDaysAgo))
        let tenDaysAgo = now.addingTimeInterval(-10 * 86400)
        XCTAssertEqual(age(secondsAgo: 10 * 86400), .older(tenDaysAgo))
    }

    private func age(secondsAgo: TimeInterval) -> DuckAIRecentChatAge {
        DuckAIRecentChatAge(lastEdit: now.addingTimeInterval(-secondsAgo), now: now, calendar: calendar)
    }
}

final class DuckAIRecentChatsDeepLinkTests: XCTestCase {

    func testWhenBuildingAChatLinkThenItParsesBackToTheChatAndSource() {
        let url = DuckAIRecentChatsDeepLink.chatURL(chatID: "abc-123", source: WidgetSourceType.recentChats.rawValue)

        XCTAssertEqual(AppDeepLinkSchemes.fromURL(url), .openAIChat)
        XCTAssertEqual(DuckAIRecentChatsDeepLink.chatID(from: url), "abc-123")
        XCTAssertEqual(AIChatEntryPointSource.forDeepLink(url), .widgetRecentChats)
    }

    func testWhenBuildingANewChatLinkThenItHasNoChatButKeepsTheSource() {
        let url = DuckAIRecentChatsDeepLink.newChatURL(source: WidgetSourceType.recentChats.rawValue)

        XCTAssertNil(DuckAIRecentChatsDeepLink.chatID(from: url))
        XCTAssertEqual(AIChatEntryPointSource.forDeepLink(url), .widgetRecentChats)
    }

    func testWhenTheChatIDIsEmptyThenThereIsNoChat() {
        XCTAssertNil(DuckAIRecentChatsDeepLink.chatID(from: URL(string: "ddgOpenAIChat://?chatID=")!))
    }
}

final class AIChatDeepLinkHandlerRecentChatsTests: XCTestCase {

    private var presenter: RecordingAIChatDeepLinkPresenter!
    private var pixelKit: PixelKitMock!

    override func setUp() {
        super.setUp()
        presenter = RecordingAIChatDeepLinkPresenter()
        pixelKit = PixelKitMock()
    }

    override func tearDown() {
        presenter = nil
        pixelKit = nil
        super.tearDown()
    }

    func testWhenTheLinkNamesAChatThenThatChatOpensAttributedToTheWidget() {
        handle(DuckAIRecentChatsDeepLink.chatURL(chatID: "abc", source: WidgetSourceType.recentChats.rawValue))

        XCTAssertEqual(presenter.openedChats, [.init(chatID: "abc", source: .widgetRecentChats)])
        XCTAssertEqual(presenter.newChatSources, [])
        XCTAssertEqual(pixelKit.actualFireCalls, [.init(pixel: DuckAIRecentChatsWidgetPixel.chatOpened, frequency: .dailyAndCount)])
    }

    func testWhenTheLinkNamesNoChatThenANewChatOpensAttributedToTheWidget() {
        handle(DuckAIRecentChatsDeepLink.newChatURL(source: WidgetSourceType.recentChats.rawValue))

        XCTAssertEqual(presenter.openedChats, [])
        XCTAssertEqual(presenter.newChatSources, [.widgetRecentChats])
        XCTAssertEqual(pixelKit.actualFireCalls, [.init(pixel: DuckAIRecentChatsWidgetPixel.newChatOpened, frequency: .dailyAndCount)])
    }

    private func handle(_ url: URL) {
        AIChatDeepLinkHandler(pixelFiring: pixelKit).handleDeepLink(url, on: presenter)
    }
}

private final class RecordingAIChatDeepLinkPresenter: UIViewController, AIChatDeepLinkPresenting {

    struct OpenedChat: Equatable {
        let chatID: String
        let source: AIChatEntryPointSource
    }

    private(set) var openedChats: [OpenedChat] = []
    private(set) var newChatSources: [AIChatEntryPointSource] = []

    override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        completion?()
    }

    func openAIVoiceChatFromDeepLink(source: AIChatEntryPointSource) {}

    func openAIChat(sharedContentID: UUID, source: AIChatEntryPointSource) {}

    func openAIChatFromDeepLink(chatID: String, source: AIChatEntryPointSource) {
        openedChats.append(.init(chatID: chatID, source: source))
    }

    // swiftlint:disable:next function_parameter_count
    func openAIChat(source: AIChatEntryPointSource,
                    _ query: String?,
                    autoSend: Bool,
                    payload: Any?,
                    flowType: AIChatOnboardingFlowType,
                    tools: [AIChatRAGTool]?,
                    modelId: String?,
                    reasoningEffort: AIChatReasoningEffort?,
                    attachments: AIChatPromptAttachments,
                    reportsNewTab: Bool?,
                    forcesNewTab: Bool,
                    fromDeepLink: Bool,
                    termsAccepted: Bool,
                    nativePromptFlow: DuckAIPromptFlowStart?) {
        newChatSources.append(source)
    }
}
