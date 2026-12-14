//
//  TranslationLanguageNames.swift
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

/// Language names are shown on their own, never inside a sentence: the OS gives them in one form, which many
/// languages can't fit into a sentence.
extension Locale {

    /// "Alemán" for "de" in Spanish. Some languages write names lowercase ("alemán"), but standing alone they start
    /// with a capital. An unknown code shows as is.
    func translationLanguageName(_ code: String) -> String {
        guard let name = localizedString(forIdentifier: code) else { return code }
        return name.prefix(1).uppercased(with: self) + name.dropFirst()
    }

    /// "Spanish → English".
    func translationPairName(source: String, target: String) -> String {
        "\(translationLanguageName(source)) → \(translationLanguageName(target))"
    }
}
