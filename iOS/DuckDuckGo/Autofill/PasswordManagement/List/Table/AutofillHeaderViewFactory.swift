//
//  AutofillHeaderViewFactory.swift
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

import Foundation
import UIKit
import SwiftUI
import AppTelemetry
import PixelKit

protocol AutofillHeaderViewDelegate: AnyObject {
    func handlePrimaryAction(for headerType: AutofillHeaderViewFactory.ViewType)
    func handleSecondaryAction(for headerType: AutofillHeaderViewFactory.ViewType)
    func handleDismissAction(for headerType: AutofillHeaderViewFactory.ViewType)
}

protocol AutofillHeaderViewFactoryProtocol: AnyObject {
    var delegate: AutofillHeaderViewDelegate? { get set }
    
    func makeHeaderView(for type: AutofillHeaderViewFactory.ViewType) -> UIViewController
}

final class AutofillHeaderViewFactory: AutofillHeaderViewFactoryProtocol {
    
    weak var delegate: AutofillHeaderViewDelegate?
    private let pixelFiring: (any PixelKitFiring)?
    
    enum ViewType {
        case syncPromo(SyncPromoManager.Touchpoint, SyncPromoManager.Design)
        case syncAnotherDevicePromo
        case survey(AutofillSurveyManager.AutofillSurvey)
        case importPromo
        case extensionPromo
    }
    
    init(delegate: AutofillHeaderViewDelegate?, pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.delegate = delegate
        self.pixelFiring = pixelFiring
    }
    
    func makeHeaderView(for type: ViewType) -> UIViewController {
        switch type {
        case .syncPromo(let touchpointType, let design):
            return makeSyncPromoView(touchpointType: touchpointType, design: design)
        case .syncAnotherDevicePromo:
            return makeSyncAnotherDevicePromoView()
        case .survey(let survey):
            return makeSurveyView(survey: survey)
        case .importPromo:
            return makeImportPromoView()
        case .extensionPromo:
            return makeExtensionPromoView()
        }
    }
    
    private func makeSyncPromoView(touchpointType: SyncPromoManager.Touchpoint, design: SyncPromoManager.Design) -> UIHostingController<SyncPromoView> {
        let headerView = SyncPromoView(viewModel: SyncPromoViewModel(
            touchpointType: touchpointType,
            design: design,
            primaryButtonAction: { [weak delegate] in
                delegate?.handlePrimaryAction(for: .syncPromo(touchpointType, design))
            },
            dismissButtonAction: { [weak delegate] in
                delegate?.handleDismissAction(for: .syncPromo(touchpointType, design))
            }
        ))
        
        pixelFiring?.fire(Pixel.Event.syncPromoDisplayed, options: .parameters(["source": touchpointType.rawValue]))
        
        let hostingController = UIHostingController(rootView: headerView)
        hostingController.view.backgroundColor = .clear
        return hostingController
    }
    
    private func makeSyncAnotherDevicePromoView() -> UIHostingController<SyncAnotherDevicePromoView> {
        let headerView = SyncAnotherDevicePromoView(
            title: UserText.syncPromoPasswordsAnotherDeviceTitle,
            syncAction: { [weak delegate] in
                delegate?.handlePrimaryAction(for: .syncAnotherDevicePromo)
            },
            getDesktopAppAction: { [weak delegate] in
                delegate?.handleSecondaryAction(for: .syncAnotherDevicePromo)
            },
            dismissAction: { [weak delegate] in
                delegate?.handleDismissAction(for: .syncAnotherDevicePromo)
            }
        )

        pixelFiring?.fire(Pixel.Event.syncPromoDisplayed, options: .parameters(["source": SyncPromoManager.Touchpoint.passwordsAnotherDevice.rawValue]))

        let hostingController = UIHostingController(rootView: headerView)
        hostingController.view.backgroundColor = .clear
        return hostingController
    }

    private func makeSurveyView(survey: AutofillSurveyManager.AutofillSurvey) -> UIHostingController<AutofillSurveyView> {
        let headerView = AutofillSurveyView(
            primaryButtonAction: { [weak delegate] in
                delegate?.handlePrimaryAction(for: .survey(survey))
            },
            dismissButtonAction: { [weak delegate] in
                delegate?.handleDismissAction(for: .survey(survey))
            }
        )
        
        PixelKit.fire(Pixel.Event.autofillManagementScreenVisitSurveyAvailable)
        
        let hostingController = UIHostingController(rootView: headerView)
        hostingController.view.backgroundColor = .clear
        return hostingController
    }

    private func makeImportPromoView() -> UIHostingController<ImportPromotionHeaderView> {
        let headerView = ImportPromotionHeaderView(
            primaryButtonAction: { [weak delegate] in
                delegate?.handlePrimaryAction(for: .importPromo)
            },
            dismissButtonAction: { [weak delegate] in
                delegate?.handleDismissAction(for: .importPromo)
            }
        )

        let hostingController = UIHostingController(rootView: headerView)
        hostingController.view.backgroundColor = .clear
        return hostingController
    }

    private func makeExtensionPromoView() -> UIHostingController<AutofillExtensionPromotionHeaderView> {
        let headerView = AutofillExtensionPromotionHeaderView(
            primaryButtonAction: { [weak delegate] in
                delegate?.handlePrimaryAction(for: .extensionPromo)
            },
            dismissButtonAction: { [weak delegate] in
                delegate?.handleDismissAction(for: .extensionPromo)
            }
        )

        PixelKit.fire(Pixel.Event.autofillExtensionPasswordsPromoDisplayed)

        let hostingController = UIHostingController(rootView: headerView)
        hostingController.view.backgroundColor = .clear
        return hostingController
    }
}
