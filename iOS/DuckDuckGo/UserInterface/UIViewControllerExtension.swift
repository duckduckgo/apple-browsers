//
//  UIViewControllerExtension.swift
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
import AppStatistics
import BrowserDataMigration
import BrowserUtilities

extension UIViewController {

    var isSmall: Bool {
        return view.frame.height <= 568
    }

    var isPad: Bool {
        return UIDevice.current.userInterfaceIdiom == .pad
    }

    @objc func buildActivities() -> [UIActivity] {
        return []
    }

    public func presentShareSheet(withItems activityItems: [Any], fromView sourceView: UIView, atPoint point: CGPoint? = nil, overrideInterfaceStyle: UIUserInterfaceStyle? = nil, widthObserver: AppWidthObserver = .shared, additionalExcludedActivityTypes: [UIActivity.ActivityType] = [], completion: UIActivityViewController.CompletionWithItemsHandler? = nil) {
        let activities = buildActivities()
        let shareController = UIActivityViewController(activityItems: activityItems, applicationActivities: activities)
        shareController.completionWithItemsHandler = completion

        if #available(iOS 26, *), !widthObserver.isLargeWidth {
            // Force the sheet to show on small/phone mode
            //  Not that 'isSmall' above is not used to determine which UI to show on iPad, only in onboarding
            shareController.modalPresentationStyle = .formSheet
        } else {
            // This is the pre iOS 26 default anyway
            shareController.modalPresentationStyle = .automatic
        }

        if let overrideInterfaceStyle {
            shareController.overrideUserInterfaceStyle = overrideInterfaceStyle
        }
        shareController.excludedActivityTypes = Array(Set([.markupAsPDF] + additionalExcludedActivityTypes))
        present(controller: shareController, fromView: sourceView, atPoint: point)
    }

    public func present(controller: UIViewController, fromButtonItem buttonItem: UIBarButtonItem) {
        if let popover = controller.popoverPresentationController {
            popover.barButtonItem = buttonItem
        }
        present(controller, animated: true, completion: nil)
    }

    public func present(controller: UIViewController, fromView sourceView: UIView, atPoint point: CGPoint? = nil) {
        if let popover = controller.popoverPresentationController {
            popover.sourceView = sourceView
            popover.sourceRect = point.map { CGRect(origin: $0, size: .zero) } ?? sourceView.bounds
        }
        present(controller, animated: true, completion: nil)
    }

    public func installChildViewController(_ childController: UIViewController) {
        addChild(childController)
        childController.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        childController.view.frame = view.bounds
        view.addSubview(childController.view)
        childController.didMove(toParent: self)
    }

    var topPresentedViewController: UIViewController {
        var output: UIViewController = self
        while let presented = output.presentedViewController {
            output = presented
        }

        return output
    }
}

extension BrowserDataMigration.Bookmark {

    public func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        guard let url = url else {
            return ""
        }
        return url.removingInternalSearchParameters()
    }

    public func activityViewController(_ activityViewController: UIActivityViewController,
                                       itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        guard let url = url else { return nil }
        return url.removingInternalSearchParameters()
    }

    public func activityViewController(_ activityViewController: UIActivityViewController,
                                       subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        if let title = title, activityType == .mail {
            return title
        } else {
            return ""
        }
    }
}

// Unfortuntely required to make methods available to objc
extension BrowserDataMigration.BookmarkManagedObject: UIActivityItemSource {

    @objc public func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        (self as Bookmark).activityViewControllerPlaceholderItem(activityViewController)
    }

    @objc public func activityViewController(_ activityViewController: UIActivityViewController,
                                             itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        (self as Bookmark).activityViewController(activityViewController, itemForActivityType: activityType)
    }

    @objc public func activityViewController(_ activityViewController: UIActivityViewController,
                                             subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        (self as Bookmark).activityViewController(activityViewController, subjectForActivityType: activityType)
    }
}

extension AppStatistics.Link: UIActivityItemSource {

    public func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        if let localFileURL = localFileURL {
            return localFileURL
        }
        return url.removingInternalSearchParameters()
    }

    public func activityViewController(_ activityViewController: UIActivityViewController,
                                       itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {

        // We don't want to save localPath to favorites or bookmarks
        if let localFileURL = localFileURL,
           activityType != .saveBookmarkInDuckDuckGo,
           activityType != .saveFavoriteInDuckDuckGo {

            return localFileURL
        }
        return url.removingInternalSearchParameters()
    }

    public func activityViewController(_ activityViewController: UIActivityViewController,
                                       subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        if let title = title, activityType == .mail {
            return title
        } else {
            return ""
        }
    }
}
