//
//  BrowserToolCatalog.swift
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

/// Tools Duck.ai may discover and invoke, after remote-config gating. A disabled tool is absent
/// from discovery and unresolvable by name, so calling it anyway reports `unavailable`.
@MainActor
public final class BrowserToolCatalog {

    private let orderedTools: [any BrowserTool]
    private let toolsByName: [String: any BrowserTool]
    private let clientToolCapabilitiesByName: [String: ClientToolCapability]
    private let configuration: BrowserToolsConfiguration

    /// - Parameter tools: registration order is the order the front end sees, so it stays stable
    ///   across launches rather than following dictionary ordering.
    public init(tools: [any BrowserTool], configuration: BrowserToolsConfiguration,
                capabilities: [ClientToolCapability] = ClientToolCapability.browserTools + [.loadUserSkill]) {
        self.orderedTools = tools
        self.configuration = configuration
        self.toolsByName = Dictionary(tools.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        assert(tools.count == toolsByName.count, "Browser tool names must be unique")
        self.clientToolCapabilitiesByName = Dictionary(uniqueKeysWithValues: capabilities.map { ($0.name, $0) })
    }

    /// Enabled tools, in registration order. Only tools that aren't browser actions remain when the parent feature is off.
    public var enabledTools: [any BrowserTool] {
        orderedTools.filter(isAvailable)
    }

    public var enabledClientToolCapabilities: [ClientToolCapability] {
        let tools = enabledTools.compactMap { clientToolCapabilitiesByName[$0.name] }
        return offersRequestAccess ? tools + [.requestAccess] : tools
    }

    public var clientToolsConfiguration: ClientToolsConfiguration? {
        let capabilities = enabledClientToolCapabilities
        guard !capabilities.isEmpty,
              let configuration = try? ClientToolsConfiguration(capabilities: capabilities),
              ClientToolPayloadLimits.fits(configuration, within: ClientToolPayloadLimits.configBytes) else { return nil }
        return configuration
    }

    /// `requestAccess` is offered only alongside at least one browser action, the only tools it can grant.
    public var offersRequestAccess: Bool {
        configuration.isRequestAccessEnabled && hasBrowserActions
    }

    /// Whether any browser action is enabled. Browser-tools pixels count only these.
    public var hasBrowserActions: Bool {
        enabledTools.contains { $0.isBrowserAction }
    }

    public func tool(for capability: ClientToolCapability) -> (any BrowserTool)? {
        guard clientToolCapabilitiesByName[capability.name] == capability else { return nil }
        return tool(named: capability.name)
    }

    /// Resolves a tool for invocation. `nil` covers an unknown name and a disabled sub-feature
    /// alike — both are `unavailable` to the caller.
    public func tool(named name: String) -> (any BrowserTool)? {
        guard let tool = toolsByName[name], isAvailable(tool) else { return nil }
        return tool
    }

    private func isAvailable(_ tool: any BrowserTool) -> Bool {
        guard tool.isBrowserAction else { return configuration.isToolEnabled(named: tool.name) }
        return configuration.isEnabled && configuration.isToolEnabled(named: tool.name)
    }
}
