//
//  DataBrokerProtectionAppToAgentInterface.swift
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

import Foundation
import DataBrokerProtectionCore

public enum DataBrokerProtectionAppToAgentInterfaceError: Error {
    case loginItemDoesNotHaveNecessaryPermissions
    case appInWrongDirectory
}

public protocol DataBrokerProtectionAgentAppEvents {
    func profileSaved() async
    func appLaunched() async
}

public protocol DataBrokerProtectionAgentDebugCommands {
    func openBrowser(domain: String)
    func startImmediateOperations(showWebView: Bool)
    func startScheduledOperations(showWebView: Bool)
    func runAllOptOuts(showWebView: Bool)
    func checkForEmailConfirmationData() async
    func runEmailConfirmationOperations(showWebView: Bool) async
    func getDebugMetadata() async -> DBPBackgroundAgentMetadata?
    func startDebugServer() async -> Bool
    func stopDebugServer()
}

/// Requests the main app sends over IPC to the background agent, which owns the assisted opt-out attempts and their windows.
public protocol DataBrokerProtectionAgentAssistedOptOutCommands {
    func getAssistedOptOuts() async -> AssistedOptOutList?
    /// Sent when the user edits their profile or removes a match on the dashboard, so the agent rebuilds the list of brokers that need them.
    func assistedOptOutDataDidChange()
    func startAssistedOptOut(id: String)
}

/// Scheduled jobs (price, stock and reminder watches). The request and reply are JSON-encoded `ScheduledTasksRequest` and `ScheduledTasksResponse`.
public protocol DataBrokerProtectionAgentScheduledTasksCommands {
    func handleScheduledTasksRequest(_ request: Data) async -> Data?
}

public extension DataBrokerProtectionAgentScheduledTasksCommands {
    func handleScheduledTasksRequest(_ request: Data) async -> Data? { nil }
}

public protocol DataBrokerProtectionAppToAgentInterface: AnyObject, DataBrokerProtectionAgentAppEvents, DataBrokerProtectionAgentDebugCommands,
                                                         DataBrokerProtectionAgentAssistedOptOutCommands, DataBrokerProtectionAgentScheduledTasksCommands {

}
