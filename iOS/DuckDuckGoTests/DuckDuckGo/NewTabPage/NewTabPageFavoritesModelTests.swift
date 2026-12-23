//
//  NewTabPageFavoritesModelTests.swift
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

import AppEnvironment
import FaviconCache
import XCTest
import Combine
import Bookmarks
import CoreData
import Common
@_spi(Testing) import Persistence
@testable import AppTelemetry
@testable import BrowserData
@testable import DuckDuckGo
@_spi(Testing) import PixelKit
import Testing

final class NewTabPageFavoritesModelTests: XCTestCase {
    private let favoriteDataSource = MockNewTabPageFavoriteDataSource()
    private var pixelKitMock: PixelKitMock!

    override func setUp() {
        super.setUp()
        pixelKitMock = PixelKitMock()
    }

    override func tearDown() {
        pixelKitMock = nil
    }

    func testReturnsAllFavoritesWhenCustomizationDisabled() {
        favoriteDataSource.favorites.append(contentsOf: Array(repeating: Favorite.stub(), count: 10))
        let sut = createSUT()

        XCTAssertEqual(sut.allFavorites.count, 10)
    }

    func testFiresPixelsOnFavoriteSelected() {
        let sut = createSUT()

        sut.favoriteSelected(Favorite(id: "", title: "", domain: "", urlObject: URL(string: "https://foo.bar")))

        XCTAssertTrue(pixelKitMock.actualFireCalls.contains { $0.pixel.name == Pixel.Event.favoriteLaunchedNTP.name })
        XCTAssertTrue(pixelKitMock.actualFireCalls.contains { $0.pixel.name == Pixel.Event.favoriteLaunchedNTPDaily.name })
    }

    func testFiresPixelsOnFavoriteSelectedInFocussedState() {
        let sut = createSUT(isFocussedState: true)

        sut.favoriteSelected(Favorite(id: "", title: "", domain: "", urlObject: URL(string: "https://foo.bar")))

        XCTAssertTrue(pixelKitMock.actualFireCalls.contains { $0.pixel.name == Pixel.Event.favoriteLaunchedWebsite.name })
        XCTAssertFalse(pixelKitMock.actualFireCalls.contains { $0.pixel.name == Pixel.Event.favoriteLaunchedNTPDaily.name })
    }

    func testFiresPixelOnFavoriteDeleted() {
        let favorite = Favorite.stub()
        favoriteDataSource.favorites = [favorite]

        let sut = createSUT()

        sut.deleteFavorite(favorite)

        XCTAssertTrue(pixelKitMock.actualFireCalls.contains { $0.pixel.name == Pixel.Event.homeScreenDeleteFavorite.name })
    }

    func testFiresPixelOnFavoriteEdited() {
        let favorite = Favorite.stub()
        favoriteDataSource.favorites = [favorite]

        let sut = createSUT()

        sut.editFavorite(favorite)

        XCTAssertTrue(pixelKitMock.actualFireCalls.contains { $0.pixel.name == Pixel.Event.homeScreenEditFavorite.name })
    }

    func testFiresPixelOnceWhenFavoritesReordered() {
        let sut = createSUT()

        sut.favoritesReordered()

        XCTAssertEqual(pixelKitMock.actualFireCalls.map(\.pixel.name), ["new-tab-page_favorites_reorder"])
        XCTAssertEqual(pixelKitMock.actualFireCalls.last?.frequency, .dailyAndCount)
    }

    private func createSUT(isFocussedState: Bool = false) -> FavoritesViewModel {
        FavoritesViewModel(isFocussedState: isFocussedState,
                           favoriteDataSource: favoriteDataSource,
                           faviconLoader: MockFavoritesFaviconLoading(),
                           faviconsCache: MockFavoritesFaviconCaching(),
                           pixelFiring: pixelKitMock)
    }

    // MARK: - Reordering (regression for m_d_favorites_list_index_not_matching_bookmark)

    // These exercise the real model -> adapter -> view model stack, because the bug only appears
    // when the adapter forwards the model's in-process `localUpdates` back into the originating
    // view model (added in 7.225), making `updateData()` re-enter during `moveFavorites`.

    func testReorderingFavoriteKeepsInMemoryListInSyncWithModel() throws {
        let env = try makeReorderEnvironment()
        defer { try? env.db.tearDown(deleteStores: true) }

        XCTAssertEqual(env.sut.allFavorites.map(\.title), BasicBookmarksStructure.favoriteTitles)

        env.sut.moveFavorites(from: IndexSet(integer: 0), to: 2)

        // The in-memory list must match the persisted order. Before the fix the move was applied
        // twice — once by the re-entrant model update and again by the manual `allFavorites.move(...)`
        // — leaving the in-memory list permanently out of step with Core Data.
        XCTAssertEqual(env.sut.allFavorites.map(\.id), env.adapter.favorites.map(\.id))
        XCTAssertFalse(env.recorder.events.contains(.favoritesListIndexNotMatchingBookmark))
    }

    func testRepeatedReorderingDoesNotFireIndexMismatch() throws {
        let env = try makeReorderEnvironment()
        defer { try? env.db.tearDown(deleteStores: true) }

        env.sut.moveFavorites(from: IndexSet(integer: 0), to: 2)
        env.sut.moveFavorites(from: IndexSet(integer: 0), to: 2)

        XCTAssertFalse(env.recorder.events.contains(.favoritesListIndexNotMatchingBookmark),
                       "Reordering favorites desynced the in-memory list from the model, firing favoritesListIndexNotMatchingBookmark")
    }

    private typealias ReorderEnvironment = (
        sut: FavoritesViewModel,
        adapter: FavoritesListInteractingAdapter,
        db: CoreDataDatabase,
        recorder: BookmarksModelErrorRecorder
    )

    private func makeReorderEnvironment() throws -> ReorderEnvironment {
        let managedObjectModel = try XCTUnwrap(CoreDataDatabase.loadModel(from: Bookmarks.bundle, named: "BookmarksModel"))
        let db = CoreDataDatabase(name: "Test", containerLocation: tempDBDir(), model: managedObjectModel)
        db.loadStore()
        let context = db.makeContext(concurrencyType: .mainQueueConcurrencyType, name: "TestContext")
        BasicBookmarksStructure.populateDB(context: context)

        let recorder = BookmarksModelErrorRecorder()
        let model = FavoritesListViewModel(
            bookmarksDatabase: db,
            errorEvents: .init(mapping: { event, _, _, _ in
                recorder.events.append(event)
            }),
            favoritesDisplayMode: .displayNative(.mobile))
        let adapter = FavoritesListInteractingAdapter(favoritesListInteracting: model, appSettings: AppSettingsMock())
        let sut = FavoritesViewModel(isFocussedState: false,
                                     favoriteDataSource: adapter,
                                     faviconLoader: MockFavoritesFaviconLoading(),
                                     faviconsCache: MockFavoritesFaviconCaching(),
                                     pixelFiring: pixelKitMock)
        // `adapter` retains `model`, keeping the Core Data stack alive for the test's lifetime.
        return (sut, adapter, db, recorder)
    }
}

@Suite("Favorites expansion pixel")
struct NewTabPageFavoritesExpansionPixelTests {

    private let pixelKitMock = PixelKitMock()

    @available(iOS 16, macOS 13, *)
    @Test("Expanding on the page reports it is not autocomplete", .timeLimit(.minutes(1)))
    func expandingOnPageReportsNotAutocomplete() {
        let sut = makeSUT(isFocussedState: false)

        sut.changeExpansion(to: true)

        #expect(sut.expansionState.isExpanded)
        #expect(pixelKitMock.actualFireCalls.map(\.pixel.name) == ["new-tab-page_favorites_expansion_changed"])
        #expect(pixelKitMock.actualFireCalls.first?.frequency == .dailyAndCount)
        #expect(pixelKitMock.actualFireCalls.first?.pixel.parameters == ["expanded": "true", "is_autocomplete": "false"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Collapsing in autocomplete reports autocomplete", .timeLimit(.minutes(1)))
    func collapsingInAutocompleteReportsAutocomplete() {
        let sut = makeSUT(isFocussedState: true)
        sut.expansionState.isExpanded = true

        sut.changeExpansion(to: false)

        #expect(!sut.expansionState.isExpanded)
        #expect(pixelKitMock.actualFireCalls.map(\.pixel.name) == ["new-tab-page_favorites_expansion_changed"])
        #expect(pixelKitMock.actualFireCalls.first?.pixel.parameters == ["expanded": "false", "is_autocomplete": "true"])
    }

    @available(iOS 16, macOS 13, *)
    @Test("Requesting the current state fires nothing", .timeLimit(.minutes(1)), arguments: [false, true])
    func requestingCurrentStateFiresNothing(isExpanded: Bool) {
        let sut = makeSUT(isFocussedState: false)
        sut.expansionState.isExpanded = isExpanded

        sut.changeExpansion(to: isExpanded)

        #expect(pixelKitMock.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Restoring the tab's expansion state fires nothing", .timeLimit(.minutes(1)))
    func restoringExpansionStateFiresNothing() {
        let sut = makeSUT(isFocussedState: false)
        let restoredState = FavoritesExpansionState()
        restoredState.isExpanded = true

        sut.expansionState = restoredState

        #expect(sut.expansionState.isExpanded)
        #expect(pixelKitMock.actualFireCalls.isEmpty)
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("Redesigned page favorites report autocomplete only while the input is focused", .timeLimit(.minutes(1)))
    func redesignedPageFavoritesReportFocusedState() {
        let sut = makeSUT(isFocussedState: false)
        let page = RedesignedNewTabPageViewController(blocks: [], favoritesModel: sut, returnSettings: .makeForTests())

        page.setFocusedPose(NewTabPageFocusedPose(inputOffset: -300, modulesOffset: -280, showsModules: true))
        sut.changeExpansion(to: true)
        page.setFocusedPose(nil)
        sut.changeExpansion(to: false)

        #expect(pixelKitMock.actualFireCalls.map(\.pixel.parameters) == [["expanded": "true", "is_autocomplete": "true"],
                                                                          ["expanded": "false", "is_autocomplete": "false"]])
    }

    @available(iOS 16, macOS 13, *)
    @MainActor
    @Test("A favorite opened from the focused redesigned page fires the website launch pixel", .timeLimit(.minutes(1)))
    func redesignedPageFocusedFavoriteFiresWebsiteLaunch() {
        let sut = makeSUT(isFocussedState: false)
        let page = RedesignedNewTabPageViewController(blocks: [], favoritesModel: sut, returnSettings: .makeForTests())

        page.setFocusedPose(NewTabPageFocusedPose(inputOffset: -300, modulesOffset: -280, showsModules: true))
        sut.favoriteSelected(Favorite(id: "", title: "", domain: "", urlObject: URL(string: "https://foo.bar")))

        #expect(pixelKitMock.actualFireCalls.map(\.pixel.name) == [Pixel.Event.favoriteLaunchedWebsite.name])
    }

    private func makeSUT(isFocussedState: Bool) -> FavoritesViewModel {
        FavoritesViewModel(isFocussedState: isFocussedState,
                           favoriteDataSource: MockNewTabPageFavoriteDataSource(),
                           faviconLoader: MockFavoritesFaviconLoading(),
                           faviconsCache: MockFavoritesFaviconCaching(),
                           pixelFiring: pixelKitMock)
    }
}

@Suite("Favorites expansion persistence")
struct FavoritesExpansionPersistenceTests {

    private let keyValueStore = InMemoryKeyValueStore()

    @available(iOS 16, macOS 13, *)
    @Test("Favorites start collapsed when nothing is stored", .timeLimit(.minutes(1)))
    func startsCollapsedByDefault() {
        let state = FavoritesExpansionState(store: FavoritesExpansionStore(keyValueStore: keyValueStore))

        #expect(!state.isExpanded)
    }

    @available(iOS 16, macOS 13, *)
    @Test("Expanding is written to the store", .timeLimit(.minutes(1)))
    func expandingWritesToStore() {
        let store = FavoritesExpansionStore(keyValueStore: keyValueStore)
        let state = FavoritesExpansionState(store: store)

        state.isExpanded = true

        #expect(store.isExpanded)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A new state restores the stored expansion", .timeLimit(.minutes(1)), arguments: [false, true])
    func newStateRestoresStoredValue(isExpanded: Bool) {
        FavoritesExpansionStore(keyValueStore: keyValueStore).isExpanded = isExpanded

        let restoredState = FavoritesExpansionState(store: FavoritesExpansionStore(keyValueStore: keyValueStore))

        #expect(restoredState.isExpanded == isExpanded)
    }

    @available(iOS 16, macOS 13, *)
    @Test("A state without a store stays in memory", .timeLimit(.minutes(1)))
    func stateWithoutStoreIsInMemoryOnly() {
        let state = FavoritesExpansionState()

        state.isExpanded = true

        #expect(state.isExpanded)
        #expect(!FavoritesExpansionState().isExpanded)
    }
}

private final class BookmarksModelErrorRecorder {
    var events: [BookmarksModelError] = []
}

final class MockNewTabPageFavoriteDataSource: NewTabPageFavoriteDataSource {
    var externalUpdates: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher()
    var favorites: [DuckDuckGo.Favorite] = []

    func moveFavorite(_ favorite: DuckDuckGo.Favorite, fromIndex: Int, toIndex: Int) { }
    func favorite(at index: Int) throws -> DuckDuckGo.Favorite? { nil }
    func removeFavorite(_ favorite: DuckDuckGo.Favorite) { }
    func bookmarkEntity(for favorite: DuckDuckGo.Favorite) -> Bookmarks.BookmarkEntity? {
        createStubBookmark()
    }

    private func createStubBookmark() -> BookmarkEntity {
        let bookmarksDB = MockBookmarksDatabase.make()
        let context = bookmarksDB.makeContext(concurrencyType: .mainQueueConcurrencyType)
        let root = BookmarkUtils.fetchRootFolder(context)!
        return BookmarkEntity.makeBookmark(title: "foo", url: "", parent: root, context: context)
    }
}

private extension Favorite {
    static func stub() -> Favorite {
        Favorite(id: UUID().uuidString, title: "foo", domain: "bar")
    }
}

final class MockFavoritesFaviconLoading: FavoritesFaviconLoading {
    func loadFavicon(for favorite: Favorite, size: CGFloat) async -> Favicon? {
        nil
    }

    func fakeFavicon(for favorite: Favorite, size: CGFloat) -> Favicon {
        Favicon(image: .init(), isUsingBorder: false, isFake: false)
    }

    func existingFavicon(for favorite: Favorite, size: CGFloat) -> Favicon? {
        nil
    }
}

final class MockFavoritesFaviconCaching: FavoritesFaviconCaching {
    func populateFavicon(for domain: String, intoCache: FaviconsCacheType, fromCache: FaviconsCacheType?) {

    }
}
