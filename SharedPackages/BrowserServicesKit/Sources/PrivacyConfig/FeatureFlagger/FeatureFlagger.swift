//
//  FeatureFlagger.swift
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
import Common
import FoundationExtensions
import Combine

/// This protocol defines a common interface for feature flags managed by FeatureFlagger.
///
/// It should be implemented by the feature flag type in client apps.
///
public protocol FeatureFlagDescribing: CaseIterable {

    /// Returns a string representation of the flag, suitable for persisting the flag state to disk.
    var rawValue: String { get }

    /// The default value of the feature flag when no remote privacy config definition exists.
    ///
    /// This determines who sees the flag when it has not been configured remotely:
    /// - `.disabled` — off for everyone
    /// - `.internalOnly` — on for internal users only
    /// - `.internalOnlyWithCohort` — on for internal users only, with a fallback cohort
    /// - `.enabled` — on for everyone
    ///
    /// This is NOT to be used by the apps themselves, only the internal FeatureFlagger logic.
    var defaultValue: FeatureFlagDefaultValue { get }

    /// Return `true` here if a flag can be locally overridden.
    ///
    /// Local overriding mechanism requires passing `FeatureFlagOverriding` instance to
    /// the `FeatureFlagger`. Then it will handle all feature flags that return `true` for
    /// this property.
    ///
    /// > Note: Local feature flag overriding is gated by the internal user flag and has no effect
    ///   as long as internal user flag is off.
    var supportsLocalOverriding: Bool { get }

    /// Defines the source of the feature flag, which corresponds to
    /// where the final flag value should come from.
    ///
    /// Example client implementation:
    ///
    /// ```
    /// public enum FeatureFlag: FeatureFlagDescribing {
    ///    case sync
    ///    case duckPlayer
    ///    case myInternalFeature
    ///
    ///    var defaultValue: FeatureFlagDefaultValue {
    ///        switch self {
    ///        case .sync:            return .disabled
    ///        case .duckPlayer:      return .enabled
    ///        case .myInternalFeature: return .internalOnly
    ///        }
    ///    }
    ///
    ///    var source: FeatureFlagSource {
    ///        switch self {
    ///        case .sync:
    ///            return .disabled
    ///        case .duckPlayer:
    ///            return .remoteReleasable(DuckPlayerSubfeature.enableDuckPlayer)
    ///        case .myInternalFeature:
    ///            // Defaults to internal-only, but can be promoted via remote config
    ///            return .remoteReleasable(MacOSBrowserConfigSubfeature.intentionallyLocalOnlySubfeatureForTests)
    ///        }
    ///    }
    /// }
    /// ```
    var source: FeatureFlagSource { get }

    /// Defines the type of cohort associated with the feature flag, if any.
    ///
    /// This property allows feature flags to define and associate with specific cohorts,
    /// which are groups of users categorized for experimentation or feature rollouts.
    ///
    /// - Returns: A type conforming to `FeatureFlagCohortDescribing`, or `nil` if no cohort is associated
    ///   with the feature flag.
    ///
    /// ### Example:
    /// For a feature flag with cohorts like "control" and "treatment":
    ///
    /// ```
    /// public enum ExampleFeatureFlag: FeatureFlagDescribing {
    ///     case experimentalFeature
    ///
    ///     var cohortType: (any FeatureFlagCohortDescribing.Type)? {
    ///         return ExampleCohort.self
    ///     }
    ///
    ///     public enum ExampleCohort: String, FeatureFlagCohortDescribing {
    ///         case control
    ///         case treatment
    ///     }
    /// }
    /// ```
    ///
    /// If `cohortType` is `nil`, the feature flag does not have associated cohorts.
    var cohortType: (any FeatureFlagCohortDescribing.Type)? { get }
}

/// A protocol that defines a set of cohorts for feature flags.
///
/// Cohorts represent groups of users categorized for A/B testing. Each cohort has a unique identifier (`CohortID`).
///
/// Types conforming to `FeatureFlagCohortDescribing` must be an `enum`, conform to
/// `CaseIterable`, and use a `RawValue` of type `CohortID` (typically a `String`).
///
/// ## Usage
///
/// To define cohorts for a feature flag, create an `enum` conforming to `FeatureFlagCohortDescribing`:
///
/// ```swift
/// public enum ExampleCohort: String, FeatureFlagCohortDescribing {
///     case control
///     case treatment
/// }
/// ```
///
/// These cohorts can then be associated with feature flags to segment users into different
/// groups for experimentation:
///
/// ```swift
/// public enum ExampleFeatureFlag: FeatureFlagDescribing {
///     case newUI
///
///     var cohortType: (any FeatureFlagCohortDescribing.Type)? {
///         return ExampleCohort.self
///     }
/// }
/// ```
///
/// ## Provided Utility Methods
///
/// - `cohort(for rawValue: CohortID) -> Self?`: Retrieves the cohort instance from its raw value.
/// - `cohorts: [Self]`: Returns an array of all defined cohorts.
public protocol FeatureFlagCohortDescribing: CaseIterable, RawRepresentable where RawValue == CohortID {}

public extension FeatureFlagCohortDescribing {
    static func cohort(for rawValue: CohortID) -> Self? {
        return Self.allCases.first { $0.rawValue == rawValue }
    }
    static var cohorts: [Self] {
        return Array(Self.allCases)
    }
}

/// Defines the default value of a feature flag when no remote definition exists.
///
/// This decouples "who sees the flag by default" from "where the flag value comes from" (its source),
/// allowing a flag to ship with `.internalOnly` default while being promotable via remote config
/// without a code change.
public enum FeatureFlagDefaultValue {
    /// Feature is disabled by default
    case disabled
    /// Feature is enabled by default only for internal users
    case internalOnly
    /// Feature is enabled by default only for internal users, with a cohort
    case internalOnlyWithCohort(any FeatureFlagCohortDescribing)
    /// Feature is enabled by default for all users
    case enabled
}

public enum FeatureFlagSource {
    /// Completely disabled in all configurations
    case disabled

    /// Toggled remotely using PrivacyConfiguration for all users
    case remoteReleasable(any PrivacySubfeature)
}

public protocol FeatureFlagger: AnyObject {
    var internalUserDecider: InternalUserDecider { get }

    /// Local feature flag overriding mechanism.
    ///
    /// This property is optional and if kept as `nil`, local overrides
    /// are not in use. Local overrides are only ever considered if a user
    /// is internal user.
    var localOverrides: FeatureFlagLocalOverriding? { get }

    /// Publisher that fires whenever any feature flag value may have changed.
    ///
    /// This publisher fires when:
    /// - The privacy configuration is updated (`PrivacyConfigurationManager.updatesPublisher`)
    /// - A local override is toggled or cleared
    ///
    /// Use this publisher to react to feature flag changes and update UI or behavior accordingly.
    ///
    /// ## Example:
    /// ```swift
    /// featureFlagger.updatesPublisher
    ///     .sink { [weak self] in
    ///         self?.updateFeatureState()
    ///     }
    ///     .store(in: &cancellables)
    /// ```
    var updatesPublisher: AnyPublisher<Void, Never> { get }

    /// Called from app features to determine whether a given feature is enabled.
    ///
    /// Feature Flag's `source` is checked to determine if the flag should be toggled.
    /// If feature flagger provides overrides mechanism (`localOverrides` is not `nil`)
    /// and the user is internal, local overrides is checked first and if present,
    /// returned as flag value.
    ///
    /// > Note: Setting `allowOverride` to `false` skips checking local overrides. This can be used
    ///   when the non-overridden feature flag value is required.
    ///
    func isFeatureOn<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowOverride: Bool) -> Bool

    /// Retrieves or attempts to assign a cohort for a feature flag if the feature is enabled.
    ///
    /// This method checks whether the feature flag is active based on its source configuration.
    /// If the flag is enabled and supports cohorts, it returns the assigned cohort if one exists.
    /// Otherwise, it attempts to resolve and assign the appropriate cohort from the available options.
    ///
    /// If local overrides are enabled (`allowOverride = true`) and the user is internal, the overridden
    /// cohort is returned before any other logic is applied. With `enrollForcedCohorts`, the overridden
    /// cohort is enrolled for real instead, whatever `allowOverride` is.
    ///
    /// ## Behavior:
    /// - **For `.disabled` flags**: Returns `nil`.
    /// - **For `.remoteReleasable` flags**:
    ///   - If the feature is a subfeature, resolves its cohort using `resolveCohort(_ subfeature:)`.
    ///   - If no cohort is assigned yet, attempts to assign one from the available cohorts.
    ///   - Falls back to the cohort specified in `.internalOnlyWithCohort(...)` `defaultValue` when the feature is missing from remote config.
    ///
    /// > **Note**: If `allowOverride` is `false`, local overrides are ignored.
    ///
    /// ## Example:
    /// ```swift
    /// if let cohort = featureFlagger.resolveCohort(for: .newUI) as? ExampleCohort {
    ///     switch cohort {
    ///     case .treatment:
    ///         print("treatment")
    ///     case .control:
    ///         print("control")
    ///     }
    /// }
    /// ```
    ///
    /// In this example, `ExampleCohort` is the cohort type associated with the `.newUI` feature flag.
    /// The switch statement handles the assigned cohort values accordingly.
    ///
    /// - Parameter featureFlag: The feature flag for which to retrieve or assign a cohort.
    /// - Parameter allowOverride: Whether local overrides should be considered.
    /// - Returns: The assigned `FeatureFlagCohortDescribing` instance if the feature is enabled, or `nil` otherwise.
    func resolveCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowOverride: Bool) -> (any FeatureFlagCohortDescribing)?

    /// Retrieves the cohort already assigned to a feature flag, without assigning one if none exists.
    ///
    /// Unlike `resolveCohort(for:allowOverride:)`, this method never assigns a new cohort: if the device has
    /// not already been enrolled in the experiment, it returns `nil` rather than triggering enrollment. Use it
    /// for read-only checks of the current cohort (e.g. driving behaviour for an already-enrolled user).
    ///
    /// If local overrides are enabled (`allowOverride = true`) and the user is internal, the overridden
    /// cohort is returned before any other logic is applied. With `enrollForcedCohorts`, the overridden
    /// cohort is enrolled for real instead, whatever `allowOverride` is.
    ///
    /// > **Note**: If `allowOverride` is `false`, local overrides are ignored.
    ///
    /// - Parameter featureFlag: The feature flag for which to retrieve the assigned cohort.
    /// - Parameter allowOverride: Whether local overrides should be considered.
    /// - Returns: The assigned `FeatureFlagCohortDescribing` instance if one has already been assigned, or `nil` otherwise.
    func assignedCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowOverride: Bool) -> (any FeatureFlagCohortDescribing)?

    /// Retrieves all active experiments currently assigned to the user.
    ///
    /// This method iterates over the experiments stored in the `ExperimentManager` and checks their state
    /// against the current `PrivacyConfiguration`. If an experiment's state is enabled or disabled due to
    /// a target mismatch, and its assigned cohort matches the resolved cohort, it is considered active.
    ///
    /// - Returns: A dictionary of active experiments where the key is the experiment's subfeature ID,
    ///   and the value is the associated `ExperimentData`.
    ///
    /// - Behavior:
    ///   1. Fetches all enrolled experiments from the `ExperimentManager`.
    ///   2. For each experiment:
    ///      - Retrieves its state from the `PrivacyConfiguration`.
    ///      - Validates its assigned cohort using `resolveCohort` in the `ExperimentManager`.
    ///   3. If the experiment passes validation, it is added to the result dictionary.
    ///
    var allActiveExperiments: Experiments { get }
}

public extension FeatureFlagger {
    /// Called from app features to determine whether a given feature is enabled.
    ///
    /// Feature Flag's `source` is checked to determine if the flag should be toggled.
    /// If feature flagger provides overrides mechanism (`localOverrides` is not `nil`)
    /// and the user is internal, local overrides is checked first and if present,
    /// returned as flag value.
    ///
    func isFeatureOn<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> Bool {
        isFeatureOn(for: featureFlag, allowOverride: true)
    }

    /// Called from app features to determine the cohort for a given feature, if enabled.
    ///
    /// Feature Flag's `source` is checked to determine if the flag is enabled. If the feature
    /// flagger provides an overrides mechanism (`localOverrides` is not `nil`) and the user
    /// is internal, local overrides are checked first and, if present, returned as the cohort.
    ///
    func resolveCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> (any FeatureFlagCohortDescribing)? {
        resolveCohort(for: featureFlag, allowOverride: true)
    }

    /// Called from app features to read the already-assigned cohort for a given feature, if any.
    ///
    /// Convenience wrapper that considers local overrides for internal users (`allowOverride = true`). Like
    /// `assignedCohort(for:allowOverride:)`, it never assigns a new cohort — it returns `nil` when the device
    /// is not already enrolled.
    ///
    func assignedCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> (any FeatureFlagCohortDescribing)? {
        assignedCohort(for: featureFlag, allowOverride: true)
    }
}

public class DefaultFeatureFlagger: FeatureFlagger {

    public let internalUserDecider: InternalUserDecider
    private let allowOverrides: () -> Bool
    public let privacyConfigManager: PrivacyConfigurationManaging
    private let experimentManager: ExperimentCohortsManaging?
    public let localOverrides: FeatureFlagLocalOverriding?
    /// Whether a forced cohort enrolls for real at the app's trigger, firing enrollment and metric pixels.
    public let enrollForcedCohorts: Bool
    private let forcedCohortSubfeatureIDs: () -> Set<SubfeatureID>

    private let updatesSubject = PassthroughSubject<Void, Never>()
    private var cancellables = Set<AnyCancellable>()

    public var updatesPublisher: AnyPublisher<Void, Never> {
        updatesSubject.eraseToAnyPublisher()
    }

    public init(
        internalUserDecider: InternalUserDecider,
        privacyConfigManager: PrivacyConfigurationManaging,
        experimentManager: ExperimentCohortsManaging?
    ) {
#if DEBUG
        let allowDefaultFeatureFlaggerInTests = ProcessInfo.processInfo.environment["TESTS_FEATUREFLAGGER_MODE"] == "1"
        assert(![.unitTests, .integrationTests, .xcPreviews].contains(AppVersion.runType) || allowDefaultFeatureFlaggerInTests, {
            "Use MockFeatureFlagger instead in unit tests or previews:\n" + Thread.callStackSymbols.description
        }())
#endif

        self.internalUserDecider = internalUserDecider
        self.privacyConfigManager = privacyConfigManager
        self.experimentManager = experimentManager
        self.localOverrides = nil
        self.allowOverrides = { false }
        self.enrollForcedCohorts = false
        self.forcedCohortSubfeatureIDs = { [] }

        setupPublishers()
    }

    public init<Flag: FeatureFlagDescribing>(
        internalUserDecider: InternalUserDecider,
        privacyConfigManager: PrivacyConfigurationManaging,
        localOverrides: FeatureFlagLocalOverriding,
        /// Allows to define custom behavior for allowing overrides.
        ///
        /// By default, overrides are allowed only for internal users. A custom closure can be injected
        /// here to allow feature flag overriding in other situations (e.g. for UI testing).
        allowOverrides: (() -> Bool)? = nil,
        experimentManager: ExperimentCohortsManaging?,
        /// Debug builds only, where pixels are dry run. Otherwise a forced cohort is returned without enrolling.
        enrollForcedCohorts: Bool = false,
        for: Flag.Type,
        clearOverridesForNonInternalUser: Bool
    ) {
 #if DEBUG
        let allowDefaultFeatureFlaggerInTests = ProcessInfo.processInfo.environment["TESTS_FEATUREFLAGGER_MODE"] == "1"
        assert(![.unitTests, .integrationTests, .xcPreviews].contains(AppVersion.runType) || allowDefaultFeatureFlaggerInTests, {
            "Use MockFeatureFlagger instead in unit tests or previews:\n" + Thread.callStackSymbols.description
        }())
 #endif

        self.internalUserDecider = internalUserDecider
        self.privacyConfigManager = privacyConfigManager
        self.localOverrides = localOverrides
        let allowOverrides = allowOverrides ?? { internalUserDecider.isInternalUser }
        self.allowOverrides = allowOverrides
        self.experimentManager = experimentManager
        self.enrollForcedCohorts = enrollForcedCohorts
        self.forcedCohortSubfeatureIDs = {
            guard enrollForcedCohorts, allowOverrides() else { return [] }
            return Set(Flag.allCases.compactMap { flag in
                guard flag.cohortType != nil, case .remoteReleasable(let subfeature) = flag.source,
                      localOverrides.experimentOverride(for: flag) != nil else { return nil }
                return subfeature.rawValue
            })
        }
        localOverrides.featureFlagger = self
        localOverrides.experimentManager = enrollForcedCohorts ? experimentManager : nil

        // Clear all overrides if not an internal user
        if clearOverridesForNonInternalUser && !internalUserDecider.isInternalUser {
            localOverrides.clearAllOverrides(for: Flag.self)
        }

        setupPublishers()
    }

    private func setupPublishers() {
        // Subscribe to privacy config updates
        privacyConfigManager.updatesPublisher
            .sink { [weak self] in
                self?.updatesSubject.send()
            }
            .store(in: &cancellables)

        // Subscribe to local override changes if available
        // We use reflection to check if the handler provides publishers
        if let overrides = localOverrides,
           let handler = overrides.actionHandler as? any FeatureFlagLocalOverridesPublisherProviding {
            handler.overrideDidChangePublisher
                .sink { [weak self] in
                    self?.updatesSubject.send()
                }
                .store(in: &cancellables)
        }
    }

    public func isFeatureOn<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowOverride: Bool) -> Bool {
        if allowOverride, allowOverrides(), let localOverride = localOverrides?.override(for: featureFlag) {
            return localOverride
        }
        switch featureFlag.source {
        case .disabled:
            return false
        case .remoteReleasable(let subfeature):
            return isEnabled(subfeature, defaultValue: resolveDefault(featureFlag.defaultValue))
        }
    }

    public var allActiveExperiments: Experiments {
        guard let enrolledExperiments = experimentManager?.experiments else { return [:] }
        var activeExperiments = [String: ExperimentData]()
        let config = privacyConfigManager.privacyConfig
        let forcedSubfeatureIDs = forcedCohortSubfeatureIDs()

        for (subfeatureID, experimentData) in enrolledExperiments {
            // Forced enrollments stay active whatever the remote state.
            if forcedSubfeatureIDs.contains(subfeatureID) {
                activeExperiments[subfeatureID] = experimentData
                continue
            }
            let state = config.stateFor(subfeatureID: subfeatureID, parentFeatureID: experimentData.parentID)
            guard state == .enabled || state == .disabled(.targetDoesNotMatch) else { continue }
            let cohorts = config.cohorts(subfeatureID: subfeatureID, parentFeatureID: experimentData.parentID) ?? []
            let experimentSubfeature = ExperimentSubfeature(parentID: experimentData.parentID, subfeatureID: subfeatureID, cohorts: cohorts)

            if experimentManager?.resolveCohort(for: experimentSubfeature, allowCohortAssignment: false) == experimentData.cohortID {
                activeExperiments[subfeatureID] = experimentData
            }
        }
        return activeExperiments
    }

    public func resolveCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowOverride: Bool) -> (any FeatureFlagCohortDescribing)? {
        // Check for local overrides
        if !enrollForcedCohorts, allowOverride, allowOverrides(), let localOverride = localOverrides?.experimentOverride(for: featureFlag) {
            return featureFlag.cohortType?.cohorts.first { $0.rawValue == localOverride }
        }

        // Handle feature cohort sources
        return handleCohortResolutionBasedOnSources(for: featureFlag, allowCohortAssignment: true)
    }

    public func assignedCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag,
                                                            allowOverride: Bool) -> (any FeatureFlagCohortDescribing)? {
        // Check for local overrides
        if !enrollForcedCohorts, allowOverride, allowOverrides(), let localOverride = localOverrides?.experimentOverride(for: featureFlag) {
            return featureFlag.cohortType?.cohorts.first { $0.rawValue == localOverride }
        }
        return handleCohortResolutionBasedOnSources(for: featureFlag, allowCohortAssignment: false)
    }

    private func handleCohortResolutionBasedOnSources<Flag: FeatureFlagDescribing>(for featureFlag: Flag, allowCohortAssignment: Bool) -> (any FeatureFlagCohortDescribing)? {
        switch featureFlag.source {
        case .disabled:
            // No subfeature to enroll under, so a forced cohort is returned as is.
            guard let forcedCohort = forcedCohort(for: featureFlag) else { return nil }
            return featureFlag.cohortType?.cohort(for: forcedCohort)
        case .remoteReleasable(let subfeature):
            if let forcedCohort = forcedCohort(for: featureFlag) {
                let cohorts = privacyConfigManager.privacyConfig.cohorts(subfeatureID: subfeature.rawValue, parentFeatureID: subfeature.parent.rawValue)
                let experiment = ExperimentSubfeature(parentID: subfeature.parent.rawValue, subfeatureID: subfeature.rawValue,
                                                      cohorts: cohorts ?? [], forcedCohort: forcedCohort)
                return experimentManager?.resolveCohort(for: experiment, allowCohortAssignment: allowCohortAssignment)
                    .flatMap { featureFlag.cohortType?.cohort(for: $0) }
            }
            if let resolvedCohortID = resolveCohort(subfeature.rawValue, parentID: subfeature.parent.rawValue, allowCohortAssignment: allowCohortAssignment) {
                return featureFlag.cohortType?.cohort(for: resolvedCohortID)
            }
            // Fall back to defaultValue cohort ONLY when feature is missing from remote config
            if case .internalOnlyWithCohort(let cohort) = featureFlag.defaultValue,
               internalUserDecider.isInternalUser,
               isFeatureMissingFromRemoteConfig(subfeature) {
                return cohort
            }
            return nil
        }
    }

    private func forcedCohort<Flag: FeatureFlagDescribing>(for featureFlag: Flag) -> CohortID? {
        guard enrollForcedCohorts, allowOverrides() else { return nil }
        return localOverrides?.experimentOverride(for: featureFlag)
    }

    private func isFeatureMissingFromRemoteConfig(_ subfeature: any PrivacySubfeature) -> Bool {
        let config = privacyConfigManager.privacyConfig
        return config.stateFor(subfeatureID: subfeature.rawValue, parentFeatureID: subfeature.parent.rawValue) == .disabled(.featureMissing)
    }

    public func resolveCohort(_ subfeatureID: SubfeatureID, parentID: ParentFeatureID, allowCohortAssignment: Bool = true) -> CohortID? {
        let config = privacyConfigManager.privacyConfig
        let featureState = config.stateFor(subfeatureID: subfeatureID, parentFeatureID: parentID)
        let cohorts = config.cohorts(subfeatureID: subfeatureID, parentFeatureID: parentID)
        let experiment = ExperimentSubfeature(parentID: parentID, subfeatureID: subfeatureID, cohorts: cohorts ?? [])
        switch featureState {
        case .enabled:
            return experimentManager?.resolveCohort(for: experiment, allowCohortAssignment: allowCohortAssignment)
        case .disabled(.targetDoesNotMatch):
            return experimentManager?.resolveCohort(for: experiment, allowCohortAssignment: false)
        default:
            return nil
        }
    }

    private func resolveDefault(_ defaultValue: FeatureFlagDefaultValue) -> Bool {
        switch defaultValue {
        case .disabled:
            return false
        case .internalOnly, .internalOnlyWithCohort:
            return internalUserDecider.isInternalUser
        case .enabled:
            return true
        }
    }

    private func isEnabled(_ subfeature: any PrivacySubfeature, defaultValue: Bool) -> Bool {
        return privacyConfigManager.privacyConfig.isSubfeatureEnabled(subfeature, defaultValue: defaultValue)
    }
}
