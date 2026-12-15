//
//  OfflineGameViewController.swift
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

import OfflineGames
import UIKit
import WebKit

/// Shows the games list full screen. Done dismisses it, then calls `onClose`; present it inside a
/// navigation controller so Done has a bar to sit in.
final class OfflineGameViewController: UIViewController {

    var onClose: (() -> Void)?
    private let dataStore: WKWebsiteDataStore

    /// `dataStore` is the presenting tab's, so games in Fire mode keep what they save only in memory.
    init(dataStore: WKWebsiteDataStore) {
        self.dataStore = dataStore
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = UserText.offlineGamesTitle
        // The games' canvas colour, so nothing flashes before the page draws.
        view.backgroundColor = UIColor(red: 0x1c / 255, green: 0x1c / 255, blue: 0x1c / 255, alpha: 1)
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.dismiss(animated: true, completion: self.onClose)
        })

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.setURLSchemeHandler(OfflineGamesSchemeHandler(), forURLScheme: OfflineGame.indexURL.scheme!)
        let webView = WKWebView(frame: view.bounds, configuration: configuration)
        webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        webView.isOpaque = false
        webView.backgroundColor = view.backgroundColor
        view.addSubview(webView)
        webView.load(URLRequest(url: OfflineGame.indexURL))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The games page is always dark, so the bar must be too, whatever the system theme.
        navigationController?.overrideUserInterfaceStyle = .dark
    }
}
