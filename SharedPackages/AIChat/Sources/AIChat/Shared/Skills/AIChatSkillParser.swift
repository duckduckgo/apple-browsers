//
//  AIChatSkillParser.swift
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

/// Reads a `SKILL.md` file: front matter between two `---` lines, then the prompt.
///
/// Windows parses the front matter as YAML. This reads only the subset the skill files use: `key: value` lines,
/// one level of nested block, `#` comments, quoted values and comma-separated lists. A file that uses any other
/// YAML is rejected rather than read differently from how Windows reads it.
public enum AIChatSkillParser {

    private static let delimiter = "---"

    /// Top-level keys belong to the Agent Skills format (agentskills.io); ours live in this block so they
    /// can't collide with keys a later version of that format adds.
    static let clientBlock = "duckai"

    /// Named by the Agent Skills format, so it keeps that format's kebab-case and stays top level.
    private static let disableModelInvocationKey = "disable-model-invocation"

    public static func parse(_ content: String) -> AIChatSkill? {
        let lines = content.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == delimiter,
              let closing = lines.indices.dropFirst().first(where: { lines[$0].trimmingCharacters(in: .whitespaces) == delimiter }),
              let fields = FrontMatter(lines: lines[1..<closing]),
              let name = fields.standard["name"],
              let scope = scope(from: fields.client["scope"]) else {
            return nil
        }

        // Without the block the skill is model-only, so it needs no label or order. With it, both are required.
        let label: String
        let order: Int
        if fields.hasClientBlock {
            guard let blockLabel = fields.client["label"], let blockOrder = fields.client["order"].flatMap({ Int($0) }) else { return nil }
            label = blockLabel
            order = blockOrder
        } else {
            label = ""
            order = 0
        }

        // Windows rejects an unreadable value here, so a skill meant to be user-only can't become model-invocable.
        var disableModelInvocation = false
        if fields.topLevelKeys.contains(disableModelInvocationKey) {
            guard let flag = optionalFlag(fields.standard[disableModelInvocationKey]) else { return nil }
            disableModelInvocation = flag
        }

        return AIChatSkill(
            name: name,
            label: label,
            description: fields.standard["description"],
            icon: fields.client["icon"],
            order: order,
            scope: scope,
            jsonLdType: list(fields.client["jsonldtype"]),
            ogType: list(fields.client["ogtype"]),
            domain: list(fields.client["domain"]),
            fallbackOnly: optionalFlag(fields.client["fallbackonly"]) == true,
            disableModelInvocation: disableModelInvocation,
            hasPresentation: fields.hasClientBlock,
            selectionTypes: selectionTypes(from: fields.client["selectiontype"]),
            editable: optionalFlag(fields.client["editable"]),
            condition: fields.client["condition"].map(condition(from:)),
            minLength: optionalLength(fields.client["minlength"]),
            maxLength: optionalLength(fields.client["maxlength"]),
            prompt: lines[(closing + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private static func scope(from raw: String?) -> AIChatSkill.Scope? {
        guard let raw else { return .page }
        return AIChatSkill.Scope(rawValue: raw.lowercased())
    }

    private static func selectionTypes(from raw: String?) -> [SelectionType]? {
        let names = list(raw)
        return names.isEmpty ? nil : names.compactMap(SelectionType.init(parsing:))
    }

    private static func condition(from raw: String) -> AIChatSkill.Condition {
        raw == "differentLanguage" ? .differentLanguage : .unrecognized(raw)
    }

    /// An unreadable value means no restriction rather than a restriction.
    private static func optionalFlag(_ raw: String?) -> Bool? {
        switch raw?.lowercased() {
        case "true", "yes", "on": return true
        case "false", "no", "off": return false
        default: return nil
        }
    }

    /// An unreadable limit means no limit rather than hiding the skill.
    private static func optionalLength(_ raw: String?) -> Int? {
        guard let raw, raw.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(raw)
    }

    private static func list(_ raw: String?) -> [String] {
        (raw ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

private struct FrontMatter {

    private enum Block {
        case none
        case client
        case other
    }

    /// Keys are lowercased: a hand-written `Order:` is better read than silently missing.
    private(set) var standard: [String: String] = [:]
    private(set) var client: [String: String] = [:]
    private(set) var topLevelKeys = Set<String>()
    /// `true` once the `duckai` block holds at least one key.
    private(set) var hasClientBlock = false

    private var block = Block.none
    private var blockIndent: Int?
    private var seenKeys = Set<String>()

    init?(lines: ArraySlice<String>) {
        for line in lines {
            guard read(line) else { return nil }
        }
        // YAML reads an empty `duckai:` as null rather than a block, and Windows rejects that.
        if topLevelKeys.contains(AIChatSkillParser.clientBlock) && !hasClientBlock {
            return nil
        }
    }

    /// `false` rejects the file.
    private mutating func read(_ line: String) -> Bool {
        guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return true }
        let indent = line.prefix { $0 == " " || $0 == "\t" }
        guard !indent.contains("\t") else { return false }
        let text = line.dropFirst(indent.count)
        guard !text.hasPrefix("#") else { return true }
        if !indent.isEmpty, case .other = block { return true }
        guard let (key, value) = Self.keyValue(text) else { return false }
        return indent.isEmpty ? readTopLevel(key, value) : readNested(key, value, indent: indent.count)
    }

    private mutating func readTopLevel(_ key: String, _ value: String) -> Bool {
        guard seenKeys.insert(key).inserted else { return false }
        topLevelKeys.insert(key)
        if value.isEmpty {
            block = key == AIChatSkillParser.clientBlock ? .client : .other
            blockIndent = nil
        } else {
            // A `duckai: value` is a mangled block, not a field.
            guard key != AIChatSkillParser.clientBlock else { return false }
            block = .none
            standard[key] = value
        }
        return true
    }

    private mutating func readNested(_ key: String, _ value: String, indent: Int) -> Bool {
        guard case .client = block else { return false }
        // Deeper lines are a nested value or a wrapped one, neither of which the skill files use.
        guard indent == (blockIndent ?? indent) else { return false }
        blockIndent = indent
        guard seenKeys.insert("duckai." + key).inserted else { return false }
        hasClientBlock = true
        if !value.isEmpty {
            client[key] = value
        }
        return true
    }

    private static func keyValue(_ text: Substring) -> (key: String, value: String)? {
        guard let colon = text.firstIndex(of: ":") else { return nil }
        let afterColon = text[text.index(after: colon)...]
        guard afterColon.isEmpty || afterColon.first == " " else { return nil }
        let key = text[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.isEmpty, let first = key.first, first.isLetter else { return nil }
        guard let value = scalar(afterColon.trimmingCharacters(in: .whitespaces)) else { return nil }
        return (key, value)
    }

    /// `nil` rejects the file: the value uses YAML this doesn't read.
    private static func scalar(_ raw: String) -> String? {
        guard let first = raw.first else { return "" }

        if first == "\"" || first == "'" {
            guard raw.count >= 2, raw.last == first else { return nil }
            let inner = String(raw.dropFirst().dropLast())
            if first == "'" {
                return inner.replacingOccurrences(of: "''", with: "'").trimmingCharacters(in: .whitespaces)
            }
            return inner.contains("\\") ? nil : inner.trimmingCharacters(in: .whitespaces)
        }

        // The space or tab before a value's `#` was trimmed, so the whole value is a comment, as in `key: # note`.
        guard first != "#" else { return "" }
        guard !"[{|>&*!%@`".contains(first), !raw.hasPrefix("- ") else { return nil }
        let comment = raw.range(of: "[ \t]#", options: .regularExpression)
        let plain = (comment.map { String(raw[..<$0.lowerBound]) } ?? raw).trimmingCharacters(in: .whitespaces)
        // YAML rejects a colon that ends an unquoted value or is followed by a space, as in "Note: this" or "Note:".
        guard plain.range(of: ":([ \t]|$)", options: .regularExpression) == nil else { return nil }
        return plain
    }
}
