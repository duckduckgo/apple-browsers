//
//  ScheduledTaskPageParser.swift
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

/// What the hidden web view reads off a page: the raw JSON-LD scripts and the `<meta>` tags.
struct ScheduledTaskPageSnapshot: Codable, Equatable {
    var jsonLD: [String]
    var meta: [String: String]
}

struct ScheduledTaskObservation: Equatable {
    var price: Double?
    var currency: String?
    var inStock: Bool?
}

/// Reads price and stock from schema.org Product and Offer JSON-LD, falling back to Open Graph product meta tags.
enum ScheduledTaskPageParser {

    static func observation(from snapshot: ScheduledTaskPageSnapshot) -> ScheduledTaskObservation {
        var offers: [[String: Any]] = []
        for script in snapshot.jsonLD {
            guard let data = script.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) else { continue }
            collectOffers(in: json, into: &offers)
        }

        var observation = ScheduledTaskObservation()
        for offer in offers {
            if observation.price == nil {
                observation.price = parsePrice(offer["price"]) ?? parsePrice(offer["lowPrice"])
                if observation.price != nil { observation.currency = offer["priceCurrency"] as? String }
            }
            if observation.inStock == nil {
                observation.inStock = parseAvailability(offer["availability"] as? String)
            }
        }

        let meta = snapshot.meta
        if observation.price == nil {
            observation.price = parsePrice(meta["product:price:amount"] ?? meta["og:price:amount"])
            observation.currency = meta["product:price:currency"] ?? meta["og:price:currency"]
        }
        if observation.inStock == nil {
            observation.inStock = parseAvailability(meta["product:availability"] ?? meta["og:availability"])
        }
        return observation
    }

    static func parsePrice(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, !(value is Bool) { return number.doubleValue }
        guard var text = value as? String else { return nil }
        text = text.filter { $0.isNumber || $0 == "." || $0 == "," }
        if text.contains(".") {
            text = text.replacingOccurrences(of: ",", with: "")
        } else if let comma = text.lastIndex(of: ","), text.distance(from: comma, to: text.endIndex) == 3 {
            text = text.replacingOccurrences(of: ",", with: ".")
        } else {
            text = text.replacingOccurrences(of: ",", with: "")
        }
        return Double(text)
    }

    static func parseAvailability(_ value: String?) -> Bool? {
        guard let value = value?.lowercased().replacingOccurrences(of: " ", with: "") else { return nil }
        if value.contains("outofstock") || value.contains("soldout") || value.contains("discontinued") { return false }
        if value.contains("instock") || value.contains("limitedavailability") { return true }
        return nil
    }

    private static func collectOffers(in json: Any, into offers: inout [[String: Any]]) {
        if let array = json as? [Any] {
            array.forEach { collectOffers(in: $0, into: &offers) }
        } else if let object = json as? [String: Any] {
            let types = typeNames(of: object)
            if types.contains("Offer") || types.contains("AggregateOffer") {
                offers.append(object)
            }
            for (key, child) in object where key != "@context" {
                collectOffers(in: child, into: &offers)
            }
        }
    }

    private static func typeNames(of object: [String: Any]) -> [String] {
        if let type = object["@type"] as? String { return [type] }
        return (object["@type"] as? [String]) ?? []
    }
}

/// Turns what the page showed into the run's result.
enum ScheduledTaskEvaluator {

    static func evaluate(_ task: ScheduledTask, observation: ScheduledTaskObservation) -> (outcome: ScheduledTask.LastRun.Outcome, summary: String) {
        switch task.kind {
        case .reminder:
            return (.conditionMet, task.title)
        case .prompt:
            return (.ok, "Ready to run")
        case .priceWatch:
            guard let price = observation.price else { return (.failed, "No price found on the page") }
            let shown = format(price, currency: observation.currency ?? task.currency)
            guard let target = task.targetPrice else { return (.ok, "Price is \(shown)") }
            return price <= target ? (.conditionMet, "Price dropped to \(shown)") : (.ok, "Price is \(shown)")
        case .stockWatch:
            guard let inStock = observation.inStock else { return (.failed, "No stock status found on the page") }
            return inStock ? (.conditionMet, "Back in stock") : (.ok, "Out of stock")
        }
    }

    private static func format(_ price: Double, currency: String?) -> String {
        let number = String(format: "%.2f", price)
        return currency.map { "\(number) \($0)" } ?? number
    }
}
