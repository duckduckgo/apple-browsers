//
//  ExperimentCohortView.swift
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

import Foundation
import SwiftUI
import Core
import PrivacyConfig

struct ExperimentCohortView: View {
    @ObservedObject var viewModel: FeatureFlagsSettingViewModel
    let experiment: any FeatureFlagDescribing

    var body: some View {
        List {
#if DEBUG
            enrollmentSections
#else
            Section(header: Text(verbatim: "Default cohort: \(viewModel.defaultExperimentCohort(for: experiment) ?? "None")")) {
                ForEach(viewModel.getCohorts(for: experiment), id: \.self) { cohort in
                    Button {
                        viewModel.setExperimentCohort(for: experiment, cohort: cohort)
                    } label: {
                        HStack {
                            Text(verbatim: cohort)
                            if viewModel.getCurrentCohort(for: experiment) == cohort {
                                Spacer()
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }

            Section {
                Button(role: .destructive, action: {
                    viewModel.resetOverride(for: experiment)
                }, label: {
                    Text(verbatim: "Reset to Default Cohort")
                })
                .disabled(viewModel.getCurrentCohort(for: experiment) == viewModel.defaultExperimentCohort(for: experiment))


            }
#endif
        }
        .navigationTitle(Text(verbatim: "Cohort Selection"))
    }
}

#if DEBUG
private extension ExperimentDebugAction {
    var isDestructive: Bool { self == .removeEnrollment || self == .removeForcedCohort }
}

extension ExperimentCohortView {

    @ViewBuilder
    private var enrollmentSections: some View {
        Section {
            Text(verbatim: "Forced cohort: \(viewModel.forcedCohort(for: experiment) ?? "None")")
            Text(verbatim: "Enrolled cohort: \(viewModel.enrolledCohort(for: experiment) ?? "None")")
        }

        ForEach(viewModel.debugActions(for: experiment), id: \.self) { group in
            Section {
                ForEach(group, id: \.self) { action in
                    Button(role: action.isDestructive ? .destructive : nil) {
                        viewModel.perform(action, for: experiment)
                    } label: {
                        Text(verbatim: action.title)
                    }
                }
            }
        }
    }
}
#endif
