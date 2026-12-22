//
//  UserContentControllerTests.swift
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

import BrowserServicesKitTestsUtils
import Combine
import Common
import Foundation
import PrivacyConfig
import UserScript
import WebKit
import XCTest

@testable import BrowserServicesKit

final class UserContentControllerTests: XCTestCase {

    struct MockScriptSourceProvider {
        var scriptProvider: MockScriptProvider?
    }
    class MockScriptProvider: UserScriptsProvider {
        var userScripts: [UserScript] { [] }
        var essentialProtections: [UserScript] { [] }
        var loadScripts: (() async -> [WKUserScript])?
        func loadWKUserScripts() async -> [WKUserScript] {
            await loadScripts?() ?? []
        }
    }

    final class FixedScriptProvider: MockScriptProvider {
        private let scripts: [UserScript]
        private let essentialScripts: [UserScript]
        private let preparesInReverse: Bool
        init(scripts: [UserScript], essentialScripts: [UserScript] = [], preparesInReverse: Bool = false) {
            self.scripts = scripts
            self.essentialScripts = essentialScripts
            self.preparesInReverse = preparesInReverse
        }
        override var userScripts: [UserScript] { scripts }
        override var essentialProtections: [UserScript] { essentialScripts }
        override func loadWKUserScripts() async -> [WKUserScript] {
            let wkUserScripts = scripts.map { $0.makeWKUserScriptSync() }
            return preparesInReverse ? wkUserScripts.reversed() : wkUserScripts
        }
    }

    struct NewContent: UserContentControllerNewContent {
        let rulesUpdate: ContentBlockerRulesManager.UpdateEvent
        let sourceProvider: MockScriptSourceProvider

        var makeUserScripts: @MainActor (MockScriptSourceProvider) -> MockScriptProvider {
            { sourceProvider in
                sourceProvider.scriptProvider ?? MockScriptProvider()
            }
        }
    }
    let assetsSubject = PassthroughSubject<NewContent, Never>()

    var ucc: UserContentController!
    typealias Assets = (contentRuleLists: [String: WKContentRuleList], userScripts: any UserScriptsProvider, updateEvent: ContentBlockerRulesManager.UpdateEvent)
    var onAssetsInstalled: ((Assets) -> Void)?

    @MainActor
    override func setUp() async throws {
        _=WKUserContentController.swizzleContentRuleListsMethodsOnce
        _=WKUserContentController.swizzleScriptMessageHandlerMethodsOnce
        ucc = UserContentController(assetsPublisher: assetsSubject, privacyConfigurationManager: PrivacyConfigurationManagerMock())
        ucc.delegate = self
    }

    func assetsInstalledExpectation(onAssetsInstalled: ((Assets) -> Void)? = nil) -> XCTestExpectation {
        let e = expectation(description: "assets installed")
        self.onAssetsInstalled = {
            onAssetsInstalled?($0)
            e.fulfill()
        }
        return e
    }

    // MARK: - Tests
    @MainActor
    func testWhenClosedDuringAssetsBuildThenCompletedAssetsAreNotInstalled() async throws {
        let scripts = MockScriptProvider()
        let buildStarted = expectation(description: "build started")
        var finishBuild: CheckedContinuation<[WKUserScript], Never>?
        scripts.loadScripts = {
            await withCheckedContinuation {
                finishBuild = $0
                buildStarted.fulfill()
            }
        }
        let update = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [:], completionTokens: [])
        assetsSubject.send(NewContent(rulesUpdate: update, sourceProvider: .init(scriptProvider: scripts)))
        await fulfillment(of: [buildStarted], timeout: 1)

        let assetsInstalled = expectation(description: "closed controller must not install assets")
        assetsInstalled.isInverted = true
        onAssetsInstalled = { _ in assetsInstalled.fulfill() }
        ucc.cleanUpBeforeClosing()
        finishBuild?.resume(returning: [])
        await fulfillment(of: [assetsInstalled], timeout: 0.1)
        XCTAssertNil(ucc.contentBlockingAssets)
        XCTAssertTrue(ucc.userScripts.isEmpty)
    }

    @MainActor
    func testWhenUserContentControllerInitialisedWithEarlyAccessScriptsThenHandlersAreRegistered() async throws {
        let script1 = MockUserScript(messageNames: ["message1"])
        let script2 = MockUserScript(messageNames: ["message2"])
        ucc = UserContentController(assetsPublisher: assetsSubject, privacyConfigurationManager: PrivacyConfigurationManagerMock(), earlyAccessHandlers: [script1, script2])
        ucc.delegate = self

        XCTAssertTrue(ucc.registeredScriptHandlerNames.contains("message1"))
        XCTAssertTrue(ucc.registeredScriptHandlerNames.contains("message2"))
    }

    @MainActor
    func testWhenReplyHandlerTargetIsDeallocatedThenReplyReturnsAnError() async throws {
        let messageName = UUID().uuidString
        let permanentHandler = PermanentScriptMessageHandler(replyToUnavailableHandlers: true)
        permanentHandler.register(MockReplyUserScript(messageNames: [messageName]), for: messageName)
        XCTAssertNil(permanentHandler.messageHandler(for: messageName))

        var reply: (result: Any?, error: String?)?
        permanentHandler.userContentController(ucc, didReceive: .mock(name: messageName)) { result, error in
            reply = (result, error)
        }

        XCTAssertNil(reply?.result)
        XCTAssertEqual(reply?.error, "Script message handler is unavailable")
    }

    @MainActor
    func testRegisteredReplyHandlerWorksWithAndWithoutUnavailableHandlerReplies() {
        for repliesEnabled in [false, true] {
            let messageName = UUID().uuidString
            let permanentHandler = PermanentScriptMessageHandler(replyToUnavailableHandlers: repliesEnabled)
            let script = MockReplyUserScript(messageNames: [messageName])
            permanentHandler.register(script, for: messageName)
            var replyCount = 0
            permanentHandler.userContentController(ucc, didReceive: .mock(name: messageName)) { result, error in
                replyCount += 1
                XCTAssertNil(result)
                XCTAssertNil(error)
            }
            XCTAssertEqual(replyCount, 1)
            withExtendedLifetime(script) {}
        }
    }

    @MainActor
    func testWhenSubframeUserScriptsAreReducedThenNonEssentialScriptsAreMainFrameOnlyUntilTheReductionIsLifted() async throws {
        let scripts = FixedScriptProvider(scripts: [MockUserScript(messageNames: []), MockUserScript(messageNames: [])])
        let e = assetsInstalledExpectation()
        let update = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [:], completionTokens: [])
        assetsSubject.send(NewContent(rulesUpdate: update, sourceProvider: .init(scriptProvider: scripts)))
        await fulfillment(of: [e], timeout: 1)
        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [false, false])

        ucc.setUserScriptFrameScope(.essentialInSubframes)
        XCTAssertEqual(ucc.userScriptFrameScope, .essentialInSubframes)
        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [true, true])

        ucc.setUserScriptFrameScope(.allFrames)
        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [false, false])
    }

    @MainActor
    func testWhenAssetsArriveWhileSubframeUserScriptsAreReducedThenNewNonEssentialScriptsAreMainFrameOnly() async throws {
        ucc.setUserScriptFrameScope(.essentialInSubframes)
        let scripts = FixedScriptProvider(scripts: [MockUserScript(messageNames: [])])
        let e = assetsInstalledExpectation()
        let update = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [:], completionTokens: [])
        assetsSubject.send(NewContent(rulesUpdate: update, sourceProvider: .init(scriptProvider: scripts)))
        await fulfillment(of: [e], timeout: 1)

        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [true])
    }

    @MainActor
    func testWhenControllerIsCleanedUpThenReducingInstallsNoScripts() async throws {
        let scripts = FixedScriptProvider(scripts: [MockUserScript(messageNames: [])])
        let e = assetsInstalledExpectation()
        let update = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [:], completionTokens: [])
        assetsSubject.send(NewContent(rulesUpdate: update, sourceProvider: .init(scriptProvider: scripts)))
        await fulfillment(of: [e], timeout: 1)

        ucc.cleanUpBeforeClosing()
        ucc.setUserScriptFrameScope(.essentialInSubframes)

        XCTAssertTrue(ucc.userScripts.isEmpty)
    }

    @MainActor
    func testWhenTheReductionChangesThenMessageHandlersAndScriptsAreNotDuplicated() async throws {
        let messageName = "reducedScriptsMessage"
        let scripts = FixedScriptProvider(scripts: [MockUserScript(messageNames: [messageName])])
        let e = assetsInstalledExpectation()
        let update = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [:], completionTokens: [])
        assetsSubject.send(NewContent(rulesUpdate: update, sourceProvider: .init(scriptProvider: scripts)))
        await fulfillment(of: [e], timeout: 1)
        let handlerCount = { self.ucc.registeredScriptHandlerNames.filter { $0 == messageName }.count }
        XCTAssertEqual(handlerCount(), 1)

        ucc.setUserScriptFrameScope(.essentialInSubframes)
        ucc.setUserScriptFrameScope(.allFrames)

        XCTAssertEqual(handlerCount(), 1)
        XCTAssertEqual(ucc.userScripts.count, 1)
    }

    @MainActor
    func testWhenSubframeUserScriptsAreReducedThenEssentialScriptsKeepTheirFrameScope() async throws {
        let essential = MockUserScript(messageNames: [])
        essential.source = "EssentialScript"
        let declaredMainFrameOnly = MockUserScript(messageNames: [])
        declaredMainFrameOnly.source = "DeclaredMainFrameOnlyScript"
        declaredMainFrameOnly.forMainFrameOnly = true
        let nonEssential = MockUserScript(messageNames: [])
        nonEssential.source = "NonEssentialScript"
        let scripts = FixedScriptProvider(scripts: [essential, declaredMainFrameOnly, nonEssential],
                                          essentialScripts: [essential, declaredMainFrameOnly])
        let e = assetsInstalledExpectation()
        let update = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [:], completionTokens: [])
        assetsSubject.send(NewContent(rulesUpdate: update, sourceProvider: .init(scriptProvider: scripts)))
        await fulfillment(of: [e], timeout: 1)

        ucc.setUserScriptFrameScope(.essentialInSubframes)

        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [false, true, true])
        XCTAssertTrue(ucc.userScripts[0].source.contains("EssentialScript"))
        XCTAssertTrue(ucc.userScripts[2].source.contains("NonEssentialScript"))
    }

    @MainActor
    func testWhenPreparedScriptsComeInAnotherOrderThenEachKeepsItsOwnFrameScope() async throws {
        let essential = MockUserScript(messageNames: [])
        essential.source = "EssentialScript"
        let nonEssential = MockUserScript(messageNames: [])
        nonEssential.source = "NonEssentialScript"
        let scripts = FixedScriptProvider(scripts: [essential, nonEssential], essentialScripts: [essential], preparesInReverse: true)
        let e = assetsInstalledExpectation()
        let update = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [:], completionTokens: [])
        assetsSubject.send(NewContent(rulesUpdate: update, sourceProvider: .init(scriptProvider: scripts)))
        await fulfillment(of: [e], timeout: 1)

        ucc.setUserScriptFrameScope(.essentialInSubframes)

        XCTAssertTrue(ucc.userScripts[0].source.contains("NonEssentialScript"))
        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [true, false])
    }

    @MainActor
    func testWhenUserScriptsAreMainFrameOnlyThenEssentialScriptsLeaveSubframesToo() async throws {
        let essential = MockUserScript(messageNames: [])
        let scripts = FixedScriptProvider(scripts: [essential, MockUserScript(messageNames: [])], essentialScripts: [essential])
        let e = assetsInstalledExpectation()
        let update = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [:], completionTokens: [])
        assetsSubject.send(NewContent(rulesUpdate: update, sourceProvider: .init(scriptProvider: scripts)))
        await fulfillment(of: [e], timeout: 1)

        ucc.setUserScriptFrameScope(.mainFrameOnly)
        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [true, true])

        ucc.setUserScriptFrameScope(.essentialInSubframes)
        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [false, true])
    }

    @MainActor
    func testWhenScriptsShareTheirWKUserScriptThenTheyStillFollowTheFrameScope() async throws {
        let essentialSource = SharedWKUserScript(source: "EssentialScript", injectionTime: .atDocumentStart,
                                                 forMainFrameOnly: false, requiresRunInPageContentWorld: true)
        let nonEssentialSource = SharedWKUserScript(source: "NonEssentialScript", injectionTime: .atDocumentStart,
                                                    forMainFrameOnly: false, requiresRunInPageContentWorld: false)
        // Another web view's scripts made the shared `WKUserScript`s first, as with every tab after the first
        _ = SharingUserScript(shared: essentialSource).makeWKUserScriptSync()
        _ = SharingUserScript(shared: nonEssentialSource).makeWKUserScriptSync()
        let essential = SharingUserScript(shared: essentialSource)
        let scripts = FixedScriptProvider(scripts: [essential, SharingUserScript(shared: nonEssentialSource)], essentialScripts: [essential])
        let e = assetsInstalledExpectation()
        let update = ContentBlockerRulesManager.UpdateEvent(rules: [], changes: [:], completionTokens: [])
        assetsSubject.send(NewContent(rulesUpdate: update, sourceProvider: .init(scriptProvider: scripts)))
        await fulfillment(of: [e], timeout: 1)
        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [false, false])

        ucc.setUserScriptFrameScope(.essentialInSubframes)
        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [false, true])
        XCTAssertTrue(ucc.userScripts[1].source.contains("NonEssentialScript"))

        ucc.setUserScriptFrameScope(.mainFrameOnly)
        XCTAssertEqual(ucc.userScripts.map(\.isForMainFrameOnly), [true, true])
    }

    @MainActor
    func testWhenContentBlockingAssetsPublished_contentRuleListsAreInstalled() async throws {
        let rules1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules2 = await ContentBlockingRulesHelper().makeFakeRules(name: "list2")!

        let e = assetsInstalledExpectation {
            XCTAssertEqual($0.contentRuleLists, [rules1.name: rules1.rulesList, rules2.name: rules2.rulesList])
        }
        assetsSubject.send(NewContent(rulesUpdate: .init(rules: [rules1, rules2], changes: [rules1.name: .all, rules2.name: .all], completionTokens: ["1"]), sourceProvider: MockScriptSourceProvider()))

        await fulfillment(of: [e], timeout: 1)
        XCTAssertEqual(ucc.installedContentRuleLists.sorted(by: { $0.identifier < $1.identifier }), [rules1.rulesList, rules2.rulesList])
    }

    @MainActor
    func testWhenLocalContentRuleListInstalled_contentRuleListIsInstalled() async throws {
        let rules1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules2 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules3 = await ContentBlockingRulesHelper().makeFakeRules(name: "list2")!

        // initial publish
        let e = assetsInstalledExpectation()
        assetsSubject.send(NewContent(rulesUpdate: .init(rules: [rules1], changes: [rules1.name: .all], completionTokens: ["1"]), sourceProvider: MockScriptSourceProvider()))
        await fulfillment(of: [e], timeout: 1)

        // install 2 local lists
        ucc.installLocalContentRuleList(rules2.rulesList, identifier: rules2.name)
        ucc.installLocalContentRuleList(rules3.rulesList, identifier: rules3.name)
        XCTAssertEqual(ucc.installedContentRuleLists, [rules1.rulesList, rules2.rulesList, rules3.rulesList])
    }

    @MainActor
    func testWhenLocalContentRuleListWithExistingIdInstalled_contentRuleListIsReplaced() async throws {
        let rules1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules2 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules3 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!

        // initial publish
        let e = assetsInstalledExpectation()
        assetsSubject.send(NewContent(rulesUpdate: .init(rules: [rules1], changes: [rules1.name: .all], completionTokens: ["1"]), sourceProvider: MockScriptSourceProvider()))
        await fulfillment(of: [e], timeout: 1)

        // install 2 local lists with same id
        ucc.installLocalContentRuleList(rules2.rulesList, identifier: rules2.name)
        ucc.installLocalContentRuleList(rules3.rulesList, identifier: rules2.name)
        XCTAssertEqual(ucc.installedContentRuleLists, [rules1.rulesList, rules3.rulesList])
    }

    @MainActor
    func testWhenLocalContentRuleListRemoved_contentRuleListIsRemoved() async throws {
        let rules1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules2 = await ContentBlockingRulesHelper().makeFakeRules(name: "list2")!
        let rules3 = await ContentBlockingRulesHelper().makeFakeRules(name: "list3")!

        // initial publish
        let e = assetsInstalledExpectation { [unowned self] _ in
            // install 2 local lists
            ucc.installLocalContentRuleList(rules2.rulesList, identifier: rules2.name)
            ucc.installLocalContentRuleList(rules3.rulesList, identifier: rules3.name)
        }
        assetsSubject.send(NewContent(rulesUpdate: .init(rules: [rules1], changes: [rules1.name: .all], completionTokens: ["1"]), sourceProvider: MockScriptSourceProvider()))
        await fulfillment(of: [e], timeout: 1)

        ucc.removeLocalContentRuleList(withIdentifier: rules2.name)
        ucc.removeLocalContentRuleList(withIdentifier: rules3.name)

        XCTAssertEqual(ucc.installedContentRuleLists, [rules1.rulesList])
    }

    @MainActor
    func testWhenGlobalContentRuleListDisabled_itIsRemoved() async throws {
        let rules1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules2 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!

        let e = assetsInstalledExpectation { [unowned self] _ in
            // install local rule list during the delegate call
            ucc.installLocalContentRuleList(rules2.rulesList, identifier: rules2.rulesList.identifier)
            // disable global content rule list
            try! ucc.disableGlobalContentRuleList(withIdentifier: "list1")
        }
        assetsSubject.send(NewContent(rulesUpdate: .init(rules: [rules1, rules2], changes: [rules1.name: .all], completionTokens: ["1"]), sourceProvider: MockScriptSourceProvider()))

        await fulfillment(of: [e], timeout: 1)
        XCTAssertEqual(ucc.installedContentRuleLists, [rules2.rulesList])
    }

    @MainActor
    func testWhenGlobalContentRuleListEnabled_itIsAdded() async throws {
        let rules1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules2 = await ContentBlockingRulesHelper().makeFakeRules(name: "list2")!

        let e = assetsInstalledExpectation { [unowned self] _ in
            // disable global content rule lists
            try! ucc.disableGlobalContentRuleList(withIdentifier: "list2")
        }
        assetsSubject.send(NewContent(rulesUpdate: .init(rules: [rules1, rules2], changes: [rules1.name: .all, rules2.name: .all], completionTokens: ["1"]), sourceProvider: MockScriptSourceProvider()))

        await fulfillment(of: [e], timeout: 1)

        // re-enable global content rule list
        try ucc.enableGlobalContentRuleList(withIdentifier: "list2")
        XCTAssertEqual(ucc.installedContentRuleLists, [rules1.rulesList, rules2.rulesList])
    }

    @MainActor
    func testWhenContentBlockingAssetsUpdated_allContentRuleListsAreReistalled() async throws {
        let rules1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules2 = await ContentBlockingRulesHelper().makeFakeRules(name: "list2")!
        let rules3 = await ContentBlockingRulesHelper().makeFakeRules(name: "list3")!
        let rules4 = await ContentBlockingRulesHelper().makeFakeRules(name: "list4")!

        // initial publish
        let e = assetsInstalledExpectation { [unowned self] _ in
            ucc.installLocalContentRuleList(rules3.rulesList, identifier: rules3.name)
        }
        assetsSubject.send(NewContent(rulesUpdate: .init(rules: [rules1, rules2], changes: [rules1.name: .all], completionTokens: ["1"]), sourceProvider: MockScriptSourceProvider()))
        await fulfillment(of: [e], timeout: 1)
        ucc.installLocalContentRuleList(rules4.rulesList, identifier: rules4.name)

        XCTAssertEqual(ucc.installedContentRuleLists.sorted(by: { $0.identifier < $1.identifier }), [rules1.rulesList, rules2.rulesList, rules3.rulesList, rules4.rulesList])

        let rules1_1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list1")!
        let rules2_1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list2_1")!
        let rules3_1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list3")!
        let rules4_1 = await ContentBlockingRulesHelper().makeFakeRules(name: "list4_1")!

        let e2 = assetsInstalledExpectation { [unowned self] _ in
            ucc.installLocalContentRuleList(rules3_1.rulesList, identifier: rules3_1.name)
        }
        assetsSubject.send(NewContent(rulesUpdate: .init(rules: [rules1_1, rules2_1], changes: [rules1_1.name: .all], completionTokens: ["1"]), sourceProvider: MockScriptSourceProvider()))
        await fulfillment(of: [e2], timeout: 1)
        ucc.installLocalContentRuleList(rules4_1.rulesList, identifier: rules4_1.name)

        XCTAssertEqual(ucc.installedContentRuleLists.sorted(by: { $0.identifier < $1.identifier }), [rules1_1.rulesList, rules2_1.rulesList, rules3_1.rulesList, rules4_1.rulesList])
    }

}

extension WKUserContentController {

    private static let contentRuleListsKey = UnsafeRawPointer(bitPattern: "contentRuleListsKey".hashValue)!
    var installedContentRuleLists: [WKContentRuleList] {
        get {
            objc_getAssociatedObject(self, Self.contentRuleListsKey) as? [WKContentRuleList] ?? []
        }
        set {
            objc_setAssociatedObject(self, Self.contentRuleListsKey, newValue, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    static var swizzleContentRuleListsMethodsOnce: Void = {
        let originalAddMethod = class_getInstanceMethod(WKUserContentController.self, NSSelectorFromString("addContentRuleList:"))!
        let swizzledAddMethod = class_getInstanceMethod(WKUserContentController.self, #selector(swizzled_addContentRuleList))!
        method_exchangeImplementations(originalAddMethod, swizzledAddMethod)

        let originalRemoveMethod = class_getInstanceMethod(WKUserContentController.self, NSSelectorFromString("removeContentRuleList:"))!
        let swizzledRemoveMethod = class_getInstanceMethod(WKUserContentController.self, #selector(swizzled_removeContentRuleList))!
        method_exchangeImplementations(originalRemoveMethod, swizzledRemoveMethod)

        let originalRemoveAllMethod = class_getInstanceMethod(WKUserContentController.self, #selector(removeAllContentRuleLists))!
        let swizzledRemoveAllMethod = class_getInstanceMethod(WKUserContentController.self, #selector(swizzled_removeAllContentRuleLists))!
        method_exchangeImplementations(originalRemoveAllMethod, swizzledRemoveAllMethod)
    }()

    @objc dynamic private func swizzled_addContentRuleList(_ contentRuleList: WKContentRuleList) {
        installedContentRuleLists.append(contentRuleList)
        self.swizzled_addContentRuleList(contentRuleList) // call the original
    }

    @objc dynamic private func swizzled_removeContentRuleList(_ contentRuleList: WKContentRuleList) {
        installedContentRuleLists.remove(at: installedContentRuleLists.firstIndex(of: contentRuleList)!)
        self.swizzled_removeContentRuleList(contentRuleList) // call the original
    }

    @objc dynamic private func swizzled_removeAllContentRuleLists() {
        installedContentRuleLists.removeAll()
        self.swizzled_removeAllContentRuleLists() // call the original
    }
}

extension WKUserContentController {
    private static let scriptHandlersKey = UnsafeRawPointer(bitPattern: "scriptHandlersKey".hashValue)!

    private static var installedScriptHandlers: [(WKScriptMessageHandler, WKContentWorld, String)] {
        get {
            objc_getAssociatedObject(self, scriptHandlersKey) as? [(WKScriptMessageHandler, WKContentWorld, String)] ?? []
        }
        set {
            objc_setAssociatedObject(self, scriptHandlersKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }

    static let swizzleScriptMessageHandlerMethodsOnce: Void = {
        let originalAddMethod = class_getInstanceMethod(WKUserContentController.self, #selector(WKUserContentController.add(_:contentWorld:name:)))!
        let swizzledAddMethod = class_getInstanceMethod(WKUserContentController.self, #selector(swizzled_add(_:contentWorld:name:)))!
        method_exchangeImplementations(originalAddMethod, swizzledAddMethod)
    }()

    @objc dynamic private func swizzled_add(_ scriptMessageHandler: WKScriptMessageHandler, contentWorld: WKContentWorld, name: String) {
        Self.installedScriptHandlers.append((scriptMessageHandler, contentWorld, name))
        swizzled_add(scriptMessageHandler, contentWorld: contentWorld, name: name) // calling the original method
    }

    var registeredScriptHandlerNames: [String] {
        return Self.installedScriptHandlers.map { $0.2 }
    }
}

extension UserContentControllerTests: UserContentControllerDelegate {
    func userContentController(_ userContentController: UserContentController, didInstallContentRuleLists contentRuleLists: [String: WKContentRuleList], userScripts: any UserScriptsProvider, updateEvent: ContentBlockerRulesManager.UpdateEvent) {
        onAssetsInstalled?((contentRuleLists, userScripts, updateEvent))
    }
}

class PrivacyConfigurationManagerMock: PrivacyConfigurationManaging {
    var userUnprotectedDomainsPublisher: AnyPublisher<Void, Never> {
        Empty(completeImmediately: false).eraseToAnyPublisher()
    }

    var currentConfig: Data = .init()
    var updatesSubject = PassthroughSubject<Void, Never>()
    let updatesPublisher: AnyPublisher<Void, Never>
    var privacyConfig: PrivacyConfiguration = PrivacyConfigurationMock()
    let internalUserDecider: InternalUserDecider = MockInternalUserDecider()
    func reload(etag: String?, data: Data?) -> PrivacyConfigurationManager.ReloadResult {
        .downloaded
    }

    init() {
        updatesPublisher = updatesSubject.eraseToAnyPublisher()
    }
}

class PrivacyConfigurationMock: PrivacyConfiguration {
    func isSubfeatureEnabled(_ subfeature: any PrivacySubfeature, versionProvider: AppVersionProvider, randomizer: (Range<Double>) -> Double, defaultValue: Bool) -> Bool {
        true
    }

    func isEnabled(featureKey: PrivacyFeature, versionProvider: AppVersionProvider, defaultValue: Bool = false) -> Bool {
        true
    }

    func stateFor(featureKey: PrivacyFeature, versionProvider: AppVersionProvider) -> PrivacyConfigurationFeatureState {
        return .enabled
    }

    func stateFor(_ subfeature: any PrivacySubfeature, versionProvider: AppVersionProvider, randomizer: (Range<Double>) -> Double) -> PrivacyConfigurationFeatureState {
        return .enabled
    }

    func stateFor(subfeatureID: SubfeatureID, parentFeatureID: ParentFeatureID, versionProvider: AppVersionProvider, randomizer: (Range<Double>) -> Double) -> PrivacyConfigurationFeatureState {
        return .enabled
    }

    func cohorts(for subfeature: any PrivacySubfeature) -> [PrivacyConfigurationData.Cohort]? {
        return nil
    }

    func cohorts(subfeatureID: SubfeatureID, parentFeatureID: ParentFeatureID) -> [PrivacyConfigurationData.Cohort]? {
        return nil
    }

    func settings(for subfeature: any PrivacySubfeature) -> PrivacyConfigurationData.PrivacyFeature.SubfeatureSettings? {
        return nil
    }

    func allSubfeatureSettings(for feature: PrivacyFeature) -> [SubfeatureID: PrivacyConfigurationData.PrivacyFeature.SubfeatureSettings] {
        [:]
    }

    var identifier: String = "abcd"
    var version: String? = "123456789"
    var userUnprotectedDomains: [String] = []
    var tempUnprotectedDomains: [String] = []
    var trackerAllowlist: PrivacyConfigurationData.TrackerAllowlist = .init(json: ["state": "disabled"])!
    func exceptionsList(forFeature featureKey: PrivacyFeature) -> [String] { [] }
    func isFeature(_ feature: PrivacyFeature, enabledForDomain: String?) -> Bool { true }
    func isProtected(domain: String?) -> Bool { false }
    func isUserUnprotected(domain: String?) -> Bool { false }
    func isTempUnprotected(domain: String?) -> Bool { false }
    func isInExceptionList(domain: String?, forFeature featureKey: PrivacyFeature) -> Bool { false }
    func settings(for feature: PrivacyFeature) -> PrivacyConfigurationData.PrivacyFeature.FeatureSettings { .init() }
    func userEnabledProtection(forDomain: String) {}
    func userDisabledProtection(forDomain: String) {}
}

class MockUserScript: NSObject, UserScript {
    var source: String = "MockUserScript"
    var injectionTime: WKUserScriptInjectionTime = .atDocumentEnd
    var forMainFrameOnly: Bool = false
    var messageNames: [String]

    init(messageNames: [String]) {
        self.messageNames = messageNames
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
    }
}

final class MockReplyUserScript: MockUserScript, WKScriptMessageHandlerWithReply {

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        replyHandler(nil, nil)
    }
}

/// A script whose `WKUserScript` is shared by every instance made from the same source, as the Content Scope Scripts are.
private final class SharingUserScript: NSObject, UserScript {
    private let shared: SharedWKUserScript

    init(shared: SharedWKUserScript) {
        self.shared = shared
    }

    var source: String { shared.source }
    let injectionTime: WKUserScriptInjectionTime = .atDocumentStart
    let forMainFrameOnly = false
    let messageNames: [String] = []
    var sharesWKUserScript: Bool { true }

    func makeWKUserScript() async -> WKUserScriptBox {
        await shared.makeWKUserScript()
    }

    @MainActor
    func makeWKUserScriptSync() -> WKUserScript {
        shared.makeWKUserScriptSync()
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {}
}
