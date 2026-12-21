//
//  PreferencesAIChatUsageSection.swift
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

import AIChat
import Combine
import DesignResourcesKit
import DesignResourcesKitIcons
import PreferencesUI_macOS
import Subscription
import SwiftUI

@MainActor
final class AIChatUsageModel: ObservableObject {

    @Published private(set) var usage: AIChatUsage?

    private let usageProvider: AIChatUsageProviding
    private let isSubscriber: () async -> Bool
    private var signOutCount = 0
    private var signOutCancellable: AnyCancellable?

    init(usageProvider: AIChatUsageProviding, isSubscriber: @escaping () async -> Bool, notificationCenter: NotificationCenter = .default) {
        self.usageProvider = usageProvider
        self.isSubscriber = isSubscriber
        signOutCancellable = notificationCenter.publisher(for: .accountDidSignOut)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.signOutCount += 1
                self?.usage = nil
            }
    }

    convenience init() {
        let subscriptionManager = NSApp.delegateTyped.subscriptionManager
        self.init(usageProvider: AIChatUsageService(baseURL: AIChatModelsService.baseURL(forChatURL: AIChatRemoteSettings().aiChatURL),
                                                    accessTokenProvider: subscriptionManager),
                  isSubscriber: { await Self.isDuckAISubscriber(subscriptionManager) })
    }

    func refresh() async {
        // A cancelled refresh may finish after a newer one, and a refresh may finish after a sign-out,
        // so neither may overwrite what is shown now.
        let signOutCount = signOutCount
        let isSubscriber = await isSubscriber()
        guard !Task.isCancelled, signOutCount == self.signOutCount else { return }
        guard isSubscriber else {
            usage = nil
            return
        }
        let usage = try? await usageProvider.fetchUsage()
        guard !Task.isCancelled, signOutCount == self.signOutCount else { return }
        self.usage = usage
    }

    static func isDuckAISubscriber(_ subscriptionManager: any SubscriptionManager) async -> Bool {
        guard let subscription = try? await subscriptionManager.getSubscription(), subscription.isActive else { return false }
        return subscription.tier == .plus || subscription.tier == .pro
    }

    /// Rounds like Duck.ai: up to whole days from one day on, otherwise up to whole hours (at least 1h until it resets).
    static func resetsInText(resetsAt: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let remaining = resetsAt.timeIntervalSince(now)
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.unitsStyle = .abbreviated
        let duration: DateComponents
        if remaining <= 0 {
            formatter.allowedUnits = [.hour]
            duration = DateComponents(hour: 0)
        } else if remaining >= 24 * 3600 {
            formatter.allowedUnits = [.day]
            duration = DateComponents(day: Int((remaining / (24 * 3600)).rounded(.up)))
        } else {
            formatter.allowedUnits = [.hour]
            duration = DateComponents(hour: max(1, Int((remaining / 3600).rounded(.up))))
        }
        return String(format: UserText.aiChatUsageResetsIn, formatter.string(from: duration) ?? "")
    }
}

struct AIChatUsageSection: View {

    @ObservedObject private var themeManager: ThemeManager = NSApp.delegateTyped.themeManager
    let usage: AIChatUsage

    var body: some View {
        PreferencePaneSection(UserText.aiChatUsageSectionTitle) {
            TextMenuItemCaption(UserText.aiChatUsageSectionCaption)
            HStack(spacing: 12) {
                Image(nsImage: DesignSystemImages.Glyphs.Size16.hourglass)
                    .foregroundColor(color(.iconsPrimary))
                HStack(alignment: .top, spacing: 24) {
                    if let daily = usage.daily {
                        meter(UserText.aiChatUsageDailyLimit, daily, id: "daily")
                    }
                    if let weekly = usage.weekly {
                        meter(UserText.aiChatUsageWeeklyLimit, weekly, id: "weekly")
                    }
                }
            }
            .localModelCard(palette: themeManager.designColorPalette)
        }
    }

    private func meter(_ title: String, _ meter: AIChatUsage.Meter, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundColor(color(.textPrimary))
                Spacer(minLength: 8)
                Text(String(format: UserText.aiChatUsagePercentUsed, meter.percentUsed.formatted(.percent)))
                    .font(.system(size: 13))
                    .foregroundColor(color(.textSecondary))
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(color(.controlsFillPrimary))
                    Capsule().fill(color(.accentPrimary))
                        .frame(width: geometry.size.width * CGFloat(meter.percentUsed) / 100)
                }
            }
            .frame(height: 4)
            Text(AIChatUsageModel.resetsInText(resetsAt: meter.resetsAt))
                .font(.system(size: 11))
                .foregroundColor(color(.textSecondary))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("Preferences.AIChat.usage.\(id)")
    }

    private func color(_ color: DesignSystemColor) -> Color {
        Color(designSystemColor: color, palette: themeManager.designColorPalette)
    }
}
