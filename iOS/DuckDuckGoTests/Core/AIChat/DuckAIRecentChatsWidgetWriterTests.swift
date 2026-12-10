//
//  DuckAIRecentChatsWidgetWriterTests.swift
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
import Combine
import Core
import DuckAiDataStore
import FeatureFlags_iOS
import UIKit
import XCTest
@testable import DuckDuckGo

final class DuckAIRecentChatsWidgetWriterTests: XCTestCase {

    private var directory: URL!
    private var observer: FakeChatsObserver!
    private var notificationCenter: NotificationCenter!
    private var queue: DispatchQueue!
    private var isAvailable = true
    private var reloadCount = 0
    private var files: [String: Data] = [:]
    private var sut: DuckAIRecentChatsWidgetWriter?

    private var location: DuckAIWidgetsLocation { DuckAIWidgetsLocation(directoryURL: directory) }

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        observer = FakeChatsObserver()
        notificationCenter = NotificationCenter()
        queue = DispatchQueue(label: "DuckAIRecentChatsWidgetWriterTests")
        isAvailable = true
        reloadCount = 0
        files = [:]
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        sut = nil
        directory = nil
        observer = nil
        notificationCenter = nil
        queue = nil
        super.tearDown()
    }

    func testWhenChatsArriveThenTheyAreWrittenNewestFirstAndTheWidgetReloads() throws {
        start()

        observer.send([record("a", lastEdit: "2026-12-01T10:00:00.000Z"),
                       record("b", lastEdit: "2026-12-02T10:00:00.000Z"),
                       record("p", lastEdit: "2026-11-01T10:00:00.000Z", pinned: true)])
        settle()

        XCTAssertEqual(location.readRecentChats()?.chats.map(\.id), ["b", "a", "p"])
        XCTAssertEqual(location.readRecentChats()?.chats.last?.isPinned, true)
        XCTAssertEqual(reloadCount, 1)
    }

    func testWhenAChatHasRepliesThenItsPreviewIsTheStartOfTheLastMessage() {
        start()

        observer.send([record("a", messages: [["role": "user", "content": "Hi"],
                                              ["role": "assistant", "content": "## Plan\n\n- **Walk** daily"]])])
        settle()

        XCTAssertEqual(location.readRecentChats()?.chats.first?.preview, "Plan Walk daily")
    }

    func testWhenAChatMadeAnImageThenItsThumbnailIsWrittenBesideTheChats() throws {
        files["img-1"] = Self.pngData
        start()

        observer.send([imageRecord("a", fileRef: "img-1")])
        settle()

        let fileName = try XCTUnwrap(location.readRecentChats()?.chats.first?.thumbnailFileName)
        let thumbnail = try XCTUnwrap(UIImage(contentsOfFile: location.thumbnailURL(fileName: fileName).path))
        XCTAssertLessThanOrEqual(max(thumbnail.size.width, thumbnail.size.height) * thumbnail.scale,
                                 CGFloat(DuckAIRecentChatsWidgetWriter.thumbnailMaxPixelSize))
    }

    func testWhenAnImageCannotBeReadThenTheChatIsWrittenWithoutAThumbnail() {
        start()

        observer.send([imageRecord("a", fileRef: "missing")])
        settle()

        XCTAssertEqual(location.readRecentChats()?.chats.map(\.id), ["a"])
        XCTAssertNil(location.readRecentChats()?.chats.first?.thumbnailFileName)
    }

    func testWhenAChatWithAnImageLeavesTheWidgetThenItsThumbnailIsRemoved() throws {
        files["img-1"] = Self.pngData
        start()
        observer.send([imageRecord("a", fileRef: "img-1")])
        settle()

        observer.send([record("b")])
        settle()

        let remaining = try FileManager.default.contentsOfDirectory(atPath: location.thumbnailsDirectoryURL.path)
        XCTAssertEqual(remaining, [])
    }

    func testWhenDuckAIIsTurnedOffThenThumbnailsAreRemovedWithTheChats() {
        files["img-1"] = Self.pngData
        start()
        observer.send([imageRecord("a", fileRef: "img-1")])
        settle()

        isAvailable = false
        sut?.refresh()
        settle()

        XCTAssertFalse(FileManager.default.fileExists(atPath: location.thumbnailsDirectoryURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: location.recentChatsFileURL.path))
    }

    func testWhenChatsChangeThenTheSnapshotIsRewritten() {
        start()
        observer.send([record("a")])
        settle()

        observer.send([record("a"), record("b", lastEdit: "2026-12-09T10:00:00.000Z")])
        settle()

        XCTAssertEqual(location.readRecentChats()?.chats.map(\.id), ["b", "a"])
        XCTAssertEqual(reloadCount, 2)
    }

    func testWhenTheSameChatsArriveAgainThenNothingIsRewrittenOrReloaded() {
        start()
        observer.send([record("a")])
        settle()

        observer.send([record("a")])
        settle()

        XCTAssertEqual(reloadCount, 1)
    }

    /// A relaunch with unchanged chats must not spend the widget's reload budget.
    func testWhenTheFileAlreadyHoldsTheSameChatsThenARelaunchDoesNotReload() {
        start()
        observer.send([record("a")])
        settle()
        sut = nil
        reloadCount = 0

        start()
        observer.send([record("a")])
        settle()

        XCTAssertEqual(reloadCount, 0)
    }

    func testWhenTheChatsAreClearedThenTheSnapshotIsEmpty() {
        start()
        observer.send([record("a")])
        settle()

        observer.send([])
        settle()

        XCTAssertEqual(location.readRecentChats(), DuckAIRecentChatsSnapshot(chats: []))
        XCTAssertEqual(reloadCount, 2)
    }

    func testWhenAShownChatIsDeletedThenItLeavesTheWidgetWithoutWaitingForTheDebounce() throws {
        try writeExistingSnapshot()
        sut = makeWriter(chatsObserver: observer, debounce: { _, _ in Empty(completeImmediately: false).eraseToAnyPublisher() })
        sut?.start()
        settle()

        observer.send([record("old"), record("new")])
        settle()
        XCTAssertEqual(location.readRecentChats()?.chats.map(\.id), ["old"])

        observer.send([record("new")])
        settle()
        XCTAssertEqual(location.readRecentChats()?.chats.map(\.id), ["new"])
        XCTAssertEqual(reloadCount, 1)
    }

    func testWhenUnavailableAtLaunchThenAnExistingSnapshotIsRemovedAndChatsAreNotObserved() throws {
        try writeExistingSnapshot()
        isAvailable = false

        start()

        XCTAssertFalse(FileManager.default.fileExists(atPath: location.recentChatsFileURL.path))
        XCTAssertEqual(reloadCount, 1)
        XCTAssertEqual(observer.subscriptions, 0)
    }

    func testWhenUnavailableWithNoSnapshotThenNothingReloads() {
        isAvailable = false

        start()

        XCTAssertEqual(reloadCount, 0)
    }

    func testWhenDuckAISettingsTurnItOffThenTheSnapshotIsRemoved() {
        start()
        observer.send([record("a")])
        settle()

        isAvailable = false
        notificationCenter.post(name: .aiChatSettingsChanged, object: nil)
        settle()

        XCTAssertFalse(FileManager.default.fileExists(atPath: location.recentChatsFileURL.path))
        XCTAssertEqual(reloadCount, 2)
    }

    func testWhenAvailableAgainThenTheChatsAreWrittenAgain() {
        start()
        observer.send([record("a")])
        settle()
        isAvailable = false
        sut?.refresh()
        settle()

        isAvailable = true
        sut?.refresh()
        settle()

        XCTAssertEqual(location.readRecentChats()?.chats.map(\.id), ["a"])
        XCTAssertEqual(reloadCount, 3)
    }

    func testWhenObservingChatsFailsThenTheNextRefreshObservesThemAgain() {
        observer.failsNextSubscription = true
        start()

        observer.send([record("a")])
        sut?.refresh()
        settle()

        XCTAssertEqual(observer.subscriptions, 2)
        XCTAssertEqual(location.readRecentChats()?.chats.map(\.id), ["a"])
    }

    func testWhenNativeStorageIsOffThenAnExistingSnapshotIsRemoved() throws {
        try writeExistingSnapshot()

        sut = makeWriter(chatsObserver: nil)
        sut?.start()
        settle()

        XCTAssertFalse(FileManager.default.fileExists(atPath: location.recentChatsFileURL.path))
        XCTAssertEqual(reloadCount, 1)
    }

    // MARK: - Helpers

    private func start() {
        sut = makeWriter(chatsObserver: observer)
        sut?.start()
        settle()
    }

    private func makeWriter(chatsObserver: DuckAiNativeChatsObserving?,
                            debounce: @escaping DuckAIRecentChatsWidgetWriter.Debounce = { publisher, _ in publisher }) -> DuckAIRecentChatsWidgetWriter {
        DuckAIRecentChatsWidgetWriter(chatsObserver: chatsObserver,
                                      readFile: { [unowned self] in self.files[$0] },
                                      isAvailable: { [unowned self] in self.isAvailable },
                                      location: location,
                                      notificationCenter: notificationCenter,
                                      queue: queue,
                                      debounce: debounce,
                                      reloadTimelines: { [unowned self] in self.reloadCount += 1 })
    }

    /// Writes hop onto the writer's queue, so two passes drain the hop and the write it schedules.
    private func settle() {
        queue.sync {}
        queue.sync {}
    }

    private func writeExistingSnapshot() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let snapshot = DuckAIRecentChatsSnapshot(chats: [.init(id: "old", title: "Old", lastEdit: Date(), isPinned: false)])
        try JSONEncoder().encode(snapshot).write(to: location.recentChatsFileURL)
    }

    private func record(_ id: String, lastEdit: String = "2026-12-01T10:00:00.000Z", pinned: Bool = false,
                        messages: [[String: Any]] = [], fileRefs: [String] = []) -> DuckAiChatRecord {
        let json: [String: Any] = ["chatId": id, "title": "Chat \(id)", "lastEdit": lastEdit, "pinned": pinned,
                                   "messages": messages, "fileRefs": fileRefs]
        return DuckAiChatRecord(chatId: id, data: (try? JSONSerialization.data(withJSONObject: json)) ?? Data())
    }

    private func imageRecord(_ id: String, fileRef: String) -> DuckAiChatRecord {
        record(id, messages: [["role": "user", "content": "Draw a duck"],
                              ["role": "assistant", "content": "Here's your image",
                               "parts": [["type": "ui-component", "name": "generate-image"]]]],
               fileRefs: [fileRef])
    }

    private static let pngData = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300)).pngData { context in
        UIColor.systemBlue.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
    }
}

final class DuckAIRecentChatsSnapshotMappingTests: XCTestCase {

    func testWhenMappingChatsThenTheNewestComesFirstAndDatesAreParsed() {
        let snapshot = DuckAIRecentChatsSnapshot(mapping: [
            (chat("1", lastEdit: "2026-12-01T21:31:54.260Z", pinned: true), nil),
            (chat("2", lastEdit: "2026-12-02T08:00:00Z"), nil)
        ])

        XCTAssertEqual(snapshot.chats.map(\.id), ["2", "1"])
        XCTAssertEqual(snapshot.chats.last?.isPinned, true)
        XCTAssertEqual(snapshot.chats.last?.lastEdit.timeIntervalSince1970 ?? 0, 1_796_160_714.26, accuracy: 0.001)
        XCTAssertEqual(snapshot.chats.first?.lastEdit, Date(timeIntervalSince1970: 1_796_198_400))
    }

    func testWhenAChatDateCannotBeReadThenThatChatIsDropped() {
        let snapshot = DuckAIRecentChatsSnapshot(mapping: [(chat("1", lastEdit: ""), nil), (chat("2"), nil), (chat("3", lastEdit: "yesterday"), nil)])

        XCTAssertEqual(snapshot.chats.map(\.id), ["2"])
    }

    func testWhenThereAreMoreChatsThanTheLargestWidgetShowsThenTheNewestAreKept() {
        let snapshot = DuckAIRecentChatsSnapshot(mapping: (1...9).map { (chat("\($0)", lastEdit: "2026-12-0\($0)T10:00:00Z"), nil) })

        XCTAssertEqual(snapshot.chats.map(\.id), ["9", "8", "7", "6", "5", "4", "3", "2"])
    }

    func testWhenAChatHasNoTitleThenItIsKeptAndShowsTheFallback() {
        let snapshot = DuckAIRecentChatsSnapshot(mapping: [(chat("1", title: "  \n"), nil)])

        XCTAssertEqual(snapshot.chats.first?.title(orFallback: "Untitled chat"), "Untitled chat")
        XCTAssertEqual(DuckAIRecentChatsSnapshot.Chat(id: "2", title: "Trip", lastEdit: Date(), isPinned: false).title(orFallback: "Untitled chat"), "Trip")
    }

    func testWhenAReplyIsMarkdownThenThePreviewIsOnePlainLine() {
        XCTAssertEqual(DuckAIRecentChatsSnapshot.preview(from: "# Title\n\n1. **Bold** and *soft*\n> quoted `code`"),
                       "Title Bold and soft quoted code")
        XCTAssertEqual(DuckAIRecentChatsSnapshot.preview(from: "```swift\nlet x = 1\n```\nDone"), "let x = 1 Done")
        XCTAssertNil(DuckAIRecentChatsSnapshot.preview(from: " \n "))
        XCTAssertNil(DuckAIRecentChatsSnapshot.preview(from: nil))
    }

    func testWhenAReplyIsLongThenThePreviewIsCapped() {
        XCTAssertEqual(DuckAIRecentChatsSnapshot.preview(from: String(repeating: "a", count: 1000))?.count, 200)
    }

    func testWhenAChatMadeAnImageThenItNamesAThumbnailForItsLastFile() {
        let image = DuckAiChat(chatId: "1", title: "Ducks", model: "", lastEdit: "2026-12-01T10:00:00Z", pinned: false,
                               fileRefs: ["first", "last-1"], isImageGeneration: true)
        let unsafeName = DuckAiChat(chatId: "2", title: "Ducks", model: "", lastEdit: "2026-12-01T10:00:00Z", pinned: false,
                                    fileRefs: ["../escape"], isImageGeneration: true)
        let text = DuckAiChat(chatId: "3", title: "Plan", model: "", lastEdit: "2026-12-01T10:00:00Z", pinned: false, fileRefs: ["doc"])

        let snapshot = DuckAIRecentChatsSnapshot(mapping: [(image, nil), (unsafeName, nil), (text, nil)])

        XCTAssertEqual(snapshot.chats.map(\.thumbnailFileName), ["last-1.jpg", nil, nil])
    }

    private func chat(_ id: String, title: String = "Title", lastEdit: String = "2026-12-01T10:00:00.000Z", pinned: Bool = false) -> DuckAiChat {
        DuckAiChat(chatId: id, title: title, model: "", lastEdit: lastEdit, pinned: pinned)
    }
}

final class DuckAIRecentChatsWidgetAvailabilityTests: XCTestCase {

    func testWhenEveryGateIsOnThenTheWidgetMayShowChats() {
        XCTAssertTrue(availability(flags: [.aiChatRecentChatsWidget, .aiChatNativeStorage], isAIChatEnabled: true).isAvailable)
    }

    func testWhenTheWidgetFlagIsOffThenTheWidgetMayNotShowChats() {
        XCTAssertFalse(availability(flags: [.aiChatNativeStorage], isAIChatEnabled: true).isAvailable)
    }

    func testWhenNativeStorageIsOffThenTheWidgetMayNotShowChats() {
        XCTAssertFalse(availability(flags: [.aiChatRecentChatsWidget], isAIChatEnabled: true).isAvailable)
    }

    func testWhenDuckAIIsTurnedOffThenTheWidgetMayNotShowChats() {
        XCTAssertFalse(availability(flags: [.aiChatRecentChatsWidget, .aiChatNativeStorage], isAIChatEnabled: false).isAvailable)
    }

    private func availability(flags: [FeatureFlag], isAIChatEnabled: Bool) -> DuckAIRecentChatsWidgetAvailability {
        DuckAIRecentChatsWidgetAvailability(featureFlagger: MockFeatureFlagger(enabledFeatureFlags: flags),
                                            aiChatSettings: MockAIChatSettingsProvider(isAIChatEnabled: isAIChatEnabled))
    }
}

private final class FakeChatsObserver: DuckAiNativeChatsObserving {

    /// Like the database, a new subscriber gets the current chats once there are any.
    private let chats = CurrentValueSubject<[DuckAiChatRecord]?, Error>(nil)
    private(set) var subscriptions = 0
    var failsNextSubscription = false

    func send(_ records: [DuckAiChatRecord]) {
        chats.send(records)
    }

    func chatsPublisher() -> AnyPublisher<[DuckAiChatRecord], Error> {
        subscriptions += 1
        if failsNextSubscription {
            failsNextSubscription = false
            return Fail(error: CocoaError(.fileReadUnknown)).eraseToAnyPublisher()
        }
        return chats.compactMap { $0 }.eraseToAnyPublisher()
    }
}
