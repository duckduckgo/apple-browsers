//
//  ConfigurationURLDebugViewController.swift
//  DuckDuckGo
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

import UIKit
import Core
import Configuration
import DesignResourcesKit
import DesignResourcesKitIcons

final class ConfigurationURLDebugViewController: UITableViewController {

    enum Sections: Int, CaseIterable {
        case customURLs
    }

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .long
        return formatter
    }()

    private weak var viewModel: DebugScreensViewModel?
    
    private var configurationItems: [DebugScreensViewModel.ConfigurationItem] {
        return viewModel?.getConfigurationItems() ?? []
    }

    init(viewModel: DebugScreensViewModel) {
        self.viewModel = viewModel
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("Not implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        navigationItem.title = "Configuration URLs"
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Reset All", style: .plain, target: self, action: #selector(resetAll))
        tableView.alwaysBounceVertical = true
        tableView.rowHeight = UITableView.automaticDimension
        tableView.sectionHeaderHeight = 18
        tableView.sectionFooterHeight = 18
        tableView.register(ConfigurationURLTableViewCell.self, forCellReuseIdentifier: ConfigurationURLTableViewCell.reuseIdentifier)
#if DEBUG
        NotificationCenter.default.addObserver(self, selector: #selector(reloadURLs), name: LiveDebugSetting.didChange, object: nil)
#endif
    }

    @objc private func reloadURLs() {
        tableView.reloadData()
    }

    @objc private func resetAll() {
        viewModel?.resetAllCustomURLs()
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        Sections.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Sections(rawValue: section) {
        case .customURLs: return configurationItems.count
        case nil: return 0
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = configurationItems[indexPath.row]
        guard let cell = tableView.dequeueReusableCell(withIdentifier: ConfigurationURLTableViewCell.reuseIdentifier,
                                                       for: indexPath) as? ConfigurationURLTableViewCell else {
            fatalError("Failed to dequeue cell")
        }
        
        configureCell(cell, for: item, at: indexPath)
        return cell
    }
    
    private func configureCell(_ cell: ConfigurationURLTableViewCell, for item: DebugScreensViewModel.ConfigurationItem, at indexPath: IndexPath) {
        cell.title.text = item.title
        cell.subtitle.text = viewModel?.getURL(for: item.configuration) ?? ""
        cell.subtitle.textColor = viewModel?.getCustomURL(for: item.configuration) != nil ? UIColor(designSystemColor: .accentPrimary) : .label
        
        if let lastUpdate = viewModel?.getLastConfigurationUpdateDate() {
            cell.ternary.text = dateFormatter.string(from: lastUpdate)
        } else {
            cell.ternary.text = "-"
        }

        cell.refresh.addAction(UIAction(identifier: UIAction.Identifier("refreshConfiguration")) { [weak self] _ in
            self?.fetchConfiguration(for: item, at: indexPath)
        }, for: .primaryActionTriggered)

        cell.trash.addAction(UIAction(identifier: UIAction.Identifier("resetCustomURL")) { [weak self] _ in
            self?.resetCustomURL(for: item, at: indexPath)
        }, for: .primaryActionTriggered)
    }
    
    private func fetchConfiguration(for item: DebugScreensViewModel.ConfigurationItem, at indexPath: IndexPath) {
        viewModel?.fetchConfiguration(for: item.configuration) { [weak self] _ in
            self?.tableView.reloadRows(at: [indexPath], with: .automatic)
        }
    }
    
    private func resetCustomURL(for item: DebugScreensViewModel.ConfigurationItem, at indexPath: IndexPath) {
        viewModel?.setCustomURL(nil, for: item.configuration)
        tableView.reloadRows(at: [indexPath], with: .automatic)
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let item = configurationItems[indexPath.row]
        presentCustomURLAlert(for: item)
    }

    override func tableView(_ tableView: UITableView,
                            contextMenuConfigurationForRowAt indexPath: IndexPath,
                            point: CGPoint) -> UIContextMenuConfiguration? {
        let item = configurationItems[indexPath.row]
        guard let customURL = viewModel?.getCustomURL(for: item.configuration) else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let copy = UIAction(title: UserText.actionCopy, image: DesignSystemImages.Glyphs.Size24.copy) { _ in
                UIPasteboard.general.string = customURL
            }
            return UIMenu(children: [copy])
        }
    }

    private func presentCustomURLAlert(for item: DebugScreensViewModel.ConfigurationItem) {
        let alert = UIAlertController(title: item.title, message: "Provide custom URL", preferredStyle: .alert)
        alert.addTextField { textField in
            textField.placeholder = "Enter custom URL"
        }
        
        let cancelAction = UIAlertAction(title: "Cancel", style: .cancel) { _ in
            self.tableView.reloadData()
        }
        alert.addAction(cancelAction)

        if viewModel?.getCustomURL(for: item.configuration) != nil {
            let resetAction = UIAlertAction(title: "Reset to default URL", style: .default) { _ in
                self.viewModel?.setCustomURL(nil, for: item.configuration)
                self.tableView?.reloadData()
            }
            alert.addAction(resetAction)
        }

        let submitAction = UIAlertAction(title: "Override", style: .default) { _ in
            let urlString = alert.textFields?.first?.text
            let customURL = urlString.flatMap { URL(string: $0) }
            self.viewModel?.setCustomURL(customURL, for: item.configuration)
            
            // Trigger fetch for the updated configuration
            self.viewModel?.fetchConfiguration(for: item.configuration) { _ in
                self.tableView.reloadData()
            }
        }
        alert.addAction(submitAction)
        
        let indexPath = IndexPath(row: configurationItems.firstIndex { $0.configuration == item.configuration } ?? 0, section: Sections.customURLs.rawValue)
        let cell = self.tableView.cellForRow(at: indexPath)!
        present(controller: alert, fromView: cell)
    }
}

private final class ConfigurationURLTableViewCell: UITableViewCell {

    static let reuseIdentifier = "ConfigurationURLTableViewCell"

    let title = UILabel()
    let subtitle = UILabel()
    let refresh = UIButton(type: .system)
    let trash = UIButton(type: .system)
    let ternary = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)

        clipsToBounds = true
        preservesSuperviewLayoutMargins = true
        contentView.preservesSuperviewLayoutMargins = true
        contentView.insetsLayoutMarginsFromSafeArea = false

        title.font = .systemFont(ofSize: 17)
        title.numberOfLines = 0
        title.lineBreakMode = .byWordWrapping
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.numberOfLines = 0
        subtitle.lineBreakMode = .byCharWrapping
        ternary.font = .systemFont(ofSize: 12)

        refresh.setImage(DesignSystemImages.Glyphs.Size24.reload, for: .normal)
        refresh.setContentCompressionResistancePriority(.required, for: .horizontal)
        var trashConfiguration = UIButton.Configuration.plain()
        trashConfiguration.image = DesignSystemImages.Glyphs.Size16.trash
        trash.configuration = trashConfiguration
        trash.setContentCompressionResistancePriority(.required, for: .horizontal)

        let labels = UIStackView(arrangedSubviews: [title, subtitle, ternary])
        labels.axis = .vertical
        labels.spacing = 4

        let buttons = UIStackView(arrangedSubviews: [refresh, trash])
        let stack = UIStackView(arrangedSubviews: [labels, buttons])
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        let margins = contentView.layoutMarginsGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            stack.topAnchor.constraint(equalTo: margins.topAnchor),
            stack.bottomAnchor.constraint(equalTo: margins.bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("Not implemented")
    }
}
