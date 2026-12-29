//
//  ImageCacheDebugViewController.swift
//  DuckDuckGo
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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

import AppEnvironment
import UIKit
import BrowserData
import BrowserDataMigration
import FaviconCache
import WidgetKit
import Bookmarks
import CoreData
import Persistence
import BrowserServicesKit
import Common
import FoundationExtensions
import Kingfisher
import os.log

class ImageCacheDebugViewController: UITableViewController {

    private let titles = [
        Sections.fireproof: "Fireproof (Fireproof Cache)",
        Sections.tabs: "Tabs (Tabs Cache)"
    ]

    private enum Sections: Int, CaseIterable {
        case fireproof
        case tabs
    }

    private enum Constants {
        static let fireproofCachePath = "com.onevcat.Kingfisher.ImageCache.fireproof"
        static let tabsCachePath = "com.onevcat.Kingfisher.ImageCache.tabs"
    }

    private let tabsModel: TabsModelReading

    private let bookmarksContext: NSManagedObjectContext
    private let fireproofing: Fireproofing
    private let faviconSourcesProvider = DefaultFaviconSourcesProvider()

    private var fireproofFavicons = [String: UIImage]()
    private var tabFavicons = [String: UIImage]()

    private var bookmarks = [String: String]()
    private var logins = [String: String]()
    private var fireproofSites = [String: String]()
    private var tabs = [String: String]()

    init(bookmarksDatabase: CoreDataDatabase, tabsModel: TabsModelReading, fireproofing: Fireproofing) {
        bookmarksContext = bookmarksDatabase.makeContext(concurrencyType: .mainQueueConcurrencyType)
        self.tabsModel = tabsModel
        self.fireproofing = fireproofing
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("Not implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.title = "Image Cache"
        tableView.alwaysBounceVertical = true
        tableView.rowHeight = UITableView.automaticDimension
        tableView.sectionHeaderHeight = 18
        tableView.sectionFooterHeight = 18
        tableView.register(ImageDebugFaviconTableViewCell.self, forCellReuseIdentifier: ImageDebugFaviconTableViewCell.reuseIdentifier)

        let clearCacheItem = UIBarButtonItem(image: UIImage(systemName: "trash")!,
                                             style: .done,
                                             target: self,
                                             action: #selector(presentClearCachePrompt(_:)))
        clearCacheItem.tintColor = .systemRed
        navigationItem.rightBarButtonItem = clearCacheItem

        loadAllFireproofFavicons()
        loadAllTabFavicons()

        loadAllBookmarks()
        loadAllLogins()
        loadAllFireproofSites()
        loadAllTabs()
    }

    private func loadAllFireproofFavicons() {
        guard let cacheUrl = FaviconsCacheType.fireproof.cacheLocation(bookmarksGroupID: BookmarksDatabase.Constants.bookmarksGroupID) else { return }
        let fireproofCacheUrl = cacheUrl.appendingPathComponent(Constants.fireproofCachePath)
        fireproofFavicons = loadFaviconImages(from: fireproofCacheUrl)
    }

    private func loadAllTabFavicons() {
        guard let cacheUrl = FaviconsCacheType.tabs.cacheLocation(bookmarksGroupID: BookmarksDatabase.Constants.bookmarksGroupID) else { return }
        let tabCacheUrl = cacheUrl.appendingPathComponent(Constants.tabsCachePath)
        tabFavicons = loadFaviconImages(from: tabCacheUrl)
    }

    private func loadFaviconImages(from cacheUrl: URL) -> [String: UIImage] {
        let contents = try? FileManager.default.contentsOfDirectory(at: cacheUrl, includingPropertiesForKeys: nil, options: [])

        var favicons = [String: UIImage]()
        for imageUrl in contents ?? [] {
            if let data = (try? Data(contentsOf: imageUrl)) {
                favicons[imageUrl.lastPathComponent] = UIImage(data: data)
            }
        }
        return favicons
    }

    // Access core data directly because this is just a debug view
    private func loadAllBookmarks() {
        let request = BookmarkEntity.fetchRequest()
        request.sortDescriptors = [ .init(keyPath: \BookmarkEntity.title, ascending: true) ]
        request.predicate = .init(format: "isFolder == false")
        request.returnsObjectsAsFaults = false
        let bookmarksAndFavorites = (try? bookmarksContext.fetch(request)) ?? []
        for bookmark in bookmarksAndFavorites {
            if let url = bookmark.urlObject, let imageResource = defaultResource(forDomain: url.host) {
                bookmarks[imageResource.cacheKey] = url.host
            }
        }
    }

    private func loadAllLogins() {
        do {
            let secureVault = try AutofillSecureVaultFactory.makeVault(reporter: SecureVaultReporter())
            let accounts = try secureVault.accounts()
            for account in accounts {
                if let imageResource = defaultResource(forDomain: account.domain) {
                    logins[imageResource.cacheKey] = account.domain
                }
            }
        } catch {
            Logger.general.error("Failed to fetch accounts: \(error.localizedDescription)")
        }
    }

    private func loadAllFireproofSites() {
        let allowedDomains = fireproofing.allowedDomains
        for site in allowedDomains {
            if let imageResource = defaultResource(forDomain: site) {
                fireproofSites[imageResource.cacheKey] = site
            }
        }
    }

    private func loadAllTabs() {
        for tab in tabsModel.tabs {
            if let link = tab.link?.url.host, let imageResource = defaultResource(forDomain: link) {
                tabs[imageResource.cacheKey] = link
            }
        }
    }

    private func defaultResource(forDomain domain: String?) -> KF.ImageResource? {
        return FaviconsHelper.defaultResource(forDomain: domain, sourcesProvider: faviconSourcesProvider)
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        return Sections.allCases.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let section = Sections(rawValue: section) else { return nil }
        return titles[section]
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let cell = tableView.dequeueReusableCell(withIdentifier: ImageDebugFaviconTableViewCell.reuseIdentifier,
                                                       for: indexPath) as? ImageDebugFaviconTableViewCell else {
            fatalError("Could not dequeue cell")
        }

        var detailText: String = ""

        switch Sections(rawValue: indexPath.section) {

        case .fireproof:
            let fireproofFaviconKey = fireproofFavicons.keys.sorted()[indexPath.row]
            cell.faviconImageView.image = fireproofFavicons[fireproofFaviconKey]
            cell.cacheKey.text = "Cache key: \(fireproofFaviconKey)"

            if let bookmark = bookmarks[fireproofFaviconKey] {
                detailText = "*Bookmark:* \(bookmark)\n"
            }
            if let login = logins[fireproofFaviconKey] {
                detailText.append("*Login:* \(login)\n")
            }
            if let fireproofSite = fireproofSites[fireproofFaviconKey] {
                detailText.append("*Fireproof:* \(fireproofSite)\n")
            }

            if detailText.isEmpty {
                detailText = "‼️ Orphaned fireproof favicon\n"
                detailText.append(describe(fireproofFavicons[fireproofFaviconKey]))
                cell.details.attributedText = detailText.attributedStringFromMarkdown(color: .red, lineHeightMultiple: 1.1, fontSize: 14.0)
            } else {
                detailText.append(describe(fireproofFavicons[fireproofFaviconKey]))
                cell.details.attributedText = detailText.attributedStringFromMarkdown(color: .label, lineHeightMultiple: 1.1, fontSize: 14.0)
            }
        case .tabs:
            let tabFaviconKey = tabFavicons.keys.sorted()[indexPath.row]
            cell.faviconImageView.image = tabFavicons[tabFaviconKey]
            cell.cacheKey.text = "Cache key: \(tabFaviconKey)"

            if let tab = tabs[tabFaviconKey] {
                detailText = "*Tab:* \(tab)\n"
                detailText.append(describe(tabFavicons[tabFaviconKey]))
                cell.details.attributedText = detailText.attributedStringFromMarkdown(color: .label, lineHeightMultiple: 1.1, fontSize: 14.0)
            } else {
                detailText = "‼️ Orphaned tab favicon\n"
                detailText.append(describe(tabFavicons[tabFaviconKey]))
                cell.details.attributedText = detailText.attributedStringFromMarkdown(color: .red, lineHeightMultiple: 1.1, fontSize: 14.0)
            }

        default: break
        }

        return cell
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Sections(rawValue: section) {
        case .fireproof: return fireproofFavicons.count
        case .tabs: return tabFavicons.count
        default: return 0
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard let cell = tableView.cellForRow(at: indexPath) as? ImageDebugFaviconTableViewCell else { return }
        share(image: cell.faviconImageView.image, withDetails: cell.details.text ?? "", fromView: cell)
    }

    private func share(image: UIImage?, withDetails details: String, fromView view: UIView) {
        guard let image = image else { return }
        let controller = UIActivityViewController(activityItems: [image], applicationActivities: nil)
        controller.title = details
        if let popover = controller.popoverPresentationController {
            popover.sourceView = view
        }
        present(controller, animated: true)
    }

    private func describe(_ image: UIImage?) -> String {
        guard let image = image else { return "No image" }
        let size = image.size
        return "\(size.width) x \(size.height)"
    }

    @objc
    private func presentClearCachePrompt(_ sender: AnyObject) {
        let alert = UIAlertController(title: "Clear Image Cache?", message: nil, preferredStyle: .actionSheet)

        alert.addAction(UIAlertAction(title: "Clear", style: .destructive, handler: { _ in
            self.clearCacheAndReload()
            WidgetCenter.shared.reloadAllTimelines()
        }))

        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))

        present(alert, animated: true)
    }

    private func clearCacheAndReload() {
        let caches = Favicons.Constants.caches

        caches.values.forEach {
            $0.clearMemoryCache()
            $0.clearDiskCache()
        }

        loadAllFireproofFavicons()
        loadAllTabFavicons()

        DispatchQueue.main.async {
            self.tableView.reloadData()
        }
    }

}

private final class ImageDebugFaviconTableViewCell: UITableViewCell {

    static let reuseIdentifier = "ImageDebugFaviconTableViewCell"

    let faviconImageView = UIImageView()
    let details = UILabel()
    let cacheKey = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        clipsToBounds = true
        preservesSuperviewLayoutMargins = true
        contentView.preservesSuperviewLayoutMargins = true
        contentView.insetsLayoutMarginsFromSafeArea = false

        faviconImageView.contentMode = .scaleAspectFit
        faviconImageView.clipsToBounds = true
        details.font = .preferredFont(forTextStyle: .callout)
        details.numberOfLines = 0
        details.lineBreakMode = .byWordWrapping
        cacheKey.font = .preferredFont(forTextStyle: .footnote)
        cacheKey.numberOfLines = 0

        let faviconAndDetails = UIStackView(arrangedSubviews: [faviconImageView, details])
        faviconAndDetails.alignment = .top
        faviconAndDetails.spacing = 8

        let stack = UIStackView(arrangedSubviews: [faviconAndDetails, cacheKey])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            faviconImageView.widthAnchor.constraint(equalToConstant: 44),
            faviconImageView.heightAnchor.constraint(equalToConstant: 44),
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: margins.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor, constant: -8)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("Not implemented")
    }
}
