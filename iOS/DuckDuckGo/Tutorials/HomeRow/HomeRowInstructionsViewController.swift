//
//  HomeRowInstructionsViewController.swift
//  DuckDuckGo
//
//  Copyright © 2018 DuckDuckGo. All rights reserved.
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
import SwiftUI
import AppTelemetry
import PixelKit

class HomeRowInstructionsViewController: UIViewController {

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return UIStatusBarStyle.lightContent
    }
    
    @IBOutlet weak var containerView: UIView!
    @IBOutlet weak var videoContainerView: UIView!
    @IBOutlet weak var button: UIButton!

    override func viewDidLoad() {
        super.viewDidLoad()
        modalPresentationCapturesStatusBarAppearance = true
        
        view.blur(style: .dark)

        applyCorners()
        addVideo()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        HomeRowReminder().setShown()
        PixelKit.fire(Pixel.Event.settingsNextStepsAddAppToDock)
    }

    @IBAction func dismiss() {
        dismiss(animated: true)
    }

    private func applyCorners() {
        for view in [containerView, button] {
            view?.layer.cornerRadius = 5
            view?.layer.masksToBounds = true
        }
    }

    private func addVideo() {
        let horizontalPadding: CGFloat = 16
        let videoController = UIHostingController(rootView: OnboardingView.AddToDockTutorialVideo())
        videoController.view.backgroundColor = .clear
        videoController.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(videoController)
        videoContainerView.addSubview(videoController.view)
        NSLayoutConstraint.activate([
            videoController.view.leadingAnchor.constraint(equalTo: videoContainerView.leadingAnchor, constant: horizontalPadding),
            videoController.view.trailingAnchor.constraint(equalTo: videoContainerView.trailingAnchor, constant: -horizontalPadding),
            videoController.view.topAnchor.constraint(equalTo: videoContainerView.topAnchor),
            videoController.view.bottomAnchor.constraint(equalTo: videoContainerView.bottomAnchor)
        ])
        videoController.didMove(toParent: self)
    }
}
