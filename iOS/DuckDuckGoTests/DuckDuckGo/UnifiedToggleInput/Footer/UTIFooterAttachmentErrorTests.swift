//
//  UTIFooterAttachmentErrorTests.swift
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
@testable import DuckDuckGo

@MainActor
final class UTIFooterAttachmentErrorTests: XCTestCase {

    private var scheduledHides: [(delay: TimeInterval, work: DispatchWorkItem)] = []
    private var isEnabled = true
    private var privacyKind: UTIAttachmentPrivacyKind?
    private var termsDefaults: UserDefaults!
    private var termsSuiteName: String { String(describing: self) + ".terms" }
    private var sut: UTIFooterController!

    override func setUp() {
        super.setUp()
        scheduledHides = []
        isEnabled = true
        privacyKind = nil
        termsDefaults = UserDefaults(suiteName: termsSuiteName)
        termsDefaults.removePersistentDomain(forName: termsSuiteName)
        sut = makeSUT(termsPending: false)
    }

    override func tearDown() {
        termsDefaults.removePersistentDomain(forName: termsSuiteName)
        termsDefaults = nil
        sut = nil
        scheduledHides = []
        super.tearDown()
    }

    private var shown: [UTIFooterItem.ID] { sut.currentMessages.map(\.id) }
    private var shownTitles: [String] { sut.currentMessages.map(\.message.title) }

    func testWhenFlagIsOffThenAttachmentErrorsAreNotShown() {
        isEnabled = false

        sut.attachmentErrors.showTemporary("Can't read")
        sut.attachmentErrors.setPersistent("Too many files")

        XCTAssertTrue(shown.isEmpty)
    }

    func testWhenTemporaryErrorExpiresAfterSixSecondsThenPersistentErrorComesBack() {
        sut.attachmentErrors.setPersistent("Too many files")
        sut.attachmentErrors.showTemporary("Can't read")

        XCTAssertEqual(shownTitles, ["Can't read"])
        XCTAssertEqual(sut.currentMessages.first?.type, .error(.temporary))
        XCTAssertEqual(scheduledHides.map(\.delay), [6])

        scheduledHides.last?.work.perform()

        XCTAssertEqual(shownTitles, ["Too many files"])
        XCTAssertEqual(sut.currentMessages.first?.type, .error(.persistent))
    }

    func testWhenNewerTemporaryErrorShowsThenItReplacesTheOlderAndRestartsTheTimer() {
        sut.attachmentErrors.showTemporary("First")
        sut.attachmentErrors.showTemporary("Second")

        XCTAssertEqual(shownTitles, ["Second"])
        XCTAssertTrue(scheduledHides[0].work.isCancelled)
        XCTAssertFalse(scheduledHides[1].work.isCancelled)
    }

    func testWhenTermsApplyThenTemporaryErrorShowsAsSecondRowAheadOfPrivacyNotice() {
        sut = makeSUT(termsPending: true)
        privacyKind = .image
        sut.refresh()

        sut.attachmentErrors.showTemporary("Can't read")

        XCTAssertEqual(shown, [.termsConsent, .attachmentError])
    }

    func testWhenOnlyPrivacyNoticeAppliesThenTemporaryErrorShowsAboveIt() {
        privacyKind = .image
        sut.refresh()

        sut.attachmentErrors.showTemporary("Can't read")

        XCTAssertEqual(shown, [.attachmentError, .attachmentPrivacy])
    }

    func testWhenTermsApplyThenPersistentErrorReplacesTheTermsCard() {
        sut = makeSUT(termsPending: true)
        sut.refresh()

        sut.attachmentErrors.setPersistent("Too many files")
        sut.footerVisibilityChanged(visible: shown)

        XCTAssertEqual(shown, [.attachmentError])
        XCTAssertTrue(sut.isTermsOfServiceInEffect)
    }

    func testWhenFlagTurnsOffWhileErrorShowsThenErrorClears() {
        sut.attachmentErrors.showTemporary("Can't read")
        XCTAssertEqual(shown, [.attachmentError])

        isEnabled = false
        sut.refreshAttachmentError()

        XCTAssertTrue(shown.isEmpty)
    }

    func testWhenInputPoseResetsThenTemporaryErrorIsDroppedAndPersistentErrorStays() {
        sut.attachmentErrors.setPersistent("Too many files")
        sut.attachmentErrors.showTemporary("Can't read")

        sut.resetForPoseChange()
        sut.refresh()

        XCTAssertEqual(shownTitles, ["Too many files"])
    }

    private func makeSUT(termsPending: Bool) -> UTIFooterController {
        let privacy = UTIFooterAttachmentPrivacyNoticeSource(attachmentKind: { [unowned self] in privacyKind },
                                                              isEnabled: { true },
                                                              displayStore: InMemoryPrivacyNoticeDisplayStore())
        let controller = UTIFooterController(viewModel: nil,
                                             termsOfServiceStore: termsPending ? DuckAiTermsOfServiceStore(keyValueStore: termsDefaults) : nil,
                                             attachmentPrivacyNotice: privacy,
                                             createImagePixelFiring: MockCreateImagePixelFiring(),
                                             isAttachmentErrorEnabled: { [unowned self] in isEnabled },
                                             animator: { $0() },
                                             scheduleVoiceUnavailableHide: { [unowned self] in scheduledHides.append(($0, $1)) })
        return controller
    }
}

private final class InMemoryPrivacyNoticeDisplayStore: UTIAttachmentPrivacyNoticeDisplayStoring {
    var hasShown = false
    func markShown() { hasShown = true }
    func reset() { hasShown = false }
}
