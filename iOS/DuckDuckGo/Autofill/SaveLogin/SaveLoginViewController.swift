//
//  SaveLoginViewController.swift
//  DuckDuckGo
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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

import AppExtensionTelemetry
import UIKit
import SwiftUI
import BrowserServicesKit
import AppTelemetry
import PrivacyConfig
import PixelKit

protocol SaveLoginViewControllerDelegate: AnyObject {
    func saveLoginViewController(_ viewController: SaveLoginViewController, didSaveCredentials credentials: SecureVaultModels.WebsiteCredentials)
    func saveLoginViewController(_ viewController: SaveLoginViewController, didUpdateCredentials credentials: SecureVaultModels.WebsiteCredentials)
    func saveLoginViewControllerDidCancel(_ viewController: SaveLoginViewController)
    func saveLoginViewController(_ viewController: SaveLoginViewController, didRequestNeverPromptForWebsite domain: String)
    func saveLoginViewControllerConfirmKeepUsing(_ viewController: SaveLoginViewController)
}

class SaveLoginViewController: UIViewController {
    weak var delegate: SaveLoginViewControllerDelegate?
    private let credentialManager: SaveAutofillLoginManager
    private let appSettings: AppSettings
    private let domainLastShownOn: String?
    private let backfilled: Bool
    var viewModel: SaveLoginViewModel?

    internal init(credentialManager: SaveAutofillLoginManager,
                  appSettings: AppSettings,
                  domainLastShownOn: String? = nil,
                  backfilled: Bool) {
        self.credentialManager = credentialManager
        self.appSettings = appSettings
        self.domainLastShownOn = domainLastShownOn
        self.backfilled = backfilled
        super.init(nibName: nil, bundle: nil)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        self.view.backgroundColor = UIColor(designSystemColor: .surface)

        setupSaveLoginView()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        viewModel?.viewControllerDidAppear()
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        
        guard let viewModel = viewModel else { return }
        
        if viewModel.didSave {
            return
        }
        let backfilledParameter = [PixelParameters.backfilled: String(describing: backfilled)]

        switch viewModel.layoutType {
        case .newUser:
            PixelKit.fire(Pixel.Event.autofillLoginsSaveLoginOnboardingModalDismissed, options: .parameters(backfilledParameter))
        case .saveLogin:
            PixelKit.fire(Pixel.Event.autofillLoginsSaveLoginModalDismissed, options: .parameters(backfilledParameter))
        case .savePassword:
            PixelKit.fire(Pixel.Event.autofillLoginsSavePasswordModalDismissed, options: .parameters(backfilledParameter))
        case .updateUsername:
            PixelKit.fire(Pixel.Event.autofillLoginsUpdateUsernameModalDismissed, options: .parameters(backfilledParameter))
        case .updatePassword:
            PixelKit.fire(Pixel.Event.autofillLoginsUpdatePasswordModalDismissed, options: .parameters(backfilledParameter))
        }
        
        viewModel.viewControllerDidDisappear()
    }

    private func setupSaveLoginView() {
        let saveViewModel = SaveLoginViewModel(credentialManager: credentialManager,
                                              appSettings: appSettings,
                                              domainLastShownOn: domainLastShownOn)
        saveViewModel.delegate = self
        self.viewModel = saveViewModel

        let saveLoginView = SaveLoginView(viewModel: saveViewModel)
        let controller = UIHostingController(rootView: saveLoginView)
        controller.view.backgroundColor = .clear
        presentationController?.delegate = self
        installChildViewController(controller)
        let backfilledParameter = [PixelParameters.backfilled: String(describing: backfilled)]

        switch saveViewModel.layoutType {
        case .newUser:
            PixelKit.fire(Pixel.Event.autofillLoginsSaveLoginOnboardingModalDisplayed, options: .parameters(backfilledParameter))
        case .saveLogin:
            PixelKit.fire(Pixel.Event.autofillLoginsSaveLoginModalDisplayed, options: .parameters(backfilledParameter))
        case .savePassword:
            PixelKit.fire(Pixel.Event.autofillLoginsSavePasswordModalDisplayed, options: .parameters(backfilledParameter))
        case .updateUsername:
            PixelKit.fire(Pixel.Event.autofillLoginsUpdateUsernameModalDisplayed, options: .parameters(backfilledParameter))
        case .updatePassword:
            PixelKit.fire(Pixel.Event.autofillLoginsUpdatePasswordModalDisplayed, options: .parameters(backfilledParameter))
        }
    }
}

extension SaveLoginViewController: UISheetPresentationControllerDelegate {
    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        delegate?.saveLoginViewControllerDidCancel(self)
    }
}

extension SaveLoginViewController: SaveLoginViewModelDelegate {
    func saveLoginViewModelDidSave(_ viewModel: SaveLoginViewModel) {
        dismiss(animated: true)

        let backfilledParameter = [PixelParameters.backfilled: String(describing: backfilled)]
        switch viewModel.layoutType {
        case .saveLogin, .savePassword, .newUser:
            if case .newUser = viewModel.layoutType {
                PixelKit.fire(Pixel.Event.autofillLoginsSaveLoginOnboardingModalConfirmed, options: .parameters(backfilledParameter))
            } else if case .savePassword = viewModel.layoutType {
                PixelKit.fire(Pixel.Event.autofillLoginsSavePasswordModalConfirmed, options: .parameters(backfilledParameter))
            } else {
                PixelKit.fire(Pixel.Event.autofillLoginsSaveLoginModalConfirmed, options: .parameters(backfilledParameter))
            }

            delegate?.saveLoginViewController(self, didSaveCredentials: credentialManager.credentials)
        case .updatePassword, .updateUsername:
            if viewModel.layoutType == .updatePassword {
                PixelKit.fire(Pixel.Event.autofillLoginsUpdatePasswordModalConfirmed, options: .parameters(backfilledParameter))
            } else {
                PixelKit.fire(Pixel.Event.autofillLoginsUpdateUsernameModalConfirmed, options: .parameters(backfilledParameter))
            }
            delegate?.saveLoginViewController(self, didUpdateCredentials: credentialManager.credentials)
        }
    }
    
    func saveLoginViewModelDidCancel(_ viewModel: SaveLoginViewModel) {
        dismiss(animated: true)

        delegate?.saveLoginViewControllerDidCancel(self)
    }

    func saveLoginViewModelNeverPrompt(_ viewModel: SaveLoginViewModel) {
        dismiss(animated: true)

        if case .newUser = viewModel.layoutType {
            PixelKit.fire(Pixel.Event.autofillLoginsSaveLoginOnboardingModalExcludeSiteConfirmed)
        } else {
            PixelKit.fire(Pixel.Event.autofillLoginsSaveLoginModalExcludeSiteConfirmed)
        }
        delegate?.saveLoginViewController(self, didRequestNeverPromptForWebsite: viewModel.accountDomain)
    }

    func saveLoginViewModelConfirmKeepUsing(_ viewModel: SaveLoginViewModel) {
        delegate?.saveLoginViewControllerConfirmKeepUsing(self)
    }

    func saveLoginViewModelDidResizeContent(_ viewModel: SaveLoginViewModel, contentHeight: CGFloat) {
        if #available(iOS 16.0, *) {
            if let sheetPresentationController = self.presentationController as? UISheetPresentationController {
                sheetPresentationController.animateChanges {
                    sheetPresentationController.detents = [.custom(resolver: { _ in contentHeight })]
                }
            }
        }
    }
}
