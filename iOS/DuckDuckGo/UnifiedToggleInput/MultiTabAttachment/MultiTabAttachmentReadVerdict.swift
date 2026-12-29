//
//  MultiTabAttachmentReadVerdict.swift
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

import AIChat
import Foundation

/// What a tab's attach-time read means for its chip. A tab document goes through the same file checks as a picked PDF.
enum MultiTabAttachmentReadVerdict: Equatable {
    case keep(document: AIChatAttachmentValidator.FileDescriptor?)
    case reject(message: String)
    case rejectUnreadable(PageContextExtractionOutcome.FailureReason)
    case rejectTooLarge
    /// A newer read or Send's retry decides.
    case pending

    @MainActor
    static func evaluate(_ result: MultiTabAttachmentCollectionResult, policy: UTIAttachmentPolicy) async -> Self {
        switch result {
        case .cancelled, .timedOut:
            return .pending
        case .tooLarge:
            return .rejectTooLarge
        case .empty:
            return .rejectUnreadable(.emptyContent)
        case .failed:
            return .rejectUnreadable(.deserializeFailed)
        case .unavailable:
            // The tab or its web view went away, or it never loaded.
            return .rejectUnreadable(.noWebView)
        case .collected(let context):
            let pdf = AIChatPageContextData.pdfMIMEType
            guard context.mimeType == pdf, policy.attachmentLimits != nil,
                  policy.model?.supportedFileTypes.contains(pdf) == true else { return .keep(document: nil) }
            let document = await documentDescriptor(base64: context.data ?? "")
            if let error = policy.fileValidationError(for: document) {
                return .reject(message: error.message)
            }
            return .keep(document: document)
        }
    }

    static func documentDescriptor(base64: String) async -> AIChatAttachmentValidator.FileDescriptor {
        await Task.detached(priority: .userInitiated) {
            let pdf = AIChatPageContextData.pdfMIMEType
            let data = Data(base64Encoded: base64) ?? Data()
            let inspection = AIChatPDFInspector.inspect(data: data, mimeType: pdf)
            return AIChatAttachmentValidator.FileDescriptor(mimeType: pdf, fileSizeBytes: data.count,
                                                            pageCount: inspection.pageCount, isEncrypted: inspection.isEncrypted)
        }.value
    }
}
