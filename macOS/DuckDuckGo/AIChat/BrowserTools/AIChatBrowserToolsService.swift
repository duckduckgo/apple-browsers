//
//  AIChatBrowserToolsService.swift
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
import ConcurrencyExtensions
import DataBrokerProtection_macOS
import FeatureFlags_macOS
import Foundation
import History
import PixelKit
import PrivacyConfig
import WebKit

/// Owns the tool catalog, invocation and permissions shared by all chat surfaces.
@MainActor
final class AIChatBrowserToolsService {

    let catalog: BrowserToolCatalog
    let invoker: BrowserToolInvoker
    let permissions: BrowserToolPermissionStoring
    let clientToolPermissions: ClientToolPermissionCoordinator
    let permissionPrompts: BrowserToolPermissionPromptPresenter

    private let configuration: AIChatBrowserToolsConfiguration
    private let windowControllersManager: WindowControllersManagerProtocol
    private let pushers = NSHashTable<AnyObject>.weakObjects()
    private var lastClientToolsConfiguration: ClientToolsConfiguration?
    private let skillStore: (any AIChatSkillProviding)?
    private var lastIsSkillsEnabled: Bool
    private var skillChanges: AnyCancellable?
    let scheduledTasks: ScheduledTasksService
    private var scheduledTaskChanges: AnyCancellable?
    private var featureFlagChanges: AnyCancellable?
    private var fireBurns: AnyCancellable?

    /// Whether browser tools are enabled by the parent feature flag.
    var isEnabled: Bool { configuration.isEnabled }

    /// - Parameters:
    ///   - skillStore: the skills Duck.ai can list and load. Nil turns skills off whatever the flag says.
    ///   - tools: overridable so tests can register their own catalog.
    init(featureFlagger: FeatureFlagger,
         windowControllersManager: WindowControllersManagerProtocol,
         historyCoordinator: HistoryCoordinating,
         bookmarkManager: BookmarkManager,
         permissionManager: PermissionManagerProtocol,
         skillStore: (any AIChatSkillProviding)? = nil,
         scheduledTasks: ScheduledTasksService? = nil,
         tools: [any BrowserTool]? = nil) {
        let scheduledTasks = scheduledTasks ?? ScheduledTasksService()
        self.scheduledTasks = scheduledTasks
        let tools = tools ?? Self.defaultTools(windowControllersManager: windowControllersManager,
                                               historyCoordinator: historyCoordinator,
                                               bookmarkManager: bookmarkManager,
                                               skillStore: skillStore,
                                               scheduledTasks: scheduledTasks)
        let configuration = AIChatBrowserToolsConfiguration(featureFlagger: featureFlagger,
                                                            askToolNames: Set(tools.filter { $0.permissionMode == .ask }.map(\.name)),
                                                            hasSkillStore: skillStore != nil)
        let catalog = BrowserToolCatalog(tools: tools, configuration: configuration,
                                         capabilities: ClientToolCapability.browserTools + [.loadUserSkill, .scheduleTask])
        let permissions = BrowserToolSitePermissions(permissionManager: permissionManager)
        let clientToolPermissions = ClientToolPermissionCoordinator(permissions: permissions)
        let instrumentation = BrowserToolsPixelInstrumentation(pixelFiring: PixelKit.shared)
        clientToolPermissions.instrumentation = instrumentation
        self.configuration = configuration
        self.windowControllersManager = windowControllersManager
        self.catalog = catalog
        self.permissions = permissions
        self.clientToolPermissions = clientToolPermissions
        self.permissionPrompts = BrowserToolPermissionPromptPresenter(windowControllersManager: windowControllersManager) { prompt, decision, prompter in
            clientToolPermissions.respond(to: prompt, decision: decision, from: prompter)
        }
        let invoker = BrowserToolInvoker(catalog: catalog, clientToolPermissions: clientToolPermissions)
        invoker.instrumentation = instrumentation
        self.invoker = invoker
        self.lastClientToolsConfiguration = catalog.clientToolsConfiguration
        self.skillStore = skillStore
        self.lastIsSkillsEnabled = configuration.isSkillsEnabled
        self.skillChanges = skillStore?.skillsDidChange.sink { [weak self] in
            MainActor.assumeMainThread {
                guard let self, self.isSkillsEnabled else { return }
                self.pushSkillsListChanged()
            }
        }
        self.scheduledTaskChanges = scheduledTasks.didChange.sink { [weak self] in
            Task { @MainActor in await self?.pushScheduledTasksChanged() }
        }
        self.featureFlagChanges = featureFlagger.updatesPublisher.sink { [weak self] in
            Task { @MainActor in
                self?.pushClientToolsChangedIfNeeded()
                self?.pushSkillsListChangedIfFlagChanged()
            }
        }
    }

    /// `requestAccess` grants last for a chat until quit; the Fire Button clears them too.
    func revokeChatGrants(whenBurning burns: AnyPublisher<Fire.BurningData?, Never>) {
        fireBurns = burns.compactMap { $0 }.sink { [weak self] _ in
            Task { @MainActor in self?.clientToolPermissions.revokeChatGrants() }
        }
    }

    /// Registration order determines the order of the advertised capabilities.
    private static func defaultTools(windowControllersManager: WindowControllersManagerProtocol,
                                     historyCoordinator: HistoryCoordinating,
                                     bookmarkManager: BookmarkManager,
                                     skillStore: (any AIChatSkillProviding)?,
                                     scheduledTasks: ScheduledTasksService) -> [any BrowserTool] {
        let reader = BrowserToolPageContentReader(windowControllersManager: windowControllersManager)
        let browserActions: [any BrowserTool] = [
            ListOpenTabsBrowserTool(windowControllersManager: windowControllersManager),
            SwitchToTabBrowserTool(windowControllersManager: windowControllersManager),
            SearchHistoryBrowserTool(historyCoordinator: historyCoordinator),
            ReadTabContentBrowserTool(windowControllersManager: windowControllersManager, reader: reader),
            FindInPageBrowserTool(windowControllersManager: windowControllersManager, reader: reader),
            HighlightInPageBrowserTool(windowControllersManager: windowControllersManager, highlighter: WebViewPageHighlighter()),
            PinTabBrowserTool(windowControllersManager: windowControllersManager),
            OpenTabBrowserTool(windowControllersManager: windowControllersManager),
            CloseTabsBrowserTool(windowControllersManager: windowControllersManager),
            BookmarkTabBrowserTool(windowControllersManager: windowControllersManager, bookmarkManager: bookmarkManager),
            SearchDownloadsBrowserTool(),
            SearchBookmarksBrowserTool(bookmarkManager: bookmarkManager),
            ScheduleTaskBrowserTool(service: scheduledTasks)
        ]
        return browserActions + (skillStore.map { [LoadUserSkillBrowserTool(store: $0)] } ?? [])
    }

    /// Advertised to Duck.ai in `getAIChatNativeConfigValues`. Nil when no tool is enabled.
    var clientToolsConfiguration: ClientToolsConfiguration? {
        catalog.clientToolsConfiguration
    }

    /// Whether Duck.ai may list and load skills: the flag is on and there is a store. Callers still check Fire and the page.
    var isSkillsEnabled: Bool {
        configuration.isSkillsEnabled
    }

    /// The `skills/list` reply. Empty when skills are off or in Fire.
    func skillsList(isFireWindow: Bool) -> AIChatSkillsListResponse {
        guard let skillStore, isSkillsEnabled, !isFireWindow else { return .empty }
        return AIChatSkillsListResponse(publishing: skillStore.skills)
    }

    /// The `userSkills/list` reply. Empty when skills are off or in Fire.
    func userSkillsList(isFireWindow: Bool) -> AIChatUserSkillsListResponse {
        guard let skillStore, isSkillsEnabled, !isFireWindow else { return .empty }
        return AIChatUserSkillsListResponse(publishing: skillStore.skills)
    }

    // MARK: - Scheduled tasks

    /// The `scheduledTasks/list` reply. Empty when the flag is off or in Fire.
    func scheduledTasksList(isFireWindow: Bool) async -> ScheduledTasksWirePayload {
        guard isScheduledTasksAvailable, !isFireWindow else { return ScheduledTasksWirePayload(tasks: []) }
        return ScheduledTasksWirePayload(tasks: await scheduledTasks.list())
    }

    /// The `scheduledTasks/update` reply: the list after the action, or nil when the request is malformed.
    func scheduledTasksUpdate(params: Any, isFireWindow: Bool) async -> ScheduledTasksWirePayload? {
        guard isScheduledTasksAvailable, !isFireWindow,
              let params = params as? [String: Any],
              let taskId = params["taskId"] as? String,
              let action = (params["action"] as? String).flatMap(ScheduledTaskAction.init(rawValue:)),
              let tasks = await scheduledTasks.update(taskId: taskId, action: action) else { return nil }
        return ScheduledTasksWirePayload(tasks: tasks)
    }

    /// The `scheduledTasks/create` reply: the list with the new prompt job, or nil when the request is malformed.
    func scheduledTasksCreate(params: Any, isFireWindow: Bool) async -> ScheduledTasksWirePayload? {
        guard isScheduledTasksAvailable, !isFireWindow,
              let params = params as? [String: Any],
              let title = params["title"] as? String,
              let prompt = params["prompt"] as? String,
              let interval = params["intervalMinutes"] as? Int ?? (params["intervalMinutes"] as? Double).map(Int.init),
              let tasks = await scheduledTasks.create(title: title, prompt: prompt, intervalMinutes: interval) else { return nil }
        return ScheduledTasksWirePayload(tasks: tasks)
    }

    /// The `scheduledTasks/recordRun` reply: the list after recording the run, or nil when the request is malformed.
    func scheduledTasksRecordRun(params: Any, isFireWindow: Bool) async -> ScheduledTasksWirePayload? {
        guard isScheduledTasksAvailable, !isFireWindow,
              let params = params as? [String: Any],
              let taskId = params["taskId"] as? String,
              let chatId = params["chatId"] as? String,
              let tasks = await scheduledTasks.recordRun(taskId: taskId, chatId: chatId) else { return nil }
        return ScheduledTasksWirePayload(tasks: tasks)
    }

    private var isScheduledTasksAvailable: Bool {
        configuration.isToolEnabled(named: ClientToolCapability.scheduleTask.name)
    }

    private func pushScheduledTasksChanged() async {
        guard isScheduledTasksAvailable else { return }
        let payload = ScheduledTasksWirePayload(tasks: await scheduledTasks.list())
        for pusher in livePushers {
            pusher.pushScheduledTasksChanged(payload)
        }
    }

    // MARK: - Pushes

    /// Live chats that can receive native→FE pushes. Held weakly; a chat unregisters by going away.
    func register(_ pusher: AIChatBrowserToolsPushing) {
        pushers.add(pusher)
    }

    /// Tells the chats owned by `ownerTabID` that their tab navigated. Metadata only; the FE decides
    /// whether to re-read the page.
    func notifyTabChanged(ownerTabID: TabIdentifier, url: URL) {
        guard isEnabled else { return }
        let data = AIChatTabChangedData(tabId: ownerTabID,
                                        url: url.absoluteString,
                                        isAttachable: !AIChatTabMetadata.shouldExcludeFromTabPicker(url))
        for pusher in livePushers where AIChatTabPickerSource.ownerTabID(for: pusher.pushTargetWebView, in: windowControllersManager) == ownerTabID {
            pusher.pushTabChanged(data)
        }
    }

    private func pushClientToolsChangedIfNeeded() {
        let configuration = clientToolsConfiguration
        guard configuration != lastClientToolsConfiguration else { return }
        lastClientToolsConfiguration = configuration
        let data = ClientToolsChangedData(clientTools: configuration)
        for pusher in livePushers {
            pusher.pushClientToolsChanged(data)
        }
    }

    /// Turning the flag on or off changes both lists, so Duck.ai asks for them again.
    private func pushSkillsListChangedIfFlagChanged() {
        let isSkillsEnabled = isSkillsEnabled
        guard isSkillsEnabled != lastIsSkillsEnabled else { return }
        lastIsSkillsEnabled = isSkillsEnabled
        pushSkillsListChanged()
    }

    private func pushSkillsListChanged() {
        for pusher in livePushers {
            pusher.pushSkillsListChanged()
        }
    }

    private var livePushers: [AIChatBrowserToolsPushing] {
        pushers.allObjects.compactMap { $0 as? AIChatBrowserToolsPushing }
    }
}

/// A chat surface that native can push browser-tools events to.
@MainActor
protocol AIChatBrowserToolsPushing: AnyObject {

    /// The web view showing the chat; resolves which owner tab the surface belongs to.
    var pushTargetWebView: WKWebView? { get }

    func pushClientToolsChanged(_ data: ClientToolsChangedData)
    func pushTabChanged(_ data: AIChatTabChangedData)

    /// Tells Duck.ai to request `skills/list` and `userSkills/list` again.
    func pushSkillsListChanged()

    func pushScheduledTasksChanged(_ payload: ScheduledTasksWirePayload)
}

extension AIChatBrowserToolsPushing {
    func pushScheduledTasksChanged(_ payload: ScheduledTasksWirePayload) {}
}

/// Maps browser-tools sub-features onto macOS feature flags. A tool's `name` is its sub-feature's
/// raw value, so adding a sub-feature is a compile error here until it is mapped.
@MainActor
final class AIChatBrowserToolsConfiguration: BrowserToolsConfiguration {

    private let featureFlagger: FeatureFlagger
    private let askToolNames: Set<String>
    private let hasSkillStore: Bool

    init(featureFlagger: FeatureFlagger, askToolNames: Set<String>, hasSkillStore: Bool = false) {
        self.featureFlagger = featureFlagger
        self.askToolNames = askToolNames
        self.hasSkillStore = hasSkillStore
    }

    /// Independent of the browser-tools flags: Duck.ai loads skills even when no browser tool is on.
    var isSkillsEnabled: Bool {
        hasSkillStore && featureFlagger.isFeatureOn(.aiChatSidebarSkills)
    }

    var isEnabled: Bool {
        featureFlagger.isFeatureOn(.aiChatBrowserTools)
    }

    var isRequestAccessEnabled: Bool {
        isEnabled && featureFlagger.isFeatureOn(.aiChatBrowserToolRequestAccess)
    }

    func isToolEnabled(named name: String) -> Bool {
        if name == ClientToolCapability.loadUserSkill.name { return isSkillsEnabled }
        guard isEnabled,
              let subfeature = AIChatBrowserToolsSubfeature(rawValue: name),
              let flag = Self.featureFlag(for: subfeature) else { return false }
        if askToolNames.contains(name), !featureFlagger.isFeatureOn(.websitePermissionsPrompts) { return false }
        return featureFlagger.isFeatureOn(flag)
    }

    private static func featureFlag(for subfeature: AIChatBrowserToolsSubfeature) -> FeatureFlag? {
        switch subfeature {
        case .featureEnabled: nil // The parent gate, not a tool.
        case .listOpenTabs: .aiChatBrowserToolListOpenTabs
        case .searchHistory: .aiChatBrowserToolSearchHistory
        case .switchToTab: .aiChatBrowserToolSwitchToTab
        case .readTabContent: .aiChatBrowserToolReadTabContent
        case .findInPage: .aiChatBrowserToolFindInPage
        case .highlightInPage: .aiChatBrowserToolHighlightInPage
        case .pinTab: .aiChatBrowserToolPinTab
        case .openTab: .aiChatBrowserToolOpenTab
        case .closeTabs: .aiChatBrowserToolCloseTabs
        case .bookmarkTab: .aiChatBrowserToolBookmarkTab
        case .searchDownloads: .aiChatBrowserToolSearchDownloads
        case .searchBookmarks: .aiChatBrowserToolSearchBookmarks
        case .scheduleTask: .aiChatBrowserToolScheduleTask
        case .requestAccess: nil // Not a tool: see `isRequestAccessEnabled`.
        }
    }
}
