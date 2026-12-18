//
//  SelectionSkillExecutor.swift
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

import Common
import Foundation

/// Runs a selection action. The context menu takes one, so its clicks can be checked without a window.
@MainActor
protocol SelectionSkillPerforming: AnyObject {
    func perform(_ request: SelectionSkillRequest, text: String, websiteURL: URL?, websiteTitle: String?, source: AIChatSelectionActionSource)
}

/// Runs a selection action through the Duck.ai action that already owns it, so the toolbar and the context menu share
/// the gating, pixels and sidebar handling of the separate context menu items.
@MainActor
final class SelectionSkillExecutor: SelectionSkillPerforming {

    private let summarizer: AIChatSummarizing
    private let translator: AIChatTranslating
    private let selectionContextAttacher: AIChatSelectionContextAttaching
    private let skillRunner: AIChatSelectionSkillRunning
    private let tld: TLD

    init(summarizer: AIChatSummarizing,
         translator: AIChatTranslating,
         selectionContextAttacher: AIChatSelectionContextAttaching,
         skillRunner: AIChatSelectionSkillRunning,
         tld: TLD) {
        self.summarizer = summarizer
        self.translator = translator
        self.selectionContextAttacher = selectionContextAttacher
        self.skillRunner = skillRunner
        self.tld = tld
    }

    /// Runs `request` on `text`, selected on the page at `websiteURL`.
    func perform(_ request: SelectionSkillRequest, text: String, websiteURL: URL?, websiteTitle: String?, source: AIChatSelectionActionSource) {
        switch request {
        case .ask:
            selectionContextAttacher.attach(text: text, url: websiteURL, source: source)
        case .summarize(let prompt):
            summarizer.summarize(AIChatTextSummarizationRequest(text: text, websiteURL: websiteURL, websiteTitle: websiteTitle, source: source,
                                                                prompt: prompt))
        case .translate(let targetLanguage, let sourceLanguage):
            let translation = AIChatTextTranslationRequest(text: text,
                                                           websiteURL: websiteURL,
                                                           websiteTitle: websiteTitle,
                                                           websiteTLD: AIChatTextTranslationRequest.websiteTLD(for: websiteURL, tld: tld),
                                                           sourceLanguage: sourceLanguage,
                                                           source: source)
            translator.translate(translation, into: targetLanguage)
        case .skill(_, let prompt):
            skillRunner.run(prompt: prompt, text: text, url: websiteURL, source: source)
        }
    }
}
