//
//  DownloadsUITests.swift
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

import XCTest
import UITestingSupport

final class DownloadsUITests: UITestCase {

    private let timeout = UITestTimeouts.navigation

    override var additionalLaunchProfile: [String: Any] {
        ["debug.disableAnimations": true]
    }

    func testWhenDownloadIsInProgressThenItShowsProgressAndCanBeCancelled() throws {
        let site = try localWebsite()
        var filename = ""

        XCTContext.runActivity(named: "Start a slow download") { _ in
            filename = site.startDownload(.slowFile, in: app)
            saveToDownloads()
        }

        XCTContext.runActivity(named: "The list shows the download in progress") { _ in
            openDownloads()
            XCTAssertTrue(app.staticTexts[filename].waitForExistence(timeout: timeout))
            let progress = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Downloading")).firstMatch
            XCTAssertTrue(progress.waitForExistence(timeout: timeout), "The ongoing download shows no progress.")
        }

        XCTContext.runActivity(named: "Cancel the download") { _ in
            app.cells.containing(.staticText, identifier: filename).buttons["Cancel"].tapWhenHittable(in: app)
            let alert = app.alerts["Cancel download?"]
            XCTAssertTrue(alert.waitForExistence(timeout: timeout))
            alert.buttons["Yes"].tap()
            XCTAssertTrue(app.staticTexts[filename].waitForNonExistence(timeout: timeout),
                          "The cancelled download is still listed.")
        }
    }

    func testWhenDownloadCompletesThenItCanBeSharedPreviewedAndDeleted() throws {
        let site = try localWebsite()
        var filename = ""

        XCTContext.runActivity(named: "Download a PDF") { _ in
            filename = site.startDownload(.pdf, in: app)
            saveToDownloads()
            openDownloads()
            XCTAssertTrue(app.staticTexts[filename].waitForExistence(timeout: timeout))
        }
        let row = app.cells.containing(.staticText, identifier: filename).firstMatch

        XCTContext.runActivity(named: "Share the file") { _ in
            row.buttons["Share"].tapWhenHittable(in: app)
            let shareTarget = app.otherElements["ActivityListView"].cells["shareCell"].firstMatch
            XCTAssertTrue(shareTarget.waitForExistence(timeout: timeout), "The share sheet did not open.")
            app.navigationBars["Downloads"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(shareTarget.waitForNonExistence(timeout: timeout), "The share sheet did not close.")
        }

        XCTContext.runActivity(named: "Preview the file") { _ in
            app.staticTexts[filename].tapWhenHittable(in: app)
            let preview = app.otherElements["QLPreviewControllerView"]
            XCTAssertTrue(preview.waitForExistence(timeout: timeout), "The PDF preview did not open.")
            app.buttons["Done"].firstMatch.tapWhenHittable(in: app)
            XCTAssertTrue(preview.waitForNonExistence(timeout: timeout))
        }

        XCTContext.runActivity(named: "Delete the file") { _ in
            app.staticTexts[filename].swipeLeft()
            app.buttons["Delete"].tapWhenHittable(in: app)
            XCTAssertTrue(app.staticTexts[filename].waitForNonExistence(timeout: timeout),
                          "The deleted file is still listed.")
        }
    }

    func testWhenARFileIsOpenedThenItIsPreviewedInQuickLook() throws {
        let site = try localWebsite()

        site.startDownload(.usdz, in: app)

        let preview = app.otherElements["QLPreviewControllerView"]
        XCTAssertTrue(preview.waitForExistence(timeout: timeout), "The AR file was not previewed.")
    }

    func testWhenSingleEventCalendarFileIsOpenedThenNewEventEditorAppears() throws {
        try openPreviewFixture(.calendarSingle)

        XCTAssertTrue(app.navigationBars["New Event"].waitForExistence(timeout: 10), "The New Event editor did not open.")
        XCTAssertFalse(app.staticTexts["Multiple events aren't supported. Try opening the downloaded file instead."].exists)
        XCTAssertFalse(app.staticTexts["This file can't be processed. Try opening the downloaded file instead."].exists)
    }

    func testWhenMultipleEventCalendarFileIsOpenedThenQuickLookAppears() throws {
        try openPreviewFixture(.calendarMultiple)

        assertCalendarQuickLookFallback()
    }

    func testWhenMalformedCalendarFileIsOpenedThenParseFailureAppearsWithoutQuickLook() throws {
        try openPreviewFixture(.calendarMalformed)

        let message = app.staticTexts["This file can't be processed. Try opening the downloaded file instead."]
        XCTAssertTrue(message.waitForExistence(timeout: 15), "The calendar parse-failure message did not appear.")
        XCTAssertFalse(quickLookDoneButton.exists)
    }

    func testWhenCalendarFileHasUnrecognizedTimezoneThenQuickLookAppears() throws {
        try openPreviewFixture(.calendarUnrecognizedTimezone)

        assertCalendarQuickLookFallback()
    }

    func testWhenSingleContactVCardIsOpenedThenAddToContactsCardAppears() {
        openPreviewFixture("contact-full.vcf")

        let cancel = app.buttons["contactPreviewCancelButton"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "The Add to Contacts card did not open.")
        XCTAssertFalse(app.staticTexts["Unable to add contact. Try opening the contact file from Downloads instead."].exists)
    }

    func testWhenMultipleContactVCardIsOpenedThenAddToContactsCardAppearsWithoutQuickLook() {
        openPreviewFixture("contact-multiple.vcf")

        let cancel = app.buttons["contactPreviewCancelButton"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "The Add to Contacts card did not open.")
        XCTAssertFalse(quickLookDoneButton.exists)
    }

    func testWhenMalformedVCardIsOpenedThenParseFailureAppearsWithoutQuickLook() {
        openPreviewFixture("contact-malformed.vcf")

        let message = app.staticTexts["Unable to add contact. Try opening the contact file from Downloads instead."]
        XCTAssertTrue(message.waitForExistence(timeout: 15), "The contact parse-failure message did not appear.")
        XCTAssertFalse(quickLookDoneButton.exists)
    }

    private var quickLookDoneButton: XCUIElement {
        app.buttons["QLOverlayDoneButtonAccessibilityIdentifier"]
    }

    private func assertCalendarQuickLookFallback(file: StaticString = #filePath, line: UInt = #line) {
        // The local request starts before the browser finishes loading and presents the preview.
        let preview = app.otherElements["QLPreviewControllerView"]
        guard preview.waitForExistence(timeout: timeout) else {
            XCTFail("The calendar preview did not appear.", file: file, line: line)
            return
        }
        XCTAssertTrue(quickLookDoneButton.waitForExistence(timeout: 10),
                      "Quick Look did not show its Done button.", file: file, line: line)
    }

    private func openPreviewFixture(_ filename: String, file: StaticString = #filePath, line: UInt = #line) {
        app.dismissAddressBarEditing(file: file, line: line)
        app.enterSearchText("https://privacy-test-pages.site/features/download/\(filename)\r", file: file, line: line)
    }

    private func openPreviewFixture(_ fixture: LocalUITestWebsite.Download,
                                    file: StaticString = #filePath,
                                    line: UInt = #line) throws {
        app.dismissAddressBarEditing(file: file, line: line)
        let site = try localWebsite()
        site.startDownload(fixture, in: app, file: file, line: line)
    }

    private func saveToDownloads() {
        let save = app.buttons["Save to Downloads"]
        XCTAssertTrue(save.waitForExistence(timeout: timeout), "The Save to Downloads prompt did not appear.")
        save.tap()
    }

    private func openDownloads() {
        app.dismissAddressBarEditing()
        app.buttons["Browser.Toolbar.Button.Menu"].tapWhenHittable(in: app)
        let menu = app.descendants(matching: .any)["Browser.Menu.List"]
        let downloads = app.buttons["Browser.Menu.Downloads"]
        menu.swipeUpToReveal(downloads, timeout: timeout)
        downloads.tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: timeout))
    }
}
