//
//  BookmarksDatabaseSetup.swift
//  DuckDuckGo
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

import AppExtensionTelemetry
import Foundation
import CoreData
import AppEnvironment
import AppTelemetry
import BrowserData
import BrowserDataMigration
import Bookmarks
import Persistence
import Common
import FoundationExtensions
import PixelKit

public extension BoolFileMarker.Name {
    static let hasSuccessfullySetupBookmarksDatabaseBefore = BoolFileMarker.Name(rawValue: "bookmarks-db-setup-successfully-3")
}

struct BookmarksDatabaseSetup {

    enum Result {
        case success
        case failure(Error)
    }

    private let migrationAssertion: BookmarksMigrationAssertion

    init(migrationAssertion: BookmarksMigrationAssertion = BookmarksMigrationAssertion()) {
        self.migrationAssertion = migrationAssertion
    }

    static func makeValidator(counterStore: ThrowingKeyValueStoring? = nil, isBookmarksDBFilePresent: Bool? = false) -> BookmarksStateValidator {
        return BookmarksStateValidator(keyValueStore: UserDefaults.app) { validationError, additionalParams in
            switch validationError {
            case .bookmarksStructureLost:
                var enhancedParams = additionalParams ?? [:]
                
                // Count frequency of structure lost events (temporary debugging, capped at 5 for privacy)
                if let store = counterStore {
                    let currentCount = (try? store.object(forKey: "bookmarks_structure_lost_count") as? Int) ?? 0
                    let newCount = min(currentCount + 1, 5)
                    try? store.set(newCount, forKey: "bookmarks_structure_lost_count")
                    enhancedParams["occurrence-count"] = String(newCount)
                }
                if let isBookmarksDBFilePresent {
                    enhancedParams["is-bookmarks-db-file-present-2"] = String(isBookmarksDBFilePresent)
                }

                PixelKit.fire(Pixel.Event.debugBookmarksStructureLost,
                              frequency: .dailyAndCount,
                              options: .parameters(enhancedParams))
            case .bookmarksStructureNotRecovered:
                PixelKit.fire(Pixel.Event.debugBookmarksStructureNotRecovered, frequency: .dailyAndCount)
            case .bookmarksStructureBroken:
                PixelKit.fire(Pixel.Event.debugBookmarksInvalidRoots,
                              frequency: .dailyAndCount,
                              options: .parameters(additionalParams ?? [:]))
            case .validatorError(let underlyingError):
                let processedErrors = CoreDataErrorsParser.parse(error: underlyingError as NSError)
                PixelKit.fire(Pixel.Event.debugBookmarksValidationFailed,
                              frequency: .legacyDailyAndCount,
                              options: .parameters(processedErrors.errorPixelParameters))
            }
        }
    }

    func loadStoreAndMigrate(bookmarksDatabase: CoreDataStoring,
                             formFactorFavoritesMigrator: BookmarkFormFactorFavoritesMigrating = BookmarkFormFactorFavoritesMigration(),
                             validator: BookmarksStateValidation = Self.makeValidator()) throws {
        let oldFavoritesOrder: [String]?
        do {
            oldFavoritesOrder = try formFactorFavoritesMigrator.getFavoritesOrderFromPreV4Model(
                dbContainerLocation: BookmarksDatabase.defaultDBLocation,
                dbFileURL: BookmarksDatabase.defaultDBFileURL
            )
        } catch {
            throw BookmarksDatabaseError.couldNotGetFavoritesOrder(error)
        }

        let migration = Locked<Swift.Result<Bool, Error>>(wrappedValue: .success(false))
        bookmarksDatabase.loadStore { context, error in
            guard let context = context, error == nil else {
                if let error { migration.wrappedValue = .failure(BookmarksDatabaseError.couldNotPrepareDatabase(error)) }
                return
            }

            // Perform pre-setup/migration validation
            let isMissingStructure = !validator.validateInitialState(context: context, validationError: .bookmarksStructureLost)
            do {
                try self.migrateFromLegacyCoreDataStorageIfNeeded(context)
                migration.wrappedValue = .success(try self.migrateToFormFactorSpecificFavorites(context, oldFavoritesOrder))
            } catch {
                migration.wrappedValue = .failure(error)
                return
            }

            if isMissingStructure {
                _ = validator.validateInitialState(context: context,
                                                   validationError: .bookmarksStructureNotRecovered)
            }

            // Add new migrations and set migrationHappened flag above this comment. Only the last migration is relevant.
            // Also bump the int passed to the assert function below.
        }

        let migrationHappened = try migration.wrappedValue.get()

        // Perform post-setup validation
        let contextForValidation = bookmarksDatabase.makeContext(concurrencyType: .privateQueueConcurrencyType)
        var validationPassed = false
        contextForValidation.performAndWait {
            validationPassed = validator.validateBookmarksStructure(context: contextForValidation)
            repairDeletedFlag(context: contextForValidation)
        }

        // Only mark as successfully setup if validation passed
        if validationPassed {
            BoolFileMarker(name: .hasSuccessfullySetupBookmarksDatabaseBefore)?.mark()
        }

        if migrationHappened {
            do {
                try migrationAssertion.assert(migrationVersion: 1)
            } catch {
                PixelKit.fire(Pixel.Event.bookmarksCouldNotMigrateDatabase.withError(error),
                              frequency: .dailyAndStandard)
                assertionFailure(error.localizedDescription)
            }
        }
    }

    private func repairDeletedFlag(context: NSManagedObjectContext) {
        let stateRepair = BookmarksStateRepair(keyValueStore: UserDefaults.app)
        let status = stateRepair.validateAndRepairPendingDeletionState(in: context)
        switch status {
        case .alreadyPerformed, .noBrokenData:
            break
        case .dataRepaired:
            PixelKit.fire(Pixel.Event.debugBookmarksPendingDeletionFixed)
        case .repairError(let underlyingError):
            let processedErrors = CoreDataErrorsParser.parse(error: underlyingError as NSError)

            PixelKit.fire(Pixel.Event.debugBookmarksPendingDeletionRepairError,
                          frequency: .legacyDailyAndCount,
                          options: .parameters(processedErrors.errorPixelParameters))
        }
    }

    private func migrateToFormFactorSpecificFavorites(_ context: NSManagedObjectContext, _ oldFavoritesOrder: [String]?) throws -> Bool {
        do {
            BookmarkFormFactorFavoritesMigration.migrateToFormFactorSpecificFavorites(byCopyingExistingTo: .mobile,
                                                                                      preservingOrderOf: oldFavoritesOrder,
                                                                                      in: context)
            if context.hasChanges {
                try context.save(onErrorFire: .bookmarksMigrationCouldNotPrepareMultipleFavoriteFolders)
                return true
            }
            return false
        } catch {
            throw BookmarksDatabaseError.couldNotPrepareBookmarksDBStructure(error)
        }
    }

    private func migrateFromLegacyCoreDataStorageIfNeeded(_ context: NSManagedObjectContext) throws {
        let legacyStorage = try LegacyBookmarksCoreDataStorage()
        try legacyStorage?.loadStoreAndCaches()
        try LegacyBookmarksStoreMigration.migrate(from: legacyStorage, to: context)
        legacyStorage?.removeStore()
    }
}

class BookmarksMigrationAssertion {
    
    enum Error: Swift.Error {
        case unexpectedMigration
    }

    let store: KeyValueStoring

    init(store: KeyValueStoring = UserDefaults.app) {
        self.store = store
    }

    var lastGoodVersion: String? {
        get {
            return store.object(forKey: UserDefaultsWrapper<Int>.Key.bookmarksLastGoodVersion.rawValue) as? String
        }
        set {
            store.set(newValue, forKey: UserDefaultsWrapper<Int>.Key.bookmarksLastGoodVersion.rawValue)
        }
    }

    var migrationVersion: Int {
        get {
            return (store.object(forKey: UserDefaultsWrapper<Int>.Key.bookmarksMigrationVersion.rawValue) as? Int) ?? 0
        }
        set {
            store.set(newValue, forKey: UserDefaultsWrapper<Int>.Key.bookmarksMigrationVersion.rawValue)
        }
    }

    // Wanted to use assertions here, but that's trick to test.
    func assert(migrationVersion: Int) throws {
        if migrationVersion != self.migrationVersion {
            // this is a new migration, so save the app version and move on
            self.lastGoodVersion = Bundle.main.releaseVersionNumber
            self.migrationVersion = migrationVersion
            return
        }
        
        PixelKit.fire(Pixel.Event.debugBookmarksMigratedMoreThanOnce, options: .parameters([
            PixelParameters.bookmarksLastGoodVersion: lastGoodVersion ?? ""
        ]))
        
        throw Error.unexpectedMigration
    }
    
}
