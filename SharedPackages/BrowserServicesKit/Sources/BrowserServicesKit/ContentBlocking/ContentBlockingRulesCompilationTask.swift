//
//  ContentBlockingRulesCompilationTask.swift
//
//  Copyright © 2022 DuckDuckGo. All rights reserved.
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
import FoundationExtensions
import Foundation
import WebKit
import TrackerRadarKit
import os.log

extension ContentBlockerRulesManager {

    internal struct CompilationResult {
        let compiledRulesList: WKContentRuleList
        let model: ContentBlockerRulesSourceModel
        let resultType: ResultType
        let performanceInfo: PerformanceInfo?

        struct PerformanceInfo {
            let compilationTime: TimeInterval
            let iterationCount: Int

            // default iterationCount = 1 for successful compilation on one try
                init(compilationTime: TimeInterval, iterationCount: Int = 1) {
                    self.compilationTime = compilationTime
                    self.iterationCount = iterationCount
                }
        }

        enum ResultType {
            case cacheLookup
            case rulesCompilation
        }
    }

    /**
     Encapsulates compilation steps for a single Task
     */
    internal class CompilationTask {
        typealias Completion = (_ task: CompilationTask, _ success: Bool) -> Void

        let workQueue: DispatchQueue
        let rulesList: ContentBlockerRulesList
        let sourceManager: ContentBlockerRulesSourceManager
        var isCompleted: Bool { result != nil || compilationImpossible }
        private(set) var compilationImpossible = false
        private(set) var result: CompilationResult?
        private(set) var compilationStartTime: TimeInterval?

        init(workQueue: DispatchQueue,
             rulesList: ContentBlockerRulesList,
             sourceManager: ContentBlockerRulesSourceManager) {
            self.workQueue = workQueue
            self.rulesList = rulesList
            self.sourceManager = sourceManager
        }

        func start(ignoreCache: Bool = false, completionHandler: @escaping Completion) {
            self.workQueue.async {
                guard let model = self.sourceManager.makeModel() else {
                    Logger.contentBlocking.log("❌ compilation impossible")
                    self.compilationImpossible = true
                    completionHandler(self, false)
                    return
                }

                self.compilationStartTime = CACurrentMediaTime()

                guard !ignoreCache else {
                    Logger.contentBlocking.log("❗️ ignoring cache")
                    self.workQueue.async {
                        self.compile(model: model, completionHandler: completionHandler)
                    }
                    return
                }

                // Delegate querying to main thread - crashes were observed in background.
                DispatchQueue.main.async {
                    let identifier = model.rulesIdentifier.stringValue
                    Logger.contentBlocking.debug("Lookup CBR with \(identifier, privacy: .public)")

                    WKContentRuleListStore.default()?.lookUpContentRuleList(forIdentifier: identifier) { ruleList, _ in
                        if let ruleList = ruleList {
                            Logger.contentBlocking.log("🟢 CBR loaded from cache: \(self.rulesList.name, privacy: .public)")
                            self.compilationSucceeded(with: ruleList,
                                                      model: model,
                                                      resultType: .cacheLookup,
                                                      completionHandler: completionHandler)
                        } else {
                            self.workQueue.async {
                                self.compile(model: model, completionHandler: completionHandler)
                            }
                        }
                    }
                }
            }
        }

        private func compilationSucceeded(with compiledRulesList: WKContentRuleList,
                                          model: ContentBlockerRulesSourceModel,
                                          resultType: CompilationResult.ResultType,
                                          completionHandler: @escaping Completion) {
            workQueue.async {
                self.result = self.getCompilationResult(ruleList: compiledRulesList,
                                                        model: model,
                                                        resultType: resultType)
                completionHandler(self, true)
            }
        }

        private func compilationFailed(for model: ContentBlockerRulesSourceModel,
                                       with error: Error,
                                       completionHandler: @escaping Completion) {
            workQueue.async {
                Logger.contentBlocking.error("❌ Failed to compile \(self.rulesList.name, privacy: .public) rules \(error.localizedDescription, privacy: .public)")

                // Retry after marking failed state in the source
                self.sourceManager.compilationFailed(for: model, with: error)

                if let newModel = self.sourceManager.makeModel() {
                    self.compile(model: newModel, completionHandler: completionHandler)
                } else {
                    self.compilationImpossible = true
                    completionHandler(self, false)
                }
            }
        }

        private func compile(model: ContentBlockerRulesSourceModel,
                             completionHandler: @escaping Completion) {
            Logger.contentBlocking.log("Starting CBR compilation for \(self.rulesList.name, privacy: .public)")

            // Surrogates are served by the embedded web extension's redirect rules, so the content blocker must not block them.
            // Not yet gated on the embedded extension being available.
            let builder = ContentBlockerRulesBuilder(trackerData: model.tds, unblockSurrogateRules: true)
            let rules = builder.buildRules(withExceptions: model.unprotectedSites,
                                           andTemporaryUnprotectedDomains: model.tempList,
                                           andTrackerAllowlist: model.allowList)

            let data: Data
            do {
                data = try JSONEncoder().encode(rules)
            } catch {
                Logger.contentBlocking.error("❌ Failed to encode content blocking rules \(self.rulesList.name, privacy: .public)")
                compilationFailed(for: model, with: error, completionHandler: completionHandler)
                return
            }

            let ruleList = String(data: data, encoding: .utf8)!
            DispatchQueue.main.async {
                WKContentRuleListStore.default().compileContentRuleList(forIdentifier: model.rulesIdentifier.stringValue,
                                                                        encodedContentRuleList: ruleList) { ruleList, error in

                    if let ruleList = ruleList {
                        Logger.contentBlocking.log("🟢 CBR compilation for \(self.rulesList.name, privacy: .public) succeeded")
                        self.compilationSucceeded(with: ruleList,
                                                  model: model,
                                                  resultType: .rulesCompilation,
                                                  completionHandler: completionHandler)
                    } else if let error = error {
                        self.compilationFailed(for: model, with: error, completionHandler: completionHandler)
                    } else {
                        assertionFailure("Rule list has not been returned properly by the engine")
                    }
                }
            }
        }

        func getCompilationResult(ruleList: WKContentRuleList,
                                  model: ContentBlockerRulesSourceModel,
                                  resultType: CompilationResult.ResultType) -> CompilationResult {
            let compilationTime = self.compilationStartTime.map { CACurrentMediaTime() - $0 }

            let perfInfo = compilationTime.map {
                CompilationResult.PerformanceInfo(compilationTime: $0,
                                                  iterationCount: getCompilationIterationCount())
            }

            return CompilationResult(compiledRulesList: ruleList,
                                            model: model,
                                            resultType: resultType,
                                     performanceInfo: perfInfo)

        }

        func getCompilationIterationCount() -> Int {
            guard let brokenSources = sourceManager.brokenSources else {
                // if none of the sources are broken, we do 1 successful iteration and do not do any retries
                return 1
            }

            let identifiers = [
                brokenSources.allowListIdentifier,
                brokenSources.tempListIdentifier,
                brokenSources.unprotectedSitesIdentifier,
                brokenSources.tdsIdentifier
            ]

            // Add one to account for the first compilation aside from any retries
            return (identifiers.compactMap { $0 }.count) + 1
        }

    }

}
