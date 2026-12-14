//
//  FavoriteClickedTabExtensionTests.swift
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

import Combine
import PixelExperimentKit
import PrivacyConfig
import XCTest

@testable import DuckDuckGo_Privacy_Browser

final class FavoriteClickedTabExtensionTests: XCTestCase {
    private var content: PassthroughSubject<Tab.TabContent, Never>!
    private var metric: FavoriteClickedExperimentMetricMock!
    private var tabExtension: FavoriteClickedTabExtension!

    override func setUp() {
        super.setUp()
        content = PassthroughSubject()
        metric = FavoriteClickedExperimentMetricMock()
        tabExtension = FavoriteClickedTabExtension(contentPublisher: content, metric: metric)
    }

    override func tearDown() {
        content = nil
        metric = nil
        tabExtension = nil
        super.tearDown()
    }

    func testContent_OpenedFromAFavorite_RecordsAFavoriteOpen() {
        content.send(.url(siteURL, source: .bookmark(isFavorite: true)))

        XCTAssertEqual(metric.recordFavoriteOpenedCallCount, 1)
    }

    func testContent_OpenedFromABookmarkOrAnotherSource_RecordsNothing() {
        content.send(.url(siteURL, source: .bookmark(isFavorite: false)))
        content.send(.url(siteURL, source: .userEntered(siteURL.absoluteString)))
        content.send(.newtab)

        XCTAssertEqual(metric.recordFavoriteOpenedCallCount, 0)
    }

    private var siteURL: URL {
        URL(string: "https://www.youtube.com")!
    }
}

final class FavoriteClickedExperimentMetricTests: XCTestCase {
    private struct FiredPixel: Equatable {
        let subfeatureID: SubfeatureID
        let metric: String
        let window: ConversionWindow
        let value: String
    }

    func testRecordFavoriteOpened_FiresFavoriteClickedForEachWindow() {
        var firedPixels: [FiredPixel] = []
        let metric = FavoriteClickedExperimentMetric { subfeatureID, metric, window, value in
            firedPixels.append(FiredPixel(subfeatureID: subfeatureID, metric: metric, window: window, value: value))
        }

        metric.recordFavoriteOpened()

        XCTAssertEqual(firedPixels, [0...0, 1...7, 5...7, 8...14].map(favoriteClickedPixel(window:)))
    }

    private func favoriteClickedPixel(window: ConversionWindow) -> FiredPixel {
        FiredPixel(subfeatureID: MacOSBrowserConfigSubfeature.onboardingFavoritesStepExperiment.rawValue, metric: "favorite_clicked", window: window, value: "1")
    }
}

private final class FavoriteClickedExperimentMetricMock: FavoriteClickedExperimentMetricProtocol {
    private(set) var recordFavoriteOpenedCallCount = 0

    func recordFavoriteOpened() {
        recordFavoriteOpenedCallCount += 1
    }
}
