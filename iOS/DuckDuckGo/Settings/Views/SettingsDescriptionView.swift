//
//  SettingsDescriptionView.swift
//  DuckDuckGo
//
//  Copyright © 2024 DuckDuckGo. All rights reserved.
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

import SwiftUI
import UIComponents
import DesignResourcesKit
import DesignResourcesKitIcons

struct SettingsDescription {
    let image: Image
    let title: String
    let status: StatusIndicator?
    let explanation: String?

    init(imageName: String, title: String, status: StatusIndicator?, explanation: String?) {
        self.image = Image(imageName)
        self.title = title
        self.status = status
        self.explanation = explanation
    }

    init(image: DesignSystemImage, title: String, status: StatusIndicator?, explanation: String?) {
        self.image = Image(uiImage: image)
        self.title = title
        self.status = status
        self.explanation = explanation
    }
}

// Universal Settings description view
struct SettingsDescriptionView: View {

    let content: SettingsDescription
    @EnvironmentObject var viewModel: SettingsViewModel

    var body: some View {
        VStack(spacing: 8) {
            content.image
                .resizable()
                .scaledToFit()
                .frame(width: 128, height: 96)

            Text(content.title)
                .daxTitle2()
                .multilineTextAlignment(.center)
                .foregroundColor(.init(designSystemColor: .textPrimary))

            if let status = content.status {
                StatusIndicatorView(status: status)
                    .padding(.top, -4)
            }

            if let explanation = content.explanation {
                Text(LocalizedStringKey(explanation))
                    .daxBodyRegular()
                    .multilineTextAlignment(.center)
                    .foregroundColor(.init(designSystemColor: .textSecondary))
                    .tintIfAvailable(Color(designSystemColor: .accentPrimary))
                    .padding(.horizontal, 32)
                    .padding(.top, 8)
            }

            Spacer()
        }
        .listRowInsets(EdgeInsets(top: -12, leading: -12, bottom: -12, trailing: -12))
        .listRowBackground(Color(designSystemColor: .background).edgesIgnoringSafeArea(.all))
        .frame(maxWidth: .infinity)
    }
}
