//
//  AuthenticationViewController.swift
//  DuckDuckGo
//
//  Copyright © 2017 DuckDuckGo. All rights reserved.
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

import UIKit
import DesignResourcesKit

@MainActor
protocol AuthenticationViewControllerDelegate: AnyObject {

    func authenticationViewControllerDidRequestUnlock(_ cover: AuthenticationViewController)

}

class AuthenticationViewController: UIViewController {

    private enum Constants {
        static let unlockInstructionsNumberOfLines = 0
        static let unlockInstructionsFontSize: CGFloat = 18
        static let unlockInstructionsHeight: CGFloat = 135
        static let unlockInstructionsBottomOffset: CGFloat = -59
        static let unlockImageSize: CGFloat = 56
        static let unlockInstructionsLabelWidthOffset: CGFloat = -40
        static let unlockInstructionsLabelTopPadding: CGFloat = 21
        static let unlockInstructionsLabelBottomOffset: CGFloat = -20
    }

    private let unlockInstructions: UIView = {
        let view = UIView()
        view.isHidden = true
        return view
    }()

    var isShowingUnlockInstructions: Bool { !unlockInstructions.isHidden }

    weak var delegate: AuthenticationViewControllerDelegate?

    override func loadView() {
        view = UIView()
        view.backgroundColor = UIColor(named: "LaunchScreenBackground") ?? .systemBackground
        attachLaunchScreen()
        setupView()
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        return .portrait
    }

    @objc private func onTap() {
        guard isShowingUnlockInstructions else { return }
        delegate?.authenticationViewControllerDidRequestUnlock(self)
    }
    
    func hideUnlockInstructions() {
        unlockInstructions.isHidden = true
    }

    func showUnlockInstructions() {
        unlockInstructions.isHidden = false
    }
}

extension AuthenticationViewController {

    private func attachLaunchScreen() {
        guard let launchScreen = UIStoryboard(name: "LaunchScreen", bundle: nil).instantiateInitialViewController() else {
            assertionFailure("Unable to instantiate LaunchScreen storyboard")
            return
        }

        addChild(launchScreen)
        let launchView = launchScreen.view!
        launchView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(launchView)
        NSLayoutConstraint.activate([
            launchView.topAnchor.constraint(equalTo: view.topAnchor),
            launchView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            launchView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            launchView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        launchScreen.didMove(toParent: self)
    }

    private func setupView() {
        let tapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(onTap))
        view.addGestureRecognizer(tapGestureRecognizer)

        unlockInstructions.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(unlockInstructions)

        let unlockImageView = UIImageView(image: UIImage(named: "AuthRequired")?.withRenderingMode(.alwaysTemplate))
        unlockImageView.tintColor = UIColor(designSystemColor: .accentPrimary)
        unlockImageView.translatesAutoresizingMaskIntoConstraints = false
        unlockInstructions.addSubview(unlockImageView)

        let unlockInstructionsLabel = UILabel()
        unlockInstructionsLabel.translatesAutoresizingMaskIntoConstraints = false
        unlockInstructionsLabel.text = UserText.appUnlockInstructions
        unlockInstructionsLabel.textAlignment = .center
        unlockInstructionsLabel.numberOfLines = Constants.unlockInstructionsNumberOfLines
        unlockInstructionsLabel.font = .systemFont(ofSize: Constants.unlockInstructionsFontSize)
        unlockInstructionsLabel.textColor = UIColor(designSystemColor: .textSecondary)
        unlockInstructions.addSubview(unlockInstructionsLabel)

        NSLayoutConstraint.activate([
            unlockInstructions.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            unlockInstructions.widthAnchor.constraint(equalTo: view.widthAnchor),
            unlockInstructions.heightAnchor.constraint(equalToConstant: Constants.unlockInstructionsHeight),
            unlockInstructions.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: Constants.unlockInstructionsBottomOffset),

            unlockImageView.centerXAnchor.constraint(equalTo: unlockInstructions.centerXAnchor),
            unlockImageView.widthAnchor.constraint(equalToConstant: Constants.unlockImageSize),
            unlockImageView.heightAnchor.constraint(equalToConstant: Constants.unlockImageSize),

            unlockInstructionsLabel.centerXAnchor.constraint(equalTo: unlockInstructions.centerXAnchor),
            unlockInstructionsLabel.widthAnchor.constraint(equalTo: unlockInstructions.widthAnchor, constant: Constants.unlockInstructionsLabelWidthOffset),
            unlockInstructionsLabel.topAnchor.constraint(equalTo: unlockImageView.bottomAnchor, constant: Constants.unlockInstructionsLabelTopPadding),
            unlockInstructionsLabel.bottomAnchor.constraint(equalTo: unlockInstructions.bottomAnchor,
                                                           constant: Constants.unlockInstructionsLabelBottomOffset)
        ])
    }

}
