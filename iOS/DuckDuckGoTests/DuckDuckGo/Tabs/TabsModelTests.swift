//
//  TabsModelTests.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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

import XCTest

@testable import DuckDuckGo
@testable import Core

class TabsModelTests: XCTestCase {

    private let exampleLink = Link(title: nil, url: URL(string: "https://example.com")!)

    private var emptyModel: TabsModel {
        return TabsModel(desktop: false)
    }

    private var singleModel: TabsModel {
        let model = TabsModel(tabs: [
            Tab(link: exampleLink)
        ], desktop: false)
        return model
    }

    private var filledModel: TabsModel {
        let model = TabsModel(tabs: [
            Tab(link: Link(title: "url1", url: URL(string: "https://ur1l.com")!)),
            Tab(link: Link(title: "url2", url: URL(string: "https://ur12.com")!)),
            Tab(link: Link(title: "url3", url: URL(string: "https://ur13.com")!))
        ], desktop: false)
        return model
    }

    func testWhenBulkRemovingAllThenAllTabsAreRemoved() {
        let model = filledModel
        model.removeTabs(model.tabs)
        XCTAssertEqual(model.tabs, [])
    }

    func testWhenBulkRemovingSubsetThenSetTabsAreRemovedAndIndexUpdated() {
        let model = filledModel
        model.select(tab: model.tabs[1])
        let tabToRemove = model.tabs[0]
        model.removeTabs([tabToRemove])
        XCTAssertEqual(model.tabs.count, 2)
        XCTAssertEqual(model.currentIndex, 0)
    }

    func testWhenLocalFileIsMissingThenTabShowingItIsRemovedAndSelectionKept() throws {
        let existingFileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        try Data().write(to: existingFileURL)
        defer { try? FileManager.default.removeItem(at: existingFileURL) }
        let missingFileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        let missingFileTab = Tab(link: Link(title: nil, url: missingFileURL))
        let existingFileTab = Tab(link: Link(title: nil, url: existingFileURL))
        let webTab = Tab(link: exampleLink)
        let model = TabsModel(tabs: [missingFileTab, existingFileTab, webTab], desktop: false)
        model.select(tab: webTab)

        let removedTabs = model.removeTabsShowingMissingLocalFiles()

        XCTAssertEqual(removedTabs, [missingFileTab])
        XCTAssertEqual(model.tabs, [existingFileTab, webTab])
        XCTAssertEqual(model.currentTab, webTab)
    }

    func testWhenOnlyTabShowsMissingLocalFileThenItIsReplacedWithNewTab() {
        let missingFileURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        let missingFileTab = Tab(link: Link(title: nil, url: missingFileURL))
        let model = TabsModel(tabs: [missingFileTab], desktop: false)

        model.removeTabsShowingMissingLocalFiles()

        XCTAssertEqual(model.count, 1)
        XCTAssertNotEqual(model.tabs.first, missingFileTab)
        XCTAssertNil(model.tabs.first?.link)
        XCTAssertEqual(model.currentIndex, 0)
    }

    func testWhenAtLeastOneTabIsNotViewedThenHasUnreadIsTrue() {
        let tab = Tab(link: exampleLink, viewed: false)
        
        let model = filledModel
        model.insert(tab: tab, placement: .afterCurrentTab, selectNewTab: false)

        XCTAssertTrue(model.hasUnread)
    }
    
    func testWhenTabInsertedAfterCurrentThenInsertedAtCorrectLocation() {

        let model = filledModel
        model.insert(tab: Tab(link: exampleLink), placement: .afterCurrentTab, selectNewTab: false)

        XCTAssertNotNil(model.tabs[0].link)
        XCTAssertEqual("https://example.com", model.tabs[1].link?.url.absoluteString)
        XCTAssertNotNil(model.tabs[2].link)
        XCTAssertNotNil(model.tabs[3].link)

    }

    func testWhenTabsAddedViewedIsFalse() {
        XCTAssertFalse(filledModel.tabs[0].viewed)
    }

    func testWhenModelIsNewThenContainsHomeTab() {
        XCTAssertEqual(TabsModel(desktop: false).count, 1)
        XCTAssertNil(TabsModel(desktop: false).get(tabAt: 0)?.link)
        XCTAssertEqual(TabsModel(desktop: false).currentIndex, 0)
    }

    func testWhenTabMovedToInvalidPositionNoChangeMadeToCurrentIndex() {
        let testee = filledModel
        let tab = testee.tabs[1]
        testee.select(tab: tab)
        testee.move(tab: tab, to: 3)
        XCTAssertEqual(1, testee.currentIndex)
        testee.move(tab: tab, to: -1)
        XCTAssertEqual(1, testee.currentIndex)
    }
    
    func testWhenTabMovedToStartOfListThenCurrentIndexUpdatedCorrectly() {
        let testee = filledModel
        let tab = testee.tabs[1]
        testee.select(tab: tab)
        
        testee.move(tab: tab, to: 0)
        XCTAssertEqual(0, testee.currentIndex)
    }

    func testWhenTabMovedToEndOfListThenCurrentIndexUpdatedCorrectly() {
        let testee = filledModel
        let tab = testee.tabs[1]
        testee.select(tab: tab)
        
        testee.move(tab: tab, to: 2)
        XCTAssertEqual(2, testee.currentIndex)
    }

    func testWhenTabExistsThenIndexReturned() {
        let tab = Tab(link: Link(title: nil, url: URL(string: "https://www.example.com")!))
        let testee = filledModel
        testee.insert(tab: tab, placement: .atEnd, selectNewTab: true)
        XCTAssertEqual(testee.indexOf(tab: tab), 3)
    }

    func testWhenTabDoesNotExistThenIndexIsNil() {
        let tab = Tab(link: nil)
        let testee = filledModel
        XCTAssertNil(testee.indexOf(tab: tab))
    }

    func testWhenFirstItemAddedThenCountIsOneAndCurrentIndexIsZero() {
        let testee = emptyModel
        testee.insert(tab: Tab(link: exampleLink), placement: .atEnd, selectNewTab: true)
        XCTAssertEqual(testee.count, 2)
        XCTAssertEqual(testee.currentIndex, 1)
    }

    func testWhenAdditionalItemAddedThenCountIsIncrementedAndCurrentIsSetToNewIndex() {
        let testee = filledModel
        XCTAssertEqual(testee.count, 3)
        XCTAssertEqual(testee.currentIndex, 0)
        testee.insert(tab: Tab(link: exampleLink), placement: .atEnd, selectNewTab: true)
        XCTAssertEqual(testee.count, 4)
        XCTAssertEqual(testee.currentIndex, 3)
    }

    func testWhenItemRemovedThenCountDecrements() {
        let testee = filledModel
        XCTAssertEqual(testee.count, 3)
        let tab = testee.tabs[0]
        testee.remove(tab: tab)
        XCTAssertEqual(testee.count, 2)
    }

    func testWhenFinalItemRemovedThenHomeTabRemains() {
        let testee = singleModel
        let tab = testee.tabs[0]
        testee.remove(tab: tab)
        XCTAssertEqual(testee.count, 1)
        XCTAssertNil(testee.get(tabAt: 0)?.link)
    }

    func testWhenOnlyHomeTabThenNoActiveTabs() {
        let testee = emptyModel
        XCTAssertFalse(testee.hasActiveTabs)
    }

    func testWhenOneOrMoreActiveTabsThenHasActiveTabs() {
        let testee = singleModel
        XCTAssertTrue(testee.hasActiveTabs)
    }

    func testWhenPreviousItemRemovedThenCurrentIndexDecrements() {
        let testee = filledModel
        testee.select(tab: testee.tabs[2])
        let tabToRemove = testee.tabs[0]
        testee.remove(tab: tabToRemove)
        XCTAssertEqual(testee.currentIndex, 1)
    }

    func testWhenLaterItemRemovedThenCurrentIndexStaysTheSame() {
        let testee = filledModel
        testee.select(tab: testee.tabs[0])
        let tabToRemove = testee.tabs[2]
        testee.remove(tab: tabToRemove)
        XCTAssertEqual(testee.currentIndex, 0)
    }

    func testWhenCurrentIsFirstItemAndItIsRemovedThenCurrentIsZero() {
        let testee = filledModel
        testee.select(tab: testee.tabs[0])
        let tabToRemove = testee.tabs[0]
        testee.remove(tab: tabToRemove)
        XCTAssertEqual(testee.currentIndex, 0)
    }

    func testWhenCurrentIsLastItemAndItIsRemovedThenCurrentMovesToNewLast() {
        let testee = filledModel
        testee.select(tab: testee.tabs[2])
        let tabToRemove = testee.tabs[2]
        testee.remove(tab: tabToRemove)
        XCTAssertEqual(testee.currentIndex, 1)
    }

    func testWhenCurrentIsMiddleItemAndItIsRemovedThenCurrentMovesToPrevious() {
        let testee = filledModel
        testee.select(tab: testee.tabs[1])
        let tabToRemove = testee.tabs[1]
        testee.remove(tab: tabToRemove)
        XCTAssertEqual(testee.currentIndex, 0)
    }

    func testWhenLastIsRemovedThenHomeTabCreated() {
        let testee = singleModel
        let tab = testee.tabs[0]
        testee.remove(tab: tab)
        XCTAssertEqual(1, testee.count)
        XCTAssertEqual(0, testee.currentIndex)
    }
    
    func testWhenTabExistsThenReturnTrue() throws {
        let currentHost = try XCTUnwrap(filledModel.tabs[1].link?.url.host)
        XCTAssertTrue(filledModel.tabExists(withHost: currentHost))
        XCTAssertFalse(filledModel.tabExists(withHost: "domaindoesnotexist"))
    }

    func testWhenNormalModeClearAllThenHomeTabRemains() {
        let model = filledModel
        model.clearAll()
        XCTAssertEqual(model.count, 1)
        XCTAssertNil(model.get(tabAt: 0)?.link)
    }

    // MARK: - Insert afterCurrentTab

    func testWhenCurrentIsLastThenAfterCurrentTabInsertsAtEnd() {
        let testee = filledModel
        testee.select(tab: testee.tabs[2])
        let newTab = Tab(link: exampleLink)
        testee.insert(tab: newTab, placement: .afterCurrentTab, selectNewTab: false)
        XCTAssertTrue(testee.tabs[3] === newTab)
        XCTAssertEqual(testee.count, 4)
    }

    func testWhenInsertAfterCurrentWithSelectThenCurrentIndexMovesToNewTab() {
        let testee = filledModel
        testee.select(tab: testee.tabs[0])
        let newTab = Tab(link: exampleLink)
        testee.insert(tab: newTab, placement: .afterCurrentTab, selectNewTab: true)
        XCTAssertEqual(testee.currentIndex, 1)
        XCTAssertTrue(testee.currentTab === newTab)
    }

    // MARK: - Insert replacing

    func testWhenReplacingThenNewTabTakesOldTabIndex() {
        let testee = filledModel
        let oldTab = testee.tabs[1]
        let newTab = Tab(link: exampleLink)
        testee.insert(tab: newTab, placement: .replacing(oldTab), selectNewTab: false)
        XCTAssertTrue(testee.tabs[1] === newTab)
        XCTAssertEqual(testee.count, 3)
        XCTAssertNil(testee.indexOf(tab: oldTab))
    }

    func testWhenReplacingNonCurrentTabThenSelectionIsPreserved() {
        let testee = filledModel
        let selectedTab = testee.tabs[0]
        testee.select(tab: selectedTab)
        let oldTab = testee.tabs[2]
        let newTab = Tab(link: exampleLink)
        testee.insert(tab: newTab, placement: .replacing(oldTab), selectNewTab: false)
        XCTAssertTrue(testee.currentTab === selectedTab)
        XCTAssertEqual(testee.currentIndex, 0)
    }

    func testWhenReplacingNonExistentTabThenNoChange() {
        let testee = filledModel
        let orphanTab = Tab(link: exampleLink)
        let newTab = Tab(link: exampleLink)
        let originalCount = testee.count
        testee.insert(tab: newTab, placement: .replacing(orphanTab), selectNewTab: true)
        XCTAssertEqual(testee.count, originalCount)
        XCTAssertNil(testee.indexOf(tab: newTab))
    }

    // MARK: - nextTab / previousTab / tabBefore

    func testWhenCurrentIsLastThenNextTabWrapsToFirst() {
        let testee = filledModel
        testee.select(tab: testee.tabs[2])
        XCTAssertTrue(testee.nextTab === testee.tabs[0])
    }

    func testWhenCurrentIsFirstThenPreviousTabWrapsToLast() {
        let testee = filledModel
        testee.select(tab: testee.tabs[0])
        XCTAssertTrue(testee.previousTab === testee.tabs[2])
    }

    func testWhenCurrentIsNotFirstThenTabBeforeReturnsPrevious() {
        let testee = filledModel
        let expectedTab = testee.tabs[1]
        testee.select(tab: testee.tabs[2])
        XCTAssertTrue(testee.tabBefore === expectedTab)
    }

    func testWhenCurrentIsFirstThenTabBeforeReturnsNil() {
        let testee = filledModel
        testee.select(tab: testee.tabs[0])
        XCTAssertNil(testee.tabBefore)
    }

    // MARK: - select / tabExists

    func testWhenSelectingNonExistentTabThenCurrentIndexUnchanged() {
        let testee = filledModel
        testee.select(tab: testee.tabs[1])
        let orphanTab = Tab(link: exampleLink)
        testee.select(tab: orphanTab)
        XCTAssertEqual(testee.currentIndex, 1)
    }

    func testWhenTabExistsInModelThenTabExistsReturnsTrue() {
        let testee = filledModel
        let tab = testee.tabs[1]
        XCTAssertTrue(testee.tabExists(tab: tab))
        XCTAssertFalse(testee.tabExists(tab: Tab(link: exampleLink)))
    }

    // MARK: - Fire Mode (allowsEmpty)

    func testWhenFireModeModelCreatedWithEmptyTabsThenTabsAreEmpty() throws {
        let model = TabsModel(tabs: [], desktop: false, mode: .fire)
        XCTAssertEqual(model.count, 0)
        XCTAssertEqual(model.mode, .fire)
        XCTAssertNil(model.currentIndex)
    }

    func testWhenFireModeModelCreatedWithTabsThenTabsArePreserved() {
        let model = TabsModel(tabs: [
            Tab(link: exampleLink),
            Tab(link: exampleLink)
        ], desktop: false, mode: .fire)
        XCTAssertEqual(model.count, 2)
    }

    func testWhenFireModeLastTabRemovedThenNoHomeTabInserted() throws {
        let tab = Tab(link: exampleLink, fireTab: true)
        let model = TabsModel(tabs: [tab], desktop: false, mode: .fire)
        model.remove(tab: tab)
        XCTAssertEqual(model.count, 0)
        XCTAssertTrue(model.tabs.isEmpty)
        XCTAssertNil(model.currentIndex)
    }

    func testWhenFireModeClearAllThenTabsAreCompletelyEmpty() throws {
        let model = TabsModel(tabs: [
            Tab(link: exampleLink),
            Tab(link: exampleLink)
        ], desktop: false, mode: .fire)
        model.clearAll()
        XCTAssertEqual(model.count, 0)
        XCTAssertTrue(model.tabs.isEmpty)
        XCTAssertNil(model.currentIndex)
    }

    // MARK: - Duck.ai Entry Source

    func testWhenSwitchingDuckAITabsThenEachTabKeepsItsOriginalEntrySource() {
        let firstTab = Tab(link: exampleLink, duckAIEntrySource: .addressBarPrompt)
        let secondTab = Tab(link: exampleLink, duckAIEntrySource: .contextualChat)
        let model = TabsModel(tabs: [firstTab, secondTab], currentIndex: 0, desktop: false)

        XCTAssertEqual(model.currentTab?.duckAIEntrySource, .addressBarPrompt)

        model.select(tab: secondTab)

        XCTAssertEqual(model.currentTab?.duckAIEntrySource, .contextualChat)
        XCTAssertEqual(firstTab.duckAIEntrySource, .addressBarPrompt)
    }

    func testWhenTabWithDuckAIEntrySourceIsArchivedThenUnarchivedTabRestoresIt() throws {
        let tab = Tab(link: exampleLink)
        tab.duckAIEntrySource = .serp

        let data = try NSKeyedArchiver.archivedData(withRootObject: tab, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = unarchiver.decodeObject(of: Tab.self, forKey: NSKeyedArchiveRootObjectKey)

        XCTAssertEqual(decoded?.duckAIEntrySource, .serp)
    }

    func testWhenTabWithoutDuckAIEntrySourceIsArchivedThenUnarchivedTabHasNilSource() throws {
        let tab = Tab(link: exampleLink)

        let data = try NSKeyedArchiver.archivedData(withRootObject: tab, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = unarchiver.decodeObject(of: Tab.self, forKey: NSKeyedArchiveRootObjectKey)

        XCTAssertNil(decoded?.duckAIEntrySource)
    }

    func testWhenFireTabWithDuckAIEntrySourceIsArchivedThenUnarchivedTabRestoresIt() throws {
        let tab = Tab(link: exampleLink, fireTab: true)
        tab.duckAIEntrySource = .addressBarPrompt

        let data = try NSKeyedArchiver.archivedData(withRootObject: tab, requiringSecureCoding: false)
        let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
        unarchiver.requiresSecureCoding = false
        let decoded = unarchiver.decodeObject(of: Tab.self, forKey: NSKeyedArchiveRootObjectKey)

        XCTAssertEqual(decoded?.duckAIEntrySource, .addressBarPrompt)
    }

    // MARK: - NSCopying

    func testWhenTabSnapshotTakenThenAllPersistedFieldsArePreserved() {
        let link = Link(title: "Example", url: URL(string: "https://example.com")!, localPath: URL(string: "file:///tmp/local")!)
        let date = Date(timeIntervalSince1970: 1_000_000)
        let unifiedState = UnifiedInputTabState(selectedModelID: "gpt-4",
                                                selectedReasoningMode: nil,
                                                selectedTool: nil)
        let tab = Tab(uid: "test-uid",
                      link: link,
                      viewed: true,
                      desktop: true,
                      lastViewedDate: date,
                      daxEasterEggLogoURL: "https://logo.example.com",
                      contextualChatURL: "https://chat.example.com",
                      supportsTabHistory: true,
                      fireTab: false,
                      unifiedInputState: unifiedState,
                      duckAIEntrySource: .widgetFavorite)

        let snapshot = tab.archivalSnapshot()

        XCTAssertFalse(snapshot === tab)
        XCTAssertEqual(snapshot.uid, "test-uid")
        XCTAssertEqual(snapshot.link?.title, "Example")
        XCTAssertEqual(snapshot.link?.url, URL(string: "https://example.com")!)
        XCTAssertEqual(snapshot.link?.localFileURL, URL(string: "file:///tmp/local")!)
        XCTAssertFalse(snapshot.link === tab.link)
        XCTAssertEqual(snapshot.viewed, true)
        XCTAssertEqual(snapshot.isDesktop, true)
        XCTAssertEqual(snapshot.lastViewedDate, date)
        XCTAssertEqual(snapshot.daxEasterEggLogoURL, "https://logo.example.com")
        XCTAssertEqual(snapshot.contextualChatURL, "https://chat.example.com")
        XCTAssertEqual(snapshot.supportsTabHistory, true)
        XCTAssertEqual(snapshot.fireTab, false)
        XCTAssertEqual(snapshot.unifiedInputState, unifiedState)
        XCTAssertEqual(snapshot.duckAIEntrySource, .widgetFavorite)
    }

    func testWhenModelSnapshotTakenThenMutatingSourceDoesNotAffectSnapshot() {
        let link1 = Link(title: "Page 1", url: URL(string: "https://one.example.com")!)
        let link2 = Link(title: "Page 2", url: URL(string: "https://two.example.com")!)
        let tab1 = Tab(link: link1, fireTab: false)
        let tab2 = Tab(link: link2, fireTab: false)
        let model = TabsModel(tabs: [tab1, tab2], currentIndex: 1, desktop: false)

        let snapshot = model.archivalSnapshot()

        XCTAssertEqual(snapshot.count, 2)
        XCTAssertEqual(snapshot.currentIndex, 1)
        XCTAssertEqual(snapshot.tabs[0].link?.url, URL(string: "https://one.example.com")!)
        XCTAssertEqual(snapshot.tabs[1].link?.url, URL(string: "https://two.example.com")!)

        // Mutate the source model
        tab1.link = Link(title: "Mutated", url: URL(string: "https://mutated.example.com")!)
        model.remove(tab: tab2)

        // Snapshot must be unaffected
        XCTAssertEqual(snapshot.count, 2)
        XCTAssertEqual(snapshot.tabs[0].link?.url, URL(string: "https://one.example.com")!)
        XCTAssertEqual(snapshot.tabs[0].link?.title, "Page 1")
        XCTAssertEqual(snapshot.tabs[1].link?.url, URL(string: "https://two.example.com")!)
    }

}
