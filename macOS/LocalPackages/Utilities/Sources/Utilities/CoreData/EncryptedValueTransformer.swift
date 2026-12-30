//
//  EncryptedValueTransformer.swift
//
//  Copyright © 2020 DuckDuckGo. All rights reserved.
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
import CryptoKit

public final class EncryptedValueTransformer<T: NSSecureCoding & NSObject>: ValueTransformer {

    private let encryptionKey: SymmetricKey

    public init(encryptionKey: SymmetricKey) {
        self.encryptionKey = encryptionKey
    }

    public override class func transformedValueClass() -> AnyClass {
        T.self
    }

    public override class func allowsReverseTransformation() -> Bool {
        true
    }

    public override func transformedValue(_ value: Any?) -> Any? {
        guard let castValue = value as? T else {
            assertionFailure("\(String(describing: value)) could not be converted to \(T.self)")
            return nil
        }
        let archivedData: Data
        // if T is Data
        if let data = castValue as? Data {
            archivedData = data
        } else {
            do {
                archivedData = try NSKeyedArchiver.archivedData(withRootObject: castValue, requiringSecureCoding: true)
            } catch {
                assertionFailure("Could not archive value \(castValue): \(error)")
                return nil
            }
        }

        return try? DataEncryption.encrypt(data: archivedData, key: encryptionKey)
    }

    public override func reverseTransformedValue(_ value: Any?) -> Any? {
        guard let data = value as? Data,
              let decryptedData = try? DataEncryption.decrypt(data: data, key: encryptionKey) else { return nil }

        // if T is Data
        if let data = decryptedData as? T {
            return data
        }

        return try? NSKeyedUnarchiver.unarchivedObject(ofClass: T.self, from: decryptedData as Data,
                                                       requiresSecureCoding: true,
                                                       decodingFailurePolicy: .setErrorAndReturn)
    }

    // The transformer name is calculated based on the generic class parameter.
    // For instance, EncryptedValueTransformer<String> would be named "StringTransformer", and should be specified as such in Core Data attributes.
    public static var transformerName: NSValueTransformerName {
        let className = String(describing: T.self)
        return NSValueTransformerName("\(className)Transformer")
    }

    public static func registerTransformer(keyStore: EncryptionKeyStoring) throws {
        registerTransformer(encryptionKey: try keyStore.readKey())
    }

    public static func registerTransformer(encryptionKey: SymmetricKey) {
        let transformer = EncryptedValueTransformer<T>(encryptionKey: encryptionKey)

        ValueTransformer.setValueTransformer(transformer, forName: transformerName)
    }

}
