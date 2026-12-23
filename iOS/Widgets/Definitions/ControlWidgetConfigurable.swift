//
//  ControlWidgetConfigurable.swift
//  DuckDuckGo
//
//  Copyright © 2025 DuckDuckGo. All rights reserved.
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

import WidgetKit
import SwiftUI
import AppIntents
import AppEnvironment
import Common

@available(iOS 18, *)
protocol ControlWidgetConfigurable: ControlWidget {
    associatedtype IntentType: AppIntent

    var kind: ControlWidgetKind { get }
    var imageName: String { get }
    var intent: IntentType { get }
}

@available(iOS 18, *)
extension ControlWidgetConfigurable {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: kind.rawValue) {
            ControlWidgetButton(action: intent) {
                Label(String(localized: IntentType.title), image: imageName)
            }
        }
        .displayName(IntentType.title)
    }
}

@available(iOS 18, *)
struct AIChatControlWidget: ControlWidgetConfigurable {
    let kind: ControlWidgetKind = .aiChat
    let imageName: String = "AI-Chat-Symbol"
    let intent = OpenAIChatIntent()

    struct OpenAIChatIntent: AppIntent {
        static var title = LocalizedStringResource(
            "control.widget.duck-ai.title",
            defaultValue: "Duck.ai",
            comment: "Name of the control that opens Duck.ai. Duck.ai is a product name. Shown in Control Center, its controls gallery and the Shortcuts app")
        static var description = IntentDescription(LocalizedStringResource(
            "control.widget.duck-ai.description",
            defaultValue: "Launches Duck.ai from the Control Center.",
            comment: "Description of the action behind the Duck.ai control. Shown in the Shortcuts app"))
        static var openAppWhenRun: Bool = true

        func perform() async throws -> some IntentResult & OpensIntent {
            await OpenedWithIntentSignal.send()
            await EnvironmentValues().openURL(DeepLinks.openAIChat.appendingParameter(name: WidgetSourceType.sourceKey, value: WidgetSourceType.controlCenter.rawValue))
            return .result()
        }
    }
}

@available(iOS 18, *)
struct FireButtonControlWidget: ControlWidgetConfigurable {
    let kind: ControlWidgetKind = .fireButton
    let imageName: String = "FireButton-Symbol"
    let intent = FireButtonIntent()

    struct FireButtonIntent: AppIntent {
        static var title = LocalizedStringResource(
            "control.widget.fire-button.title",
            defaultValue: "Fire Button",
            comment: "Name of the control that clears browsing data. Fire Button is a feature name that stays in English. Shown in Control Center, its controls gallery and the Shortcuts app")
        static var description = IntentDescription(LocalizedStringResource(
            "control.widget.fire-button.description",
            defaultValue: "Instantly delete your browsing history and start a new private search in DuckDuckGo.",
            comment: "Description of the action behind the Fire Button control. Shown in the Shortcuts app"))
        static var openAppWhenRun: Bool = true

        func perform() async throws -> some IntentResult & OpensIntent {
            await OpenedWithIntentSignal.send()
            await EnvironmentValues().openURL(DeepLinks.fireButton)
            return .result()
        }
    }
}

@available(iOS 18, *)
struct SearchControlWidget: ControlWidgetConfigurable {
    let kind: ControlWidgetKind = .search
    let imageName: String = "Search-Symbol"
    let intent = OpenSearchIntent()

    struct OpenSearchIntent: AppIntent {
        static var title = LocalizedStringResource(
            "control.widget.search.title",
            defaultValue: "Search",
            comment: "Name of the control that starts a new search. Shown in Control Center, its controls gallery and the Shortcuts app")
        static var description = IntentDescription(LocalizedStringResource(
            "control.widget.search.description",
            defaultValue: "Start a new search from the Control Center.",
            comment: "Description of the action behind the Search control. Shown in the Shortcuts app"))
        static var openAppWhenRun: Bool = true

        func perform() async throws -> some IntentResult & OpensIntent {
            await OpenedWithIntentSignal.send()
            await EnvironmentValues().openURL(DeepLinks.newSearch)
            return .result()
        }
    }
}

@available(iOS 18, *)
struct PasswordsControlWidget: ControlWidgetConfigurable {
    let kind: ControlWidgetKind = .passwords
    let imageName: String = "Key-Symbol"
    let intent = OpenPasswordsIntent()

    struct OpenPasswordsIntent: AppIntent {
        static var title = LocalizedStringResource(
            "control.widget.passwords.title",
            defaultValue: "Passwords",
            comment: "Name of the control that opens saved passwords. Shown in Control Center, its controls gallery and the Shortcuts app")
        static var description = IntentDescription(LocalizedStringResource(
            "control.widget.passwords.description",
            defaultValue: "Open your passwords from the Control Center.",
            comment: "Description of the action behind the Passwords control. Shown in the Shortcuts app"))
        static var openAppWhenRun: Bool = true

        func perform() async throws -> some IntentResult & OpensIntent {
            await OpenedWithIntentSignal.send()
            await EnvironmentValues().openURL(DeepLinks.openPasswords)
            return .result()
        }
    }
}

@available(iOS 18, *)
struct FavoritesControlWidget: ControlWidgetConfigurable {
    let kind: ControlWidgetKind = .favorites
    let imageName: String = "Favorite-Symbol"
    let intent = OpenFavoritesIntent()

    struct OpenFavoritesIntent: AppIntent {
        static var title = LocalizedStringResource(
            "control.widget.favorites.title",
            defaultValue: "Favorites",
            comment: "Name of the control that opens favorites. Shown in Control Center, its controls gallery and the Shortcuts app")
        static var description = IntentDescription(LocalizedStringResource(
            "control.widget.favorites.description",
            defaultValue: "Open your favorites from the Control Center.",
            comment: "Description of the action behind the Favorites control. Shown in the Shortcuts app"))
        static var openAppWhenRun: Bool = true

        func perform() async throws -> some IntentResult & OpensIntent {
            await OpenedWithIntentSignal.send()
            await EnvironmentValues().openURL(DeepLinks.favorites)
            return .result()
        }
    }
}

@available(iOS 18, *)
struct VoiceSearchControlWidget: ControlWidgetConfigurable {
    let kind: ControlWidgetKind = .voiceSearch
    let imageName: String = "VoiceSearch-Symbol"
    let intent = OpenVoiceSearchIntent()

    struct OpenVoiceSearchIntent: AppIntent {
        static var title = LocalizedStringResource(
            "control.widget.voice-search.title",
            defaultValue: "Voice Search",
            comment: "Name of the control that starts a voice search. Shown in Control Center, its controls gallery and the Shortcuts app")
        static var description = IntentDescription(LocalizedStringResource(
            "control.widget.voice-search.description",
            defaultValue: "Start a new voice search from the Control Center.",
            comment: "Description of the action behind the Voice Search control. Shown in the Shortcuts app"))
        static var openAppWhenRun: Bool = true

        func perform() async throws -> some IntentResult & OpensIntent {
            await OpenedWithIntentSignal.send()
            await EnvironmentValues().openURL(DeepLinks.voiceSearch)
            return .result()
        }
    }
}

@available(iOS 18, *)
struct EmailProtectionControlWidget: ControlWidgetConfigurable {
    let kind: ControlWidgetKind = .email
    let imageName: String = "Email-New-Symbol"
    let intent = EmailProtectionIntent()

    struct EmailProtectionIntent: AppIntent {
        static var title = LocalizedStringResource(
            "control.widget.duck-address.title",
            defaultValue: "Duck Address",
            comment: "Name of the control that generates a private Duck Address (email protection). Duck Address is a feature name. Shown in Control Center, its controls gallery and the Shortcuts app")
        static var description = IntentDescription(LocalizedStringResource(
            "control.widget.duck-address.description",
            defaultValue: "Instantly generate a new private Duck Address from the Control Center.",
            comment: "Description of the action behind the Duck Address control. Shown in the Shortcuts app"))
        static var openAppWhenRun: Bool = true

        func perform() async throws -> some IntentResult & OpensIntent {
            await OpenedWithIntentSignal.send()
            await EnvironmentValues().openURL(DeepLinks.newEmail)
            return .result()
        }
    }
}

@available(iOS 18, *)
struct DuckAIVoiceChatControlWidget: ControlWidgetConfigurable {
    let kind: ControlWidgetKind = .voiceChat
    let imageName: String = "AIVoiceChat-Symbol"
    let intent = OpenVoiceChatIntent()

    struct OpenVoiceChatIntent: AppIntent {
        static var title = LocalizedStringResource(
            "control.widget.duck-ai-voice.title",
            defaultValue: "Duck.ai Voice",
            comment: "Name of the control that starts a Duck.ai voice chat. Shown in Control Center, its controls gallery and the Shortcuts app")
        static var description = IntentDescription(LocalizedStringResource(
            "control.widget.duck-ai-voice.description",
            defaultValue: "Start a voice chat in Duck.ai from the Control Center.",
            comment: "Description of the action behind the Duck.ai Voice control. Shown in the Shortcuts app"))
        static var openAppWhenRun: Bool = true

        func perform() async throws -> some IntentResult & OpensIntent {
            await OpenedWithIntentSignal.send()
            await EnvironmentValues().openURL(DeepLinks.openAIVoiceChat.appendingParameter(name: WidgetSourceType.sourceKey, value: WidgetSourceType.controlCenter.rawValue))
            return .result()
        }
    }
}
