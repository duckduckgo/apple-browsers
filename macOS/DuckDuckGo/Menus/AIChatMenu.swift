//
//  AIChatMenu.swift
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
import AppKit
import Common
import FoundationExtensions
import DesignResourcesKitIcons
import OSLog
import PixelKit
import SwiftUI

@MainActor
final class AIChatMenu: NSMenu {

    enum Origin {
        case mainMenu
        case moreOptionsMenu

        var importEntryPoint: AIChatImportEntryPoint {
            switch self {
            case .mainMenu: .mainMenu
            case .moreOptionsMenu: .moreOptionsMenu
            }
        }
    }

    // MARK: - Actions

    struct Actions {
        var openNewChat: @MainActor (AIChatMenuNewChatItem) -> Void
        var openNewVoiceChat: @MainActor () -> Void
        var openNewImageChat: @MainActor () -> Void
        var openChat: @MainActor (AIChatSuggestion) -> Void
        var openAISettings: @MainActor () -> Void
        var deleteAllChats: () async -> Void
    }

    // MARK: - Static items

    private lazy var openDuckAIItem: NSMenuItem = {
        let item = NSMenuItem(title: UserText.aiChatMenuOpenDuckAI, action: #selector(openDuckAITapped), keyEquivalent: "")
        item.target = self
        item.withImage(DesignSystemImages.Glyphs.Size12.duckAi, visibleOnMacOS27: origin == .moreOptionsMenu)
        return item
    }()

    private lazy var newChatItem: NSMenuItem = {
        // ⌥⌘N on the main menu (moved here from "Open Duck.ai"; both open a new Duck.ai chat).
        let item = NSMenuItem(title: UserText.aiChatMenuNewChat, action: #selector(newChatTapped), keyEquivalent: origin == .mainMenu ? "n" : "")
        if origin == .mainMenu {
            item.keyEquivalentModifierMask = [.option, .command]
        }
        item.target = self
        item.withImage(DesignSystemImages.Glyphs.Size12.compose, visibleOnMacOS27: origin == .moreOptionsMenu)
        return item
    }()

    private lazy var newVoiceChatItem: NSMenuItem = {
        // Shortcut on the main menu only — More Options popups don't bind global keys.
        // ⌥⌘V groups with Open Duck.ai's ⌥⌘N under the same modifier family.
        let item = NSMenuItem(title: UserText.aiChatMenuNewVoiceChat, action: #selector(newVoiceChatTapped), keyEquivalent: origin == .mainMenu ? "v" : "")
        if origin == .mainMenu {
            item.keyEquivalentModifierMask = [.option, .command]
        }
        item.target = self
        item.withImage(DesignSystemImages.Glyphs.Size12.voice, visibleOnMacOS27: origin == .moreOptionsMenu)
        return item
    }()

    private lazy var newImageChatItem: NSMenuItem = {
        // ⌥⌘G — G for "Generate" image; ⌥⌘I and ⌥⌘C are taken by Web Inspector / JS Console.
        let item = NSMenuItem(title: UserText.aiChatMenuNewImageChat, action: #selector(newImageChatTapped), keyEquivalent: origin == .mainMenu ? "g" : "")
        if origin == .mainMenu {
            item.keyEquivalentModifierMask = [.option, .command]
        }
        item.target = self
        item.withImage(DesignSystemImages.Glyphs.Size12.images, visibleOnMacOS27: origin == .moreOptionsMenu)
        return item
    }()

    private lazy var askAboutPageItem: NSMenuItem = {
        // ⌥⌘L on the main menu only — More Options popups don't bind global keys. Reuses the shortcut
        // previously bound to "Show Duck.ai Sidebar", which the menu-button layout removes. Dispatched
        // via the responder chain (no explicit target) so it reliably reaches the key window.
        let item = NSMenuItem(title: UserText.aiChatMenuAskAboutPage, action: #selector(MainViewController.askAboutPage(_:)), keyEquivalent: origin == .mainMenu ? "l" : "")
        if origin == .mainMenu {
            item.keyEquivalentModifierMask = [.command, .option]
        }
        item.withImage(DesignSystemImages.Glyphs.Size12.aiChat)
        return item
    }()

    private lazy var recentChatsLabel: NSMenuItem = {
        let item = NSMenuItem(title: UserText.aiChatMenuRecentChats)
        item.isEnabled = false
        return item
    }()

    private let importChatsSeparator = NSMenuItem.separator()

    private lazy var importChatsItem: NSMenuItem = {
        let item = NSMenuItem(title: UserText.aiChatMenuImportChats, action: #selector(importChatsTapped), keyEquivalent: "")
        item.target = self
        item.withImage(DesignSystemImages.Glyphs.Size12.import, visibleOnMacOS27: origin == .moreOptionsMenu)
        return item
    }()

    private lazy var deleteAllChatsItem: NSMenuItem = {
        let item = NSMenuItem(title: UserText.aiChatMenuDeleteAllChats, action: #selector(deleteAllChatsTapped), keyEquivalent: "")
        item.target = self
        item.withImage(DesignSystemImages.Glyphs.Size12.fire, visibleOnMacOS27: origin == .moreOptionsMenu)
        return item
    }()

    private lazy var openAISettingsItem: NSMenuItem = {
        let item = NSMenuItem(title: UserText.aiChatChromeOpenAISettings, action: #selector(openAISettingsTapped), keyEquivalent: "")
        item.target = self
        item.withImage(
            TabBarViewController.contextMenuIcon(DesignSystemImages.Glyphs.Size24.settingsAiChat),
            visibleOnMacOS27: origin == .moreOptionsMenu)
        return item
    }()

    // MARK: - Dynamic chat items

    private var chatItems: [NSMenuItem] = []
    private var fetchTask: Task<Void, Never>?

    // MARK: - Dependencies

    private let suggestionsReader: AIChatSuggestionsReading
    private let actions: Actions
    private let chatImport: AIChatImportOpening
    /// When set, limits the number of chat items shown in the menu.
    private let maxChatItems: Int?
    private let origin: Origin
    /// Whether the "Ask About Page" item should currently be shown (menu-button layout only).
    /// Evaluated live so a feature-flag toggle is reflected next time the menu opens.
    private let shouldShowAskAboutPage: () -> Bool
    /// Whether the current page's content can be attached. When false the item reads "Open Sidebar"
    /// instead of "Ask About Page". Evaluated live each time the menu opens.
    private let isCurrentPageAttachable: () -> Bool
    /// Whether a Duck.ai chat is already presented (sidebar or floating). When true the item reads
    /// "Close Sidebar" and closes the chat. Evaluated live each time the menu opens.
    private let isChatPresented: () -> Bool

    // MARK: - Init

    init(suggestionsReader: AIChatSuggestionsReading,
         actions: Actions,
         chatImport: AIChatImportOpening,
         maxChatItems: Int? = nil,
         origin: Origin = .mainMenu,
         shouldShowAskAboutPage: @escaping () -> Bool = { false },
         isCurrentPageAttachable: @escaping () -> Bool = { true },
         isChatPresented: @escaping () -> Bool = { false }) {
        self.suggestionsReader = suggestionsReader
        self.actions = actions
        self.chatImport = chatImport
        self.maxChatItems = maxChatItems
        self.origin = origin
        self.shouldShowAskAboutPage = shouldShowAskAboutPage
        self.isCurrentPageAttachable = isCurrentPageAttachable
        self.isChatPresented = isChatPresented
        super.init(title: "Duck.ai")
        buildMenu()
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Menu construction

    private func buildMenu() {
        addItem(openDuckAIItem)
        addItem(.separator())
        addItem(newChatItem)
        addItem(newVoiceChatItem)
        addItem(newImageChatItem)
        // Main menu only: added once, its visibility and title are refreshed live in update().
        if origin == .mainMenu {
            addItem(askAboutPageItem)
            refreshAskAboutPageItem()
        }
        addItem(.separator())
        addItem(recentChatsLabel)
        // Dynamic chat items are inserted after recentChatsLabel by insertChatItems(_:), so Import Chats stays last in the section.
        addItem(importChatsSeparator)
        addItem(importChatsItem)
        refreshImportChatsItem()
        addItem(.separator())
        addItem(deleteAllChatsItem)
        addItem(.separator())
        addItem(openAISettingsItem)
    }

    // MARK: - NSMenu update

    override func update() {
        super.update()
        if origin == .mainMenu {
            refreshAskAboutPageItem()
        }
        refreshImportChatsItem()
        fetchTask?.cancel()
        fetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            // Fetch one extra item to detect whether there are more chats than we display,
            // which determines whether to show "View All Chats...".
            let fetchLimit = maxChatItems.map { $0 + 1 } ?? .max
            let (pinned, recent) = await suggestionsReader.fetchSuggestions(query: nil, maxChats: fetchLimit)
            guard !Task.isCancelled else { return }
            let sorted = (pinned + recent)
                .sorted { ($0.timestamp ?? .distantPast) > ($1.timestamp ?? .distantPast) }
            let hasMore = maxChatItems.map { sorted.count > $0 } ?? false
            let visible = maxChatItems.map { Array(sorted.prefix($0)) } ?? sorted
            clearChatItems()
            insertChatItems(visible, hasMore: hasMore)
        }
    }

    // MARK: - Dynamic item management

    private func clearChatItems() {
        chatItems.forEach { removeItem($0) }
        chatItems.removeAll()
    }

    private func insertChatItems(_ chats: [AIChatSuggestion], hasMore: Bool) {
        let labelIndex = index(of: recentChatsLabel)
        guard labelIndex != -1 else { return }

        for (offset, chat) in chats.enumerated() {
            let item = NSMenuItem(title: chat.title, action: #selector(chatItemTapped(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = chat
            item.withImage(
                chat.isPinned ? DesignSystemImages.Color.Size12.chatPinned : DesignSystemImages.Color.Size12.chat,
                visibleOnMacOS27: true
            )
            insertItem(item, at: labelIndex + 1 + offset)
            chatItems.append(item)
        }

        if hasMore {
            let separator = NSMenuItem.separator()
            let viewAllItem = NSMenuItem(title: UserText.aiChatMenuViewAllChats, action: #selector(viewAllChatsTapped), keyEquivalent: "")
            viewAllItem.target = self
            viewAllItem.withImage(DesignSystemImages.Glyphs.Size12.aiChatHistory, visibleOnMacOS27: true)
            let insertIndex = labelIndex + 1 + chats.count
            insertItem(separator, at: insertIndex)
            insertItem(viewAllItem, at: insertIndex + 1)
            chatItems.append(separator)
            chatItems.append(viewAllItem)
        }
    }

    // MARK: - Action handlers

    @objc private func openDuckAITapped() {
        actions.openNewChat(.openDuckAI)
        let pixel: AIChatPixel = origin == .moreOptionsMenu ? .aiChatOpenDuckAiMoreOptionsMenu : .aiChatOpenDuckAiMainMenu
        PixelKit.fire(pixel, frequency: .dailyAndStandard)
    }

    @objc private func newChatTapped() {
        actions.openNewChat(.newChat)
        let pixel: AIChatPixel = origin == .moreOptionsMenu ? .aiChatNewChatMoreOptionsMenu : .aiChatNewChatMainMenu
        PixelKit.fire(pixel, frequency: .dailyAndStandard)
    }

    @objc private func newVoiceChatTapped() {
        actions.openNewVoiceChat()
        let pixel: AIChatPixel = origin == .moreOptionsMenu ? .aiChatNewVoiceChatMoreOptionsMenu : .aiChatNewVoiceChatMainMenu
        PixelKit.fire(pixel, frequency: .dailyAndStandard)
    }

    @objc private func newImageChatTapped() {
        actions.openNewImageChat()
        let pixel: AIChatPixel = origin == .moreOptionsMenu ? .aiChatNewImageChatMoreOptionsMenu : .aiChatNewImageChatMainMenu
        PixelKit.fire(pixel, frequency: .dailyAndStandard)
    }

    /// Refreshes the Ask About Page item's visibility (flag) and title (attachable → "Ask About Page",
    /// otherwise "Open Sidebar") from the live closures.
    private func refreshAskAboutPageItem() {
        let isShown = shouldShowAskAboutPage()
        askAboutPageItem.isHidden = !isShown
        if isChatPresented() {
            // A chat is already open → close it (sidebar or floating) with the sidebar-close icon.
            askAboutPageItem.title = UserText.aiChatMenuCloseSidebar
            askAboutPageItem.withImage(TabBarViewController.closeSidebarMenuIcon())
        } else {
            // "Ask About Page" (attachable) or "Open Sidebar" (nothing to attach), both with the
            // split button's sidebar-open icon.
            askAboutPageItem.title = isCurrentPageAttachable() ? UserText.aiChatMenuAskAboutPage : UserText.aiChatMenuOpenSidebar
            askAboutPageItem.withImage(TabBarViewController.openSidebarMenuIcon())
        }
        // Hold ⌥⌘L only while shown: a hidden item can still register its key equivalent in AppKit and
        // would then shadow the segmented layout's "Show Duck.ai Sidebar" ⌥⌘L, silently no-opping it.
        if origin == .mainMenu {
            askAboutPageItem.keyEquivalent = isShown ? "l" : ""
            askAboutPageItem.keyEquivalentModifierMask = isShown ? [.command, .option] : []
        }
    }

    /// The flag can change while the app runs, so availability is read each time the menu opens.
    private func refreshImportChatsItem() {
        importChatsItem.isHidden = !chatImport.isAvailable
        importChatsSeparator.isHidden = importChatsItem.isHidden
    }

    @objc private func importChatsTapped() {
        chatImport.open(from: origin.importEntryPoint)
    }

    @objc private func chatItemTapped(_ sender: NSMenuItem) {
        guard let chat = sender.representedObject as? AIChatSuggestion else { return }
        actions.openChat(chat)
        let pixel: AIChatPixel = origin == .moreOptionsMenu ? .aiChatRecentChatSelectedMoreOptionsMenu : .aiChatRecentChatSelectedMainMenu
        PixelKit.fire(pixel, frequency: .dailyAndStandard)
    }

    @objc private func viewAllChatsTapped() {
        actions.openNewChat(.viewAllChats)
        let pixel: AIChatPixel = origin == .moreOptionsMenu ? .aiChatViewAllChatsMoreOptionsMenu : .aiChatViewAllChatsMainMenu
        PixelKit.fire(pixel, frequency: .dailyAndStandard)
    }

    @objc private func openAISettingsTapped() {
        actions.openAISettings()
    }

    @objc private func deleteAllChatsTapped() {
        var dialog = AIChatDeleteChatsDialog()
        let actions = self.actions
        let origin = self.origin
        dialog.confirmed = {
            let pixel: AIChatPixel = origin == .moreOptionsMenu ? .aiChatDeleteAllChatsMoreOptionsMenu : .aiChatDeleteAllChatsMainMenu
            PixelKit.fire(pixel, frequency: .dailyAndStandard)
            PixelKit.fire(FireButtonPixel.fireStarted, frequency: .dailyAndCount)
            PixelKit.fire(FireButtonPixel.fireStartedInSession, frequency: .dailyAndCount)
            PixelKit.fire(FireButtonPixel.burn(.aiChats), frequency: .dailyAndCount)
            Task { @MainActor in
                await actions.deleteAllChats()
            }
        }
        dialog.show()
    }
}

// MARK: - Default actions factory

/// These three items share one action, so the item has to travel with the call to stay
/// distinguishable in the conversation pixel.
enum AIChatMenuNewChatItem {
    case openDuckAI
    case newChat
    case viewAllChats
}

/// Bundled per menu so each menu declares its own sources once, instead of deriving them from a
/// bare surface at the point of use.
struct AIChatMenuConversationSources {
    let openDuckAI: AIChatConversationSource
    let newChat: AIChatConversationSource
    let viewAllChats: AIChatConversationSource
    let voice: AIChatConversationSource
    let image: AIChatConversationSource
    let recentChat: AIChatConversationSource

    static let mainMenu = Self(openDuckAI: .mainMenuOpenDuckAI,
                               newChat: .mainMenuNewChat,
                               viewAllChats: .mainMenuViewAllChats,
                               voice: .mainMenuVoice,
                               image: .mainMenuImage,
                               recentChat: .mainMenuRecentChat)

    static let moreOptionsMenu = Self(openDuckAI: .moreOptionsMenuOpenDuckAI,
                                      newChat: .moreOptionsMenuNewChat,
                                      viewAllChats: .moreOptionsMenuViewAllChats,
                                      voice: .moreOptionsMenuVoice,
                                      image: .moreOptionsMenuImage,
                                      recentChat: .moreOptionsMenuRecentChat)

    func source(for item: AIChatMenuNewChatItem) -> AIChatConversationSource {
        switch item {
        case .openDuckAI: return openDuckAI
        case .newChat: return newChat
        case .viewAllChats: return viewAllChats
        }
    }
}

extension AIChatMenu.Actions {

    @MainActor
    static func makeDefault(
        conversationSources: AIChatMenuConversationSources,
        remoteSettings: AIChatRemoteSettings,
        tabOpener: AIChatTabOpening,
        historyCleaner: AIChatHistoryCleaning,
        windowControllersManager: WindowControllersManagerProtocol,
        aiChatSyncCleaner: @escaping () -> AIChatSyncCleaning?,
        aiChatConversationSourceHandler: AIChatConversationSourceHandler = Application.appDelegate.aiChatConversationSourceHandler
    ) -> AIChatMenu.Actions {
        AIChatMenu.Actions(
            openNewChat: { item in
                aiChatConversationSourceHandler.setData(conversationSources.source(for: item))
                let trigger: AIChatOpenTrigger
                if case .viewAllChats = item {
                    trigger = .chatHistory
                } else {
                    trigger = .newChat
                }
                tabOpener.openAIChatTab(with: trigger, behavior: .newTab(selected: true))
            },
            openNewVoiceChat: {
                let sourceCollection = windowControllersManager.lastKeyMainWindowController?
                    .mainViewController.tabCollectionViewModel
                aiChatConversationSourceHandler.setData(conversationSources.voice)
                tabOpener.openVoiceSession(inSourceCollection: sourceCollection, behavior: .newTab(selected: true))
            },
            openNewImageChat: {
                let url = AIChatURLParameters.imageModeURL(from: remoteSettings.aiChatURL)
                aiChatConversationSourceHandler.setData(conversationSources.image)
                tabOpener.openAIChatTab(with: .url(url), behavior: .newTab(selected: true))
            },
            openChat: { suggestion in
                aiChatConversationSourceHandler.setData(conversationSources.recentChat)
                tabOpener.openAIChatTab(with: .existingChat(chatId: suggestion.chatId), behavior: .currentTab)
            },
            openAISettings: {
                windowControllersManager.showTab(with: .settings(pane: .aiChat))
            },
            deleteAllChats: {
                await AIChatMenu.Actions.deleteAllChats(historyCleaner: historyCleaner,
                                                        windowControllersManager: windowControllersManager,
                                                        aiChatSyncCleaner: aiChatSyncCleaner())
            }
        )
    }

    /// Deletes every Duck.ai chat, from sync too, and reloads open Duck.ai tabs so they stop showing them.
    @MainActor
    static func deleteAllChats(historyCleaner: AIChatHistoryCleaning,
                               windowControllersManager: WindowControllersManagerProtocol,
                               aiChatSyncCleaner: AIChatSyncCleaning?) async {
        if case .failure(let error) = await historyCleaner.cleanAIChatHistory() {
            Logger.aiChat.error("Failed to delete all Duck.ai chats: \(error.localizedDescription)")
            return
        }
        await aiChatSyncCleaner?.recordLocalClear(date: Date())
        for windowController in windowControllersManager.mainWindowControllers {
            for tab in windowController.mainViewController.tabCollectionViewModel.tabs where tab.url?.isDuckAIURL == true {
                tab.reload()
            }
        }
    }
}
