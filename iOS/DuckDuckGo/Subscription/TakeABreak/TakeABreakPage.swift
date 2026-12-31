//
//  TakeABreakPage.swift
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

enum TakeABreakPage {

    case reasons
    case schedule(accessEndDate: Date?)
    case cancel(months: Int, accessEndDate: Date?, includesReminder: Bool)

    static let messageHandlerName = "takeABreak"

    enum Action: String {
        case takeABreak
        case oneMonth
        case twoMonths
        case threeMonths
        case skipReminder
        case requestCancellation

        var months: Int? {
            switch self {
            case .oneMonth: 1
            case .twoMonths: 2
            case .threeMonths: 3
            case .takeABreak, .skipReminder, .requestCancellation: nil
            }
        }
    }

    var html: String {
        switch self {
        case .reasons:
            Self.document(title: "Help us understand your main reason for leaving",
                          message: "",
                          list: [
                            Self.button("Want to take a break?<small>We can remind you when it's time to come back</small>", action: .takeABreak),
                            Self.button("Technical issues", action: .requestCancellation),
                            Self.button("Found a better subscription", action: .requestCancellation),
                            Self.button("Not satisfied with features", action: .requestCancellation),
                            Self.button("Want to switch plans", action: .requestCancellation),
                            Self.button("Not clear what's included", action: .requestCancellation),
                            Self.button("Too expensive", action: .requestCancellation),
                            Self.button("Don't use it enough", action: .requestCancellation),
                            Self.button("Other", action: .requestCancellation)
                          ],
                          buttons: [
                            Self.button("Skip &amp; Cancel Subscription", action: .requestCancellation, style: "destructive")
                          ])
        case .schedule(let accessEndDate):
            Self.document(title: "Want to take a break?",
                          message: "Your break starts when your access ends\(accessEndDate.map { " on \(Self.format($0))" } ?? ""). We can remind you when it's time to come back.",
                          buttons: [
                            Self.button(Self.durationTitle(months: 1), action: .oneMonth),
                            Self.button(Self.durationTitle(months: 2), action: .twoMonths),
                            Self.button(Self.durationTitle(months: 3), action: .threeMonths),
                            Self.button("Skip &amp; Cancel", action: .skipReminder, style: "destructive")
                          ])
        case .cancel(let months, let accessEndDate, let includesReminder):
            Self.document(title: "See you after your \(months)-month break",
                          message: Self.cancelMessage(months: months, accessEndDate: accessEndDate, includesReminder: includesReminder),
                          buttons: [
                            Self.button("Cancel Subscription", action: .requestCancellation, style: "destructive")
                          ])
        }
    }

    static func reminderTime(months: Int, accessEndDate: Date?) -> String {
        guard let accessEndDate, let fireDate = TakeABreakReminder.fireDate(months: months, accessEndDate: accessEndDate) else {
            return "\(duration(months: months)) after your access ends"
        }
        return "on \(format(fireDate))"
    }

    private static func cancelMessage(months: Int, accessEndDate: Date?, includesReminder: Bool) -> String {
        let accessEnd = accessEndDate.map(format) ?? "the end of your billing period"
        let reminder = includesReminder ? " We'll remind you \(reminderTime(months: months, accessEndDate: accessEndDate))." : ""
        return "Next, cancel with Apple. You'll keep access until \(accessEnd).\(reminder) Your plan won't restart automatically."
    }

    private static func format(_ date: Date) -> String {
        date.formatted(date: .long, time: .omitted)
    }

    private static func duration(months: Int) -> String {
        months == 1 ? "1 month" : "\(months) months"
    }

    private static func durationTitle(months: Int) -> String {
        "\(duration(months: months)) (\(months) min for testing in debug)"
    }

    private static func button(_ title: String, action: Action, style: String = "") -> String {
        """
        <button class="\(style)" onclick="\(script(for: action))">\(title)</button>
        """
    }

    private static func script(for action: Action) -> String {
        let takeABreak = "webkit.messageHandlers.\(messageHandlerName).postMessage('\(action.rawValue)');"
        let requestCancellation = """
        webkit.messageHandlers.\(SubscriptionPagesUserScript.context).postMessage({\
        context: '\(SubscriptionPagesUserScript.context)', \
        featureName: '\(SubscriptionPagesUseSubscriptionFeatureConstants.featureName)', \
        method: 'requestCancellation', params: {}});
        """
        switch action {
        case .requestCancellation: return requestCancellation
        case .skipReminder: return takeABreak + requestCancellation
        case .takeABreak, .oneMonth, .twoMonths, .threeMonths: return takeABreak
        }
    }

    private static func document(title: String, message: String, list: [String] = [], buttons: [String]) -> String {
        """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root { color-scheme: light dark; }
        * { box-sizing: border-box; }
        body {
            display: flex; flex-direction: column; justify-content: space-between;
            min-height: 100vh; margin: 0; padding: 48px 24px 40px;
            font-family: -apple-system, sans-serif; text-align: center;
            background: #fff; color: #111;
        }
        h1 { margin: 0 0 12px; font-size: 28px; }
        p { margin: 0; font-size: 17px; line-height: 1.4; }
        button {
            display: block; width: 100%; margin-top: 16px; padding: 22px;
            border: 1px solid #ddd; border-radius: 20px;
            background: #fafafa; color: inherit; font: 600 18px -apple-system, sans-serif;
        }
        button:active { opacity: 0.6; }
        button.destructive { border-color: #c73f45; background: #c73f45; color: #fff; }
        .list { margin-top: 28px; border: 1px solid #ddd; border-radius: 20px; overflow: hidden; }
        .list:empty { display: none; }
        .list button {
            margin: 0; padding: 16px 24px; border-width: 0 0 1px; border-radius: 0;
            font-weight: 400; font-size: 17px; text-align: left;
        }
        .list button:last-child { border-bottom: 0; }
        small { display: block; margin-top: 4px; font-size: 14px; opacity: 0.6; }
        @media (prefers-color-scheme: dark) {
            body { background: #1c1c1c; color: #fff; }
            button, .list { border-color: #444; background: #2a2a2a; }
        }
        </style>
        </head>
        <body>
        <div><h1>\(title)</h1><p>\(message)</p><div class="list">\(list.joined())</div></div>
        <div>\(buttons.joined(separator: "\n"))</div>
        </body>
        </html>
        """
    }
}
