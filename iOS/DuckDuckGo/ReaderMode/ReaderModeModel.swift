//
//  ReaderModeModel.swift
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

import Foundation
import Combine

// Prototype: every number marked [placeholder] in the handoff doc lives here.
enum ReaderModeConstants {
    static let offerScrollThreshold: CGFloat = 120
    static let offerDuration: TimeInterval = 8
    static let tipDuration: TimeInterval = 4
    static let opensBeforeBadgeEnds = 3
    static let extractionTimeout: TimeInterval = 2
    static let textSizeSteps: [Double] = [0.8, 0.9, 1.0, 1.15, 1.3, 1.5, 1.75]
    static let defaultTextSizeIndex = 2
    static let openingDuration: TimeInterval = 0.28
    static let openingRise: CGFloat = 8
    static let wordsPerMinute = 230
}

/// An article taken from a page, parsed from the extraction script's output.
struct ReaderArticle: Equatable {

    enum Block: Equatable {
        case paragraph(String)
        case heading(String)
        case quote(String)
        case listItem(String)
        case image(URL, caption: String?)
    }

    struct LeadImage: Equatable {
        let url: URL
        let caption: String?
    }

    let url: URL
    let language: String?
    let siteName: String
    let section: String?
    let headline: String
    let standfirst: String?
    let byline: String?
    let minutesToRead: Int
    let leadImage: LeadImage?
    let blocks: [Block]

    /// Returns nil unless the page gave a headline and at least one paragraph.
    init?(json: [String: Any], url: URL) {
        func text(_ key: String) -> String? {
            guard let value = (json[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
            return value
        }
        guard let headline = text("headline") else { return nil }
        let blocks: [Block] = (json["blocks"] as? [[String: Any]] ?? []).compactMap { block in
            let value = (block["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            switch block["type"] as? String {
            case "p" where !value.isEmpty: return .paragraph(value)
            case "h" where !value.isEmpty: return .heading(value)
            case "q" where !value.isEmpty: return .quote(value)
            case "li" where !value.isEmpty: return .listItem(value)
            case "img":
                guard let src = block["src"] as? String, let imageURL = URL(string: src), ["http", "https"].contains(imageURL.scheme) else { return nil }
                return .image(imageURL, caption: value.isEmpty ? nil : value)
            default: return nil
            }
        }
        guard blocks.contains(where: { if case .paragraph = $0 { return true } else { return false } }) else { return nil }

        self.url = url
        self.language = text("language")
        self.siteName = text("siteName") ?? url.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 } ?? url.absoluteString
        self.section = text("section")
        self.headline = headline
        self.standfirst = text("standfirst")
        self.byline = text("byline")
        let words = blocks.reduce(0) { count, block in
            switch block {
            case .paragraph(let value), .heading(let value), .quote(let value), .listItem(let value):
                return count + value.split(whereSeparator: \.isWhitespace).count
            case .image: return count
            }
        }
        self.minutesToRead = max(1, Int((Double(words) / Double(ReaderModeConstants.wordsPerMinute)).rounded(.up)))
        if let src = text("leadImage"), let imageURL = URL(string: src), ["http", "https"].contains(imageURL.scheme) {
            self.leadImage = LeadImage(url: imageURL, caption: text("leadImageCaption"))
        } else {
            self.leadImage = nil
        }
        self.blocks = blocks
    }
}

/// Reader's state for the page a tab shows. Reading is only possible with an article.
enum ReaderPageState: Equatable {
    case unavailable
    case readable
    case reading(ReaderArticle)

    var isReadable: Bool { self != .unavailable }

    var isReading: Bool {
        if case .reading = self { return true }
        return false
    }
}

/// How Reader looks. Shared by every site, kept across launches.
struct ReaderAppearance: Codable, Equatable {

    enum Font: String, Codable, CaseIterable {
        case serif, sansSerif
    }

    enum Theme: String, Codable, CaseIterable {
        case light, dark
    }

    var textSizeIndex: Int
    var font: Font
    var theme: Theme

    var textScale: Double { ReaderModeConstants.textSizeSteps[textSizeIndex] }
    var canMakeTextSmaller: Bool { textSizeIndex > 0 }
    var canMakeTextLarger: Bool { textSizeIndex < ReaderModeConstants.textSizeSteps.count - 1 }
}

/// Reader's app-level values: its look and the once-ever counters.
final class ReaderModeSettings: ObservableObject {

    static let shared = ReaderModeSettings()

    private enum Key {
        static let appearance = "com.duckduckgo.readerMode.appearance"
        static let offerShown = "com.duckduckgo.readerMode.offerShown"
        static let tipShown = "com.duckduckgo.readerMode.tipShown"
        static let menuRowUsed = "com.duckduckgo.readerMode.menuRowUsed"
        static let openCount = "com.duckduckgo.readerMode.openCount"
    }

    private let defaults: UserDefaults

    @Published var appearance: ReaderAppearance? {
        didSet { defaults.set(appearance.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.appearance) }
    }

    var offerShown: Bool {
        get { defaults.bool(forKey: Key.offerShown) }
        set { defaults.set(newValue, forKey: Key.offerShown) }
    }

    var tipShown: Bool {
        get { defaults.bool(forKey: Key.tipShown) }
        set { defaults.set(newValue, forKey: Key.tipShown) }
    }

    var menuRowUsed: Bool {
        get { defaults.bool(forKey: Key.menuRowUsed) }
        set { defaults.set(newValue, forKey: Key.menuRowUsed) }
    }

    var openCount: Int {
        get { defaults.integer(forKey: Key.openCount) }
        set { defaults.set(newValue, forKey: Key.openCount) }
    }

    var showsDiscoveryMark: Bool { openCount < ReaderModeConstants.opensBeforeBadgeEnds }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.appearance = defaults.data(forKey: Key.appearance).flatMap { try? JSONDecoder().decode(ReaderAppearance.self, from: $0) }
    }

    /// The saved look, or one that starts on the app's current mode.
    func resolvedAppearance(appIsDark: Bool) -> ReaderAppearance {
        appearance ?? ReaderAppearance(textSizeIndex: ReaderModeConstants.defaultTextSizeIndex, font: .serif, theme: appIsDark ? .dark : .light)
    }

    func resetForDebug() {
        [Key.appearance, Key.offerShown, Key.tipShown, Key.menuRowUsed, Key.openCount].forEach(defaults.removeObject(forKey:))
        appearance = nil
    }
}
