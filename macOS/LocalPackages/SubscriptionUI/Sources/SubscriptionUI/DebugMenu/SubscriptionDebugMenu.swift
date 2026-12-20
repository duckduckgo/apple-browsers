//
//  SubscriptionDebugMenu.swift
//
//  Copyright © 2023 DuckDuckGo. All rights reserved.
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

import AppKit
import SwiftUI
@_spi(SubscriptionDebug) import Subscription
import StoreKit
import WideEvent
import Networking

public final class SubscriptionDebugMenu: NSMenuItem {

    var currentEnvironment: SubscriptionEnvironment
    var updateServiceEnvironment: (SubscriptionEnvironment.ServiceEnvironment) -> Void
    var updatePurchasingPlatform: (SubscriptionEnvironment.PurchasePlatform) -> Void
    var updateCustomBaseSubscriptionURL: (URL?) -> Void
    var openSubscriptionTab: (URL) -> Void

    private var purchasePlatformItem: NSMenuItem?
    private var regionOverrideItem: NSMenuItem?
    private var simulateSubscriptionStateMenu: NSMenu?
    private let subscriptionStateSimulator: SubscriptionStateSimulating?

    var currentViewController: () -> NSViewController?
    let subscriptionManager: any SubscriptionManager
    let subscriptionUserDefaults: UserDefaults
    let wideEvent: WideEventManaging
    let subscriptionSelectionHandler: SubscriptionSelectionHandler?
    let makeTokensDebugModel: (@MainActor () -> SubscriptionTokensDebugViewModel)?
    private var tokensWindow: NSWindow?

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    public init(currentEnvironment: SubscriptionEnvironment,
                updateServiceEnvironment: @escaping (SubscriptionEnvironment.ServiceEnvironment) -> Void,
                updatePurchasingPlatform: @escaping (SubscriptionEnvironment.PurchasePlatform) -> Void,
                updateCustomBaseSubscriptionURL: @escaping (URL?) -> Void,
                currentViewController: @escaping () -> NSViewController?,
                openSubscriptionTab: @escaping (URL) -> Void,
                subscriptionManager: any SubscriptionManager,
                subscriptionUserDefaults: UserDefaults,
                wideEvent: WideEventManaging,
                subscriptionSelectionHandler: SubscriptionSelectionHandler? = nil,
                makeTokensDebugModel: (@MainActor () -> SubscriptionTokensDebugViewModel)? = nil,
                subscriptionStateSimulator: SubscriptionStateSimulating? = nil) {
        self.subscriptionStateSimulator = subscriptionStateSimulator
        self.currentEnvironment = currentEnvironment
        self.updateServiceEnvironment = updateServiceEnvironment
        self.updatePurchasingPlatform = updatePurchasingPlatform
        self.updateCustomBaseSubscriptionURL = updateCustomBaseSubscriptionURL
        self.currentViewController = currentViewController
        self.openSubscriptionTab = openSubscriptionTab
        self.subscriptionManager = subscriptionManager
        self.subscriptionUserDefaults = subscriptionUserDefaults
        self.wideEvent = wideEvent
        self.subscriptionSelectionHandler = subscriptionSelectionHandler
        self.makeTokensDebugModel = makeTokensDebugModel
        super.init(title: "Subscription", action: nil, keyEquivalent: "")
        self.submenu = makeSubmenu()
    }

    private func makeSubmenu() -> NSMenu {
        let menu = NSMenu(title: "")

        menu.addItem(NSMenuItem(title: "I Have a Subscription", action: #selector(activateSubscription), target: self))
        menu.addItem(NSMenuItem(title: "Remove Subscription From This Device", action: #selector(signOut), target: self))
        menu.addItem(NSMenuItem(title: "Show Account Details", action: #selector(showAccountDetails), target: self))
        if subscriptionStateSimulator != nil {
            let simulateSubscriptionStateItem = NSMenuItem(title: "Simulate Subscription State", action: nil, target: nil)
            let simulateSubscriptionStateMenu = NSMenu(title: "Simulate Subscription State")
            populateSimulateSubscriptionStateMenu(simulateSubscriptionStateMenu)
            simulateSubscriptionStateMenu.delegate = self
            self.simulateSubscriptionStateMenu = simulateSubscriptionStateMenu
            simulateSubscriptionStateItem.submenu = simulateSubscriptionStateMenu
            menu.addItem(simulateSubscriptionStateItem)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Validate Token", action: #selector(validateToken), target: self))
        if makeTokensDebugModel != nil {
            menu.addItem(NSMenuItem(title: "Manage Tokens…", action: #selector(showTokenManagement), target: self))
        }
        menu.addItem(NSMenuItem(title: "Check Entitlements", action: #selector(checkEntitlements), target: self))
        menu.addItem(NSMenuItem(title: "Get Subscription Details", action: #selector(getSubscriptionDetails), target: self))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Sync App Store AppleID Account (re- sign-in)", action: #selector(syncAppleIDAccount), target: self))
        menu.addItem(NSMenuItem(title: "Purchase Subscription from App Store", action: #selector(showPurchaseView), target: self))
        menu.addItem(NSMenuItem(title: "Change Tier", action: #selector(showBuyProductionSubscriptions), target: self))
        menu.addItem(NSMenuItem(title: "Restore Subscription from App Store transaction", action: #selector(restorePurchases), target: self))

        menu.addItem(.separator())

        let purchasePlatformItem = NSMenuItem(title: "Purchase platform", action: nil, target: nil)
        menu.addItem(purchasePlatformItem)
        self.purchasePlatformItem = purchasePlatformItem

        let environmentItem = NSMenuItem(title: "Environment", action: nil, target: nil)
        environmentItem.submenu = makeEnvironmentSubmenu()
        menu.addItem(environmentItem)

        let customBaseSubscriptionURLItem = NSMenuItem(title: "Custom Base Subscription URL", action: nil, target: nil)
        customBaseSubscriptionURLItem.submenu = makeCustomBaseSubscriptionURLSubmenu()
        menu.addItem(customBaseSubscriptionURLItem)

        menu.addItem(.separator())
        let storefrontID = SKPaymentQueue.default().storefront?.identifier ?? "nil"
        menu.addItem(NSMenuItem(title: "Storefront ID: \(storefrontID)", action: nil, target: nil))
        let storefrontCountryCode = SKPaymentQueue.default().storefront?.countryCode ?? "nil"
        menu.addItem(NSMenuItem(title: "Storefront Country Code: \(storefrontCountryCode)", action: nil, target: nil))

        let regionOverrideItem = NSMenuItem(title: "Region override for App Store Sandbox", action: nil, target: nil)
        menu.addItem(regionOverrideItem)
        self.regionOverrideItem = regionOverrideItem

        menu.delegate = self

        return menu
    }

    private func makePurchasePlatformSubmenu() -> NSMenu {
        let menu = NSMenu(title: "Select purchase platform:")
        let appStoreItem = NSMenuItem(title: "App Store", action: #selector(setPlatformToAppStore), target: self)
        if currentEnvironment.purchasePlatform == .appStore {
            appStoreItem.state = .on
            appStoreItem.isEnabled = false
            appStoreItem.action = nil
            appStoreItem.target = nil
        }
        menu.addItem(appStoreItem)

        let stripeItem = NSMenuItem(title: "Stripe", action: #selector(setPlatformToStripe), target: self)
        if currentEnvironment.purchasePlatform == .stripe {
            stripeItem.state = .on
            stripeItem.isEnabled = false
            stripeItem.action = nil
            stripeItem.target = nil
        }
        menu.addItem(stripeItem)

        menu.addItem(.separator())

        let disclaimerItem = NSMenuItem(title: "⚠️ App restart required! The changes are persistent", action: nil, target: nil)
        menu.addItem(disclaimerItem)

        return menu
    }

    private func makeEnvironmentSubmenu() -> NSMenu {
        let menu = NSMenu(title: "Select environment:")

        let stagingItem = NSMenuItem(title: "Staging", action: #selector(setEnvironmentToStaging), target: self)
        let isStaging = currentEnvironment.serviceEnvironment == .staging
        stagingItem.state = isStaging ? .on : .off
        if isStaging {
            stagingItem.isEnabled = false
            stagingItem.action = nil
            stagingItem.target = nil
        }
        menu.addItem(stagingItem)

        let productionItem = NSMenuItem(title: "Production", action: #selector(setEnvironmentToProduction), target: self)
        let isProduction = currentEnvironment.serviceEnvironment == .production
        productionItem.state = isProduction ? .on : .off
        if isProduction {
            productionItem.isEnabled = false
            productionItem.action = nil
            productionItem.target = nil
        }
        menu.addItem(productionItem)

        let disclaimerItem = NSMenuItem(title: "⚠️ App restart required! The changes are persistent", action: nil, target: nil)
        menu.addItem(disclaimerItem)

        return menu
    }

    private func makeCustomBaseSubscriptionURLSubmenu() -> NSMenu {
        let menu = NSMenu(title: "Set custom base subscription URL:")

        let customURLString = currentEnvironment.customBaseSubscriptionURL?.absoluteString ?? " -"
        menu.addItem(withTitle: "Custom URL: \(customURLString)", action: nil, keyEquivalent: "")

        menu.addItem(.separator())

        menu.addItem(NSMenuItem(title: "Update custom base subscription URL", action: #selector(setCustomBaseSubscriptionURL), target: self))
        menu.addItem(NSMenuItem(title: "Reset configuration to default", action: #selector(resetCustomBaseSubscriptionURL), target: self))

        let disclaimerItem = NSMenuItem(title: "⚠️ App restart required! The changes are persistent", action: nil, target: nil)
        menu.addItem(disclaimerItem)

        return menu
    }

    private func makeRegionOverrideItemSubmenu() -> NSMenu {
        let menu = NSMenu(title: "")

        let currentRegionOverride = subscriptionUserDefaults.storefrontRegionOverride

        let usaItem = NSMenuItem(title: "USA", action: #selector(setRegionOverrideToUSA), target: self)
        if currentRegionOverride == .usa {
            usaItem.state = .on
            usaItem.isEnabled = false
            usaItem.action = nil
            usaItem.target = nil
        }
        menu.addItem(usaItem)

        let rowItem = NSMenuItem(title: "Rest of World", action: #selector(setRegionOverrideToROW), target: self)
        if currentRegionOverride == .restOfWorld {
            rowItem.state = .on
            rowItem.isEnabled = false
            rowItem.action = nil
            rowItem.target = nil
        }
        menu.addItem(rowItem)

        menu.addItem(.separator())

        let clearItem = NSMenuItem(title: "Clear storefront region override", action: #selector(clearRegionOverride), target: self)
        menu.addItem(clearItem)

        menu.addItem(.separator())

        let noProductsItem = NSMenuItem(title: "Load no products (relaunch)", action: #selector(toggleNoProductsOverride), target: self)
        noProductsItem.state = subscriptionUserDefaults.noSubscriptionProductsOverride ? .on : .off
        menu.addItem(noProductsItem)

        return menu
    }

    private func populateSimulateSubscriptionStateMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let currentState = subscriptionStateSimulator?.simulatedState

        for state in SimulatedSubscriptionState.allCases {
            let item = NSMenuItem(title: state.title, action: #selector(simulateSubscriptionState(_:)), target: self)
            item.representedObject = state.rawValue
            item.state = currentState == state ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let removeItem = NSMenuItem(title: "Remove All Simulated States",
                                    action: currentState == nil ? nil : #selector(removeSimulatedSubscriptionStates),
                                    target: self)
        menu.addItem(removeItem)

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "⚠️ Replaces the subscription state shown in Settings only", action: nil, target: nil))
    }

    @objc
    func simulateSubscriptionState(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? String else { return }
        subscriptionStateSimulator?.simulatedState = SimulatedSubscriptionState(rawValue: rawValue)
    }

    @objc
    func removeSimulatedSubscriptionStates() {
        subscriptionStateSimulator?.simulatedState = nil
    }

    private func refreshSubmenu() {
        self.submenu = makeSubmenu()
    }

    @objc
    func activateSubscription() {
        let url = subscriptionManager.url(for: .activationFlow)
        openSubscriptionTab(url)
    }

    @objc
    func signOut() {
        Task {
            await subscriptionManager.signOut(notifyUI: true, userInitiated: true)
        }
    }

    @objc
    func showAccountDetails() {
        Task {
            let title = subscriptionManager.isUserAuthenticated ? "Authenticated" : "Not Authenticated"
            let tokenContainer = try? await subscriptionManager.getTokenContainer(policy: .local)
            let message = subscriptionManager.isUserAuthenticated ? ["External ID: \(tokenContainer?.decodedAccessToken.externalID ?? "")",
                                                                     "\(tokenContainer!.debugDescription)",
                                                                     "Email: \(subscriptionManager.userEmail ?? "")"].joined(separator: "\n") : nil
            showAlert(title: title, message: message)
        }
    }

    @objc
    func validateToken() {
        Task {
            do {
                let tokenContainer = try await subscriptionManager.getTokenContainer(policy: .local)
                showAlert(title: "Valid token", message: tokenContainer.debugDescription)
            } catch {
                showAlert(title: "Validate token", message: "\(error)")
            }
        }
    }

    @MainActor
    @objc
    func showTokenManagement() {
        if let tokensWindow {
            tokensWindow.makeKeyAndOrderFront(nil)
            return
        }
        guard let makeTokensDebugModel else { return }
        let window = NSWindow(contentViewController: NSHostingController(rootView: SubscriptionTokensDebugView(model: makeTokensDebugModel())))
        window.title = "Subscription Tokens"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        tokensWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    @objc
    func checkEntitlements() {
        Task {
            let entitlementsStatus = await subscriptionManager.getAllEntitlementStatus()
            showAlert(title: "Check Entitlements", message: entitlementsStatus.debugDescription)
        }
    }

    @objc
    func getSubscriptionDetails() {
        Task {
            do {
                guard let subscription = try await subscriptionManager.getSubscription(forceRefresh: true) else {
                    showAlert(title: "Subscription info", message: "No subscription available")
                    return
                }
                showAlert(title: "Subscription info", message: subscription.debugDescription)
            } catch {
                showAlert(title: "Subscription info", message: "\(error)")
            }
        }
    }

    @objc
    func syncAppleIDAccount() {
        Task { @MainActor in
            try? await subscriptionManager.storePurchaseManager().syncAppleIDAccount()
        }
    }

    @IBAction func showPurchaseView(_ sender: Any?) {
        let appStoreRestoreFlow = DefaultAppStoreRestoreFlow(subscriptionManager: subscriptionManager,
                                                               storePurchaseManager: subscriptionManager.storePurchaseManager())
        let appStorePurchaseFlow = DefaultAppStorePurchaseFlow(subscriptionManager: subscriptionManager,
                                                                 storePurchaseManager: subscriptionManager.storePurchaseManager(),
                                                                 appStoreRestoreFlow: appStoreRestoreFlow,
                                                                 wideEvent: wideEvent)
        // swiftlint:disable:next force_cast
        let vc = DebugPurchaseViewControllerV2(storePurchaseManager: subscriptionManager.storePurchaseManager() as! DefaultStorePurchaseManager,
                                               appStorePurchaseFlow: appStorePurchaseFlow)
        currentViewController()?.presentAsSheet(vc)
    }

    // MARK: - Platform

    @IBAction func setPlatformToAppStore(_ sender: Any?) {
        askAndUpdatePlatform(to: .appStore)
    }

    @IBAction func setPlatformToStripe(_ sender: Any?) {
        askAndUpdatePlatform(to: .stripe)
    }

    private func askAndUpdatePlatform(to newPlatform: SubscriptionEnvironment.PurchasePlatform) {
        let alert = makeAlert(title: "Are you sure you want to change the purchase platform to \(newPlatform.rawValue.capitalized)",
                              message: "This setting IS persisted between app runs. This action will close the app, do you want to proceed?",
                              buttonNames: ["Yes", "No"])
        let response = alert.runModal()
        guard case .alertFirstButtonReturn = response else { return }
        updatePurchasingPlatform(newPlatform)
        closeTheApp()
    }

    // MARK: - Environment

    @IBAction func setEnvironmentToStaging(_ sender: Any?) {
        askAndUpdateServiceEnvironment(to: SubscriptionEnvironment.ServiceEnvironment.staging)
    }

    @IBAction func setEnvironmentToProduction(_ sender: Any?) {
        askAndUpdateServiceEnvironment(to: SubscriptionEnvironment.ServiceEnvironment.production)
    }

    private func askAndUpdateServiceEnvironment(to newServiceEnvironment: SubscriptionEnvironment.ServiceEnvironment) {
        let alert = makeAlert(title: "Are you sure you want to change the environment to \(newServiceEnvironment.description.capitalized)",
                              message: """
                              You will be signed out of your subscription. The VPN uses the same environment as the subscription.
                              This setting IS persisted between app runs. This action will close the app, do you want to proceed?
                              """,
                              buttonNames: ["Yes", "No"])
        let response = alert.runModal()
        guard case .alertFirstButtonReturn = response else { return }
        Task { @MainActor in
            if newServiceEnvironment != currentEnvironment.serviceEnvironment {
                await subscriptionManager.signOut(notifyUI: true)
            }
            updateServiceEnvironment(newServiceEnvironment)
            NSApp.perform(#selector(NSApplication.terminate(_:)), with: self, afterDelay: 0)
        }
    }

    // MARK: - Custom base subscription URL

    @IBAction func setCustomBaseSubscriptionURL(_ sender: Any?) {
        let currentCustomBaseSubscriptionURL = currentEnvironment.customBaseSubscriptionURL?.absoluteString ?? ""
        let defaultBaseSubscriptionURL = SubscriptionURL.baseURL.subscriptionURL(environment: .production).absoluteString

        let alert = makeAlert(title: "Are you sure you want to change the base subscription URL?",
                              message: """
                                                  This setting IS persisted between app runs. The custom base subscription URL is used for front-end URLs. Custom URL is only used when internal user mode is enabled.

                                                  This action will close the app, do you want to proceed?
                              """,
                              buttonNames: ["Yes", "No"])

        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        textField.maximumNumberOfLines = 1
        textField.lineBreakMode = .byTruncatingTail
        textField.stringValue = currentCustomBaseSubscriptionURL
        textField.placeholderString = defaultBaseSubscriptionURL
        alert.accessoryView = textField
        alert.window.initialFirstResponder = alert.accessoryView
        textField.currentEditor()?.selectAll(nil)

        if alert.runModal() != .cancel {
            guard let textField = alert.accessoryView as? NSTextField,
                  let newURL = URL(string: textField.stringValue),
                  newURL != self.currentEnvironment.customBaseSubscriptionURL
            else {
                return
            }

            guard newURL.scheme != nil else {
                self.showAlert(title: "URL is missing a scheme")
                return
            }

            self.updateCustomBaseSubscriptionURL(newURL)
            closeTheApp()
        }
    }

    @IBAction func resetCustomBaseSubscriptionURL(_ sender: Any?) {
        let alert = makeAlert(title: "Are you sure you want to reset the base subscription URL?",
                              message: """
                                                  This setting IS persisted between app runs. The custom base subscription URL is used for front-end URLs. Custom URL is only used when internal user mode is enabled.

                                                  This action will close the app, do you want to proceed?
                              """,
                              buttonNames: ["Yes", "No"])
        let response = alert.runModal()
        guard case .alertFirstButtonReturn = response else { return }

        self.updateCustomBaseSubscriptionURL(nil)
        closeTheApp()
    }

    func closeTheApp() {
      NSApp.terminate(self)
    }

    // MARK: - Region override

    @IBAction func clearRegionOverride(_ sender: Any?) {
        updateRegionOverride(to: nil)
    }

    @IBAction func setRegionOverrideToUSA(_ sender: Any?) {
        updateRegionOverride(to: .usa)
    }

    @IBAction func setRegionOverrideToROW(_ sender: Any?) {
        updateRegionOverride(to: .restOfWorld)
    }

    @IBAction func toggleNoProductsOverride(_ sender: Any?) {
        subscriptionUserDefaults.noSubscriptionProductsOverride.toggle()

        Task {
            await subscriptionManager.storePurchaseManager().updateAvailableProducts()
        }
    }

    private func updateRegionOverride(to region: SubscriptionRegion?) {
        self.subscriptionUserDefaults.storefrontRegionOverride = region

        Task {
            await subscriptionManager.storePurchaseManager().updateAvailableProducts()
        }
    }

    // MARK: -

    @objc
    func restorePurchases(_ sender: Any?) {
        Task {
            let appStoreRestoreFlow = DefaultAppStoreRestoreFlow(subscriptionManager: subscriptionManager,
                                                                   storePurchaseManager: subscriptionManager.storePurchaseManager())
            await appStoreRestoreFlow.restoreAccountFromPastPurchase()
        }
    }

    @objc
    func showBuyProductionSubscriptions(_ sender: Any?) {
        let viewController = ProductionSubscriptionPurchaseViewController(
            subscriptionManager: subscriptionManager,
            subscriptionSelectionHandler: subscriptionSelectionHandler
        )
        viewController.title = "Change Tier"
        currentViewController()?.presentAsSheet(viewController)
    }

    private func showAlert(title: String, message: String? = nil) {
        Task { @MainActor in
            let alert = makeAlert(title: title, message: message)
            alert.runModal()
        }
    }

    private func makeAlert(title: String, message: String? = nil, buttonNames: [String] = ["Ok"]) -> NSAlert{
        let alert = NSAlert()
        alert.messageText = title
        if let message = message {
            alert.informativeText = message
        }

        for buttonName in buttonNames {
            alert.addButton(withTitle: buttonName)
        }
        alert.accessoryView = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 0))
        return alert
    }
}

extension NSAlert {
    static func customURLAlert(value: String?, placeholder: String?) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Set custom URL:"
        alert.addButton(withTitle: "Ok")
        alert.addButton(withTitle: "Cancel")
        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        textField.maximumNumberOfLines = 1
        textField.lineBreakMode = .byTruncatingTail
        textField.stringValue = value ?? ""
        textField.placeholderString = placeholder
        alert.accessoryView = textField
        alert.window.initialFirstResponder = alert.accessoryView
        textField.currentEditor()?.selectAll(nil)
        return alert
    }
}

extension NSMenuItem {

    convenience init(title string: String, action selector: Selector?, target: AnyObject?, keyEquivalent charCode: String = "", representedObject: Any? = nil) {
        self.init(title: string, action: selector, keyEquivalent: charCode)
        self.target = target
        self.representedObject = representedObject
    }
}

extension SubscriptionDebugMenu: NSMenuDelegate {

    public func menuWillOpen(_ menu: NSMenu) {
        purchasePlatformItem?.submenu = makePurchasePlatformSubmenu()
        regionOverrideItem?.submenu = makeRegionOverrideItemSubmenu()
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === simulateSubscriptionStateMenu else { return }
        populateSimulateSubscriptionStateMenu(menu)
    }
}

extension SubscriptionDebugMenu: NSWindowDelegate {

    public func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === tokensWindow else { return }
        tokensWindow = nil
    }
}
