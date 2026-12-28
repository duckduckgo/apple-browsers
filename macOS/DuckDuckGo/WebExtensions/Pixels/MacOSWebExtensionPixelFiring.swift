//
//  MacOSWebExtensionPixelFiring.swift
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

import PixelKit
import PrivacyConfig
import WebExtensions

enum WebExtensionPixel: PixelKit.Event {

    private static let extensionParameterKey = "extension"
    private static let outcomeParameterKey = "outcome"

    // MARK: - Chrome Web Store Updates

    case updateCheck(extension: WebExtensionPixelExtension, outcome: WebExtensionUpdateCheckOutcome)
    case updateDownloadFailed(extension: WebExtensionPixelExtension, outcome: String)
    case updateVerificationFailed(extension: WebExtensionPixelExtension, outcome: String)
    case updateVerified(extension: WebExtensionPixelExtension)
    case updateApplied(extension: WebExtensionPixelExtension)
    case updateInstallFailed(extension: WebExtensionPixelExtension, outcome: WebExtensionUpdateInstallFailure)

    // MARK: - Installation

    case installed(extension: WebExtensionPixelExtension)
    case installError(extension: WebExtensionPixelExtension, error: Error)

    // MARK: - Uninstallation

    case uninstalled(extension: WebExtensionPixelExtension)
    case uninstallError(error: Error)
    case uninstalledAll
    case uninstallAllError(error: Error)

    // MARK: - Loading (Startup)

    case loaded
    case loadError(error: Error)
    case reloadError(parameters: [String: String])

    // MARK: - Embedded Extensions

    case embeddedInstalled
    case embeddedUpgraded(fromVersion: String?, toVersion: String?)
    case embeddedInstallError(error: Error)

    // MARK: - Ad Blocking Extension

    case adBlockingExtensionInstalled
    case adBlockingExtensionUpgraded(fromVersion: String?, toVersion: String?)
    case adBlockingExtensionInstallError(error: Error)
    case adBlockingExtensionEnabled
    case adBlockingExtensionDisabled

    case adBlockingExtensionAddressBarActiveClicked
    case adBlockingExtensionAddressBarInactiveClicked
    case adBlockingExtensionPopoverAlwaysOn
    case adBlockingExtensionPopoverAlwaysOff
    case adBlockingExtensionPopoverDisableUntilRelaunch
    case adBlockingExtensionBreakageReportEntered

    // MARK: - Scriptlet Lifecycle

    case scriptletFetchSuccess(extensionType: String, version: String, count: Int)
    case scriptletFetchError(extensionType: String, error: Error)
    case scriptletValidationError(extensionType: String, error: Error)
    case scriptletInstalled(extensionType: String, version: String)
    case scriptletInstallError(extensionType: String, error: Error)

    // MARK: - State Monitor

    case stateChecked
    case embeddedNotLoaded
    case adBlockingExtensionNotLoaded
    case adBlockingScriptletsNotFetched(extensionLoaded: Bool)
    // MARK: - Daily State

    case dailyAdBlockingState(isEnabled: Bool, analyticsEnabled: Bool, segmentSkipStatus: String, segmentSkipAnalyticsEnabled: Bool)
    case bitwardenDailyActive(isDefault: Bool)

    // MARK: - Default Password Manager

    case defaultPasswordManagerSet(extension: WebExtensionPixelExtension)
    case apiCompatibilityGaps(extension: ExtensionsCatalogSubfeature, version: String, missingAPICount: Int, unsupportedURLCount: Int)
    case updateDisabled(extension: ExtensionsCatalogSubfeature, version: String)

    // MARK: - Extension Management

    case enabled(extension: WebExtensionPixelExtension)
    case disabled(extension: WebExtensionPixelExtension)
    case remotelyDisabled(extension: WebExtensionPixelExtension)
    case killSwitchDisabled(count: Int)
    case retained14Days(extension: WebExtensionPixelExtension)
    case churned14Days(extension: WebExtensionPixelExtension)
    case installedCount(installed: Int, enabled: Int)
    case getClicked(extension: WebExtensionPixelExtension)
    case detailsOpened(extension: WebExtensionPixelExtension)
    case publisherLinkClicked(extension: WebExtensionPixelExtension)
    case learnMoreClicked
    case learnMoreRemoteDisableClicked
    /// An extension's toolbar button, when the click performs its action rather than closing its popup.
    case toolbarClicked(extension: WebExtensionPixelExtension)

    // MARK: - Update permissions prompt

    case updatePermissionsPromptShown(extension: WebExtensionPixelExtension, source: WebExtensionUpdatePermissionsPromptSource)
    case updatePermissionsAccepted(extension: WebExtensionPixelExtension)
    case updatePermissionsRemoveClicked(extension: WebExtensionPixelExtension)
    case updatePermissionsAcceptFailed(extension: WebExtensionPixelExtension, error: Error)

    // MARK: - Native messaging in the App Store build

    case nativeMessagingBlocked(extension: WebExtensionPixelExtension)
    case nativeMessagingAlertShown(extension: WebExtensionPixelExtension, source: NativeMessagingAlertSource)
    case nativeMessagingAlertLearnMoreClicked(extension: WebExtensionPixelExtension)

    // MARK: - Password manager extensions promos

    case promoShown(source: ExtensionsPromoSource, offer: PasswordManagerPromoOffer)
    case promoClicked(source: ExtensionsPromoSource, offer: PasswordManagerPromoOffer)
    case promoDismissed(source: ExtensionsPromoSource, offer: PasswordManagerPromoOffer)

    // MARK: - CPM messaging breakage

    case cpmMessagingBreakage(tabs: String)
    case cpmMessagingBreakagePersistent

    // MARK: - PixelKit.Event

    var name: String {
        switch self {
        case .updateCheck(_, let outcome):
            switch outcome {
            case .updateFound: return "web_extension_update_found_macos"
            case .googleFlagged: return "web_extension_update_skipped_macos"
            default: return "web_extension_update_check_failed_macos"
            }
        case .updateDownloadFailed:
            return "web_extension_update_download_failed_macos"
        case .updateVerificationFailed:
            return "web_extension_update_verification_failed_macos"
        case .updateVerified:
            return "web_extension_update_verified_macos"
        case .updateApplied:
            return "web_extension_update_success_macos"
        case .updateInstallFailed:
            return "web_extension_update_failure_macos"
        case .updateDisabled:
            return "web_extension_update_disabled_macos"
        case .installed:
            return "m_mac_web_extension_installed"
        case .installError:
            return "m_mac_web_extension_install_error"
        case .uninstalled:
            return "m_mac_web_extension_uninstalled"
        case .uninstallError:
            return "m_mac_web_extension_uninstall_error"
        case .uninstalledAll:
            return "m_mac_web_extension_uninstalled_all"
        case .uninstallAllError:
            return "m_mac_web_extension_uninstall_all_error"
        case .loaded:
            return "m_mac_web_extension_loaded"
        case .loadError:
            return "m_mac_web_extension_load_error"
        case .reloadError:
            return "debug_web_extension_reload_failed"
        case .embeddedInstalled:
            return "m_mac_web_extension_embedded_installed"
        case .embeddedUpgraded:
            return "m_mac_web_extension_embedded_upgraded"
        case .embeddedInstallError:
            return "m_mac_web_extension_embedded_install_error"
        case .adBlockingExtensionInstalled:
            return "m_mac_web_extension_ad_blocking_installed"
        case .adBlockingExtensionUpgraded:
            return "m_mac_web_extension_ad_blocking_upgraded"
        case .adBlockingExtensionInstallError:
            return "m_mac_web_extension_ad_blocking_install_error"
        case .adBlockingExtensionEnabled:
            return "m_mac_web_extension_ad_blocking_enabled"
        case .adBlockingExtensionDisabled:
            return "m_mac_web_extension_ad_blocking_disabled"
        case .adBlockingExtensionAddressBarActiveClicked:
            return "m_mac_web_extension_ad_blocking_addressbar_active_clicked"
        case .adBlockingExtensionAddressBarInactiveClicked:
            return "m_mac_web_extension_ad_blocking_addressbar_inactive_clicked"
        case .adBlockingExtensionPopoverAlwaysOn:
            return "m_mac_web_extension_ad_blocking_popover_always_on"
        case .adBlockingExtensionPopoverAlwaysOff:
            return "m_mac_web_extension_ad_blocking_popover_always_off"
        case .adBlockingExtensionPopoverDisableUntilRelaunch:
            return "m_mac_web_extension_ad_blocking_popover_disable_until_relaunch"
        case .adBlockingExtensionBreakageReportEntered:
            return "m_mac_web_extension_ad_blocking_breakage_report_entered"
        case .scriptletFetchSuccess:
            return "m_mac_web_extension_scriptlet_fetch_success"
        case .scriptletFetchError:
            return "m_mac_web_extension_scriptlet_fetch_error"
        case .scriptletValidationError:
            return "m_mac_web_extension_scriptlet_validation_error"
        case .scriptletInstalled:
            return "m_mac_web_extension_scriptlet_installed"
        case .scriptletInstallError:
            return "m_mac_web_extension_scriptlet_install_error"
        case .dailyAdBlockingState:
            return "m_mac_web_extension_daily_ad_blocking_state"
        case .bitwardenDailyActive:
            return "web_extension_bitwarden_dau_macos"
        case .defaultPasswordManagerSet:
            return "web_extension_default_password_manager_set_macos"
        case .apiCompatibilityGaps(let catalogEntry, _, _, _):
            // One pixel per catalog extension, so each gets its own once-a-day report.
            return "web_extension_api_gaps_\(catalogEntry.rawValue.lowercased())_macos"
        case .stateChecked:
            return "web_extension_state_checked_macos"
        case .embeddedNotLoaded:
            return "web_extension_embedded_not_loaded_macos"
        case .adBlockingExtensionNotLoaded:
            return "web_extension_ad_blocking_not_loaded_macos"
        case .adBlockingScriptletsNotFetched:
            return "web_extension_ad_blocking_scriptlets_not_fetched_macos"
        case .cpmMessagingBreakage:
            return "web_extension_cpm_breakage_macos"
        case .cpmMessagingBreakagePersistent:
            return "web_extension_cpm_breakage_persistent_macos"
        case .enabled:
            return "web_extension_enabled_macos"
        case .disabled:
            return "web_extension_disabled_macos"
        case .detailsOpened:
            return "web_extension_details_opened_macos"
        case .getClicked:
            return "web_extension_get_clicked_macos"
        case .publisherLinkClicked:
            return "web_extension_publisher_link_clicked_macos"
        case .learnMoreClicked:
            return "web_extension_learn_more_clicked_macos"
        case .learnMoreRemoteDisableClicked:
            return "web_extension_learn_more_remote_disable_clicked_macos"
        case .retained14Days:
            return "web_extension_retained_14d_macos"
        case .churned14Days:
            return "web_extension_churned_14d_macos"
        case .remotelyDisabled:
            return "web_extension_remotely_disabled_macos"
        case .killSwitchDisabled:
            return "web_extension_kill_switch_disabled_macos"
        case .installedCount:
            return "web_extension_installed_count_macos"
        case .toolbarClicked:
            return "web_extension_toolbar_clicked_macos"
        case .updatePermissionsPromptShown:
            return "web_extension_update_permissions_prompt_shown_macos"
        case .updatePermissionsAccepted:
            return "web_extension_update_permissions_accepted_macos"
        case .updatePermissionsRemoveClicked:
            return "web_extension_update_permissions_remove_clicked_macos"
        case .updatePermissionsAcceptFailed:
            return "web_extension_update_permissions_accept_failed_macos"
        case .nativeMessagingBlocked:
            return "web_extension_native_messaging_blocked_macos"
        case .nativeMessagingAlertShown:
            return "web_extension_native_messaging_alert_shown_macos"
        case .nativeMessagingAlertLearnMoreClicked:
            return "web_extension_native_messaging_alert_learn_more_clicked_macos"
        case .promoShown:
            return "web_extension_promo_shown_macos"
        case .promoClicked:
            return "web_extension_promo_clicked_macos"
        case .promoDismissed:
            return "web_extension_promo_dismissed_macos"
        }
    }

    /// Floors a count to 0, 1, 2 (2–3), 4 (4–5) or 6 (6+), the Windows browser's buckets.
    static func countBucket(_ count: Int) -> String {
        switch count {
        case ..<1: return "0"
        case 1: return "1"
        case 2...3: return "2"
        case 4...5: return "4"
        default: return "6"
        }
    }

    var parameters: [String: String]? {
        switch self {
        case .updateCheck(let pixelExtension, let outcome):
            var parameters = [Self.extensionParameterKey: pixelExtension.parameterValue]
            if outcome != .updateFound && outcome != .googleFlagged {
                parameters[Self.outcomeParameterKey] = outcome.rawValue
            }
            return parameters
        case .updateDownloadFailed(let pixelExtension, let outcome), .updateVerificationFailed(let pixelExtension, let outcome):
            return [Self.extensionParameterKey: pixelExtension.parameterValue, Self.outcomeParameterKey: outcome]
        case .updateInstallFailed(let pixelExtension, let outcome):
            return [Self.extensionParameterKey: pixelExtension.parameterValue, Self.outcomeParameterKey: outcome.rawValue]
        case .updateVerified(let pixelExtension), .updateApplied(let pixelExtension):
            return [Self.extensionParameterKey: pixelExtension.parameterValue]
        case .embeddedUpgraded(let fromVersion, let toVersion),
             .adBlockingExtensionUpgraded(let fromVersion, let toVersion):
            var params: [String: String] = [:]
            if let fromVersion {
                params["from_version"] = fromVersion
            }
            if let toVersion {
                params["to_version"] = toVersion
            }
            return params.isEmpty ? nil : params
        case .scriptletFetchSuccess(let extensionType, let version, let count):
            return ["extension_type": extensionType, "version": version, "count": "\(count)"]
        case .scriptletFetchError(let extensionType, _),
             .scriptletValidationError(let extensionType, _),
             .scriptletInstallError(let extensionType, _):
            return ["extension_type": extensionType]
        case .scriptletInstalled(let extensionType, let version):
            return ["extension_type": extensionType, "version": version]
        case .dailyAdBlockingState(let isEnabled, let analyticsEnabled, let segmentSkipStatus, let segmentSkipAnalyticsEnabled):
            return [
                "is_enabled": isEnabled ? "true" : "false",
                "analytics_enabled": analyticsEnabled ? "true" : "false",
                "segment_skip_status": segmentSkipStatus,
                "segment_skip_analytics_enabled": segmentSkipAnalyticsEnabled ? "true" : "false"
            ]
        case .adBlockingScriptletsNotFetched(let extensionLoaded):
            return ["extension_loaded": extensionLoaded ? "true" : "false"]
        case .installed(let pixelExtension),
             .installError(let pixelExtension, _),
             .uninstalled(let pixelExtension),
             .defaultPasswordManagerSet(let pixelExtension),
             .enabled(let pixelExtension),
             .disabled(let pixelExtension),
             .remotelyDisabled(let pixelExtension),
             .retained14Days(let pixelExtension),
             .churned14Days(let pixelExtension),
             .getClicked(let pixelExtension),
             .detailsOpened(let pixelExtension),
             .publisherLinkClicked(let pixelExtension),
             .toolbarClicked(let pixelExtension),
             .updatePermissionsAccepted(let pixelExtension),
             .updatePermissionsRemoveClicked(let pixelExtension),
             .updatePermissionsAcceptFailed(let pixelExtension, _),
             .nativeMessagingBlocked(let pixelExtension),
             .nativeMessagingAlertLearnMoreClicked(let pixelExtension):
            return [Self.extensionParameterKey: pixelExtension.parameterValue]
        case .nativeMessagingAlertShown(let pixelExtension, let source):
            return [Self.extensionParameterKey: pixelExtension.parameterValue, "source": source.rawValue]
        case .updatePermissionsPromptShown(let pixelExtension, let source):
            return [Self.extensionParameterKey: pixelExtension.parameterValue, "source": source.rawValue]
        case .promoShown(let source, let offer),
             .promoClicked(let source, let offer),
             .promoDismissed(let source, let offer):
            switch offer {
            case .install(let listing, _):
                return ["source": source.rawValue, "offer": "install", Self.extensionParameterKey: listing.entry.rawValue]
            case .discover:
                return ["source": source.rawValue, "offer": "discover"]
            }
        case .installedCount(let installed, let enabled):
            return ["count": Self.countBucket(installed), "enabled_count": Self.countBucket(enabled)]
        case .killSwitchDisabled(let count):
            return ["count": Self.countBucket(count)]
        case .updateDisabled(let catalogEntry, let version):
            return [Self.extensionParameterKey: catalogEntry.rawValue, "extension_version": version]
        case .apiCompatibilityGaps(_, let version, let missingAPICount, let unsupportedURLCount):
            return ["extension_version": version,
                    "missing_api_count": String(missingAPICount),
                    "unsupported_url_count": String(unsupportedURLCount)]
        case .bitwardenDailyActive(let isDefault):
            return ["is_default": isDefault ? "true" : "false"]
        case .cpmMessagingBreakage(let tabs):
            return ["tabs": tabs]
        case .reloadError(let parameters):
            return parameters
        default:
            return nil
        }
    }

    var namePrefix: PixelKitNamePrefix {
        switch self {
        case .updateCheck, .updateDownloadFailed, .updateVerificationFailed, .updateVerified,
             .updateApplied, .updateInstallFailed, .updateDisabled,
             .cpmMessagingBreakage, .cpmMessagingBreakagePersistent, .reloadError, .bitwardenDailyActive, .defaultPasswordManagerSet, .apiCompatibilityGaps,
             .enabled, .disabled, .remotelyDisabled, .killSwitchDisabled, .retained14Days, .churned14Days, .installedCount,
             .getClicked, .detailsOpened, .publisherLinkClicked, .learnMoreClicked, .learnMoreRemoteDisableClicked, .toolbarClicked,
             .updatePermissionsPromptShown, .updatePermissionsAccepted, .updatePermissionsRemoveClicked, .updatePermissionsAcceptFailed,
             .nativeMessagingBlocked, .nativeMessagingAlertShown, .nativeMessagingAlertLearnMoreClicked,
             .promoShown, .promoClicked, .promoDismissed:
            return .none
        default:
            return .platformDefault
        }
    }

    var standardParameters: [PixelKitStandardParameter]? {
        return [.pixelSource]
    }
}

/// Where the native messaging alert was shown from.
enum NativeMessagingAlertSource: String {
    /// The extension asked for the native messaging permission at runtime, such as Bitwarden for biometrics.
    case permissionRequest = "permission_request"
    /// The toolbar button of an extension that requires native messaging, such as 1Password.
    case toolbarClick = "toolbar_click"
}

/// The surface showing a password manager extensions promo.
enum ExtensionsPromoSource: String {
    case settings
    case importSummary = "import_summary"
    case passwordsEmptyState = "passwords_empty_state"
    case addressBarSuggestions = "address_bar_suggestions"
    case autofillDropdown = "autofill_dropdown"
    case newTabPage = "new_tab_page"
}

/// What showed the prompt asking to accept the permissions an update added.
enum WebExtensionUpdatePermissionsPromptSource: String {
    /// Opened unasked, once, for an extension an update turned off during launch.
    case automatic
    /// A click on the toolbar button of the extension the update turned off.
    case toolbarClick = "toolbar_click"
    /// Shown again after Accept, because the access the extension needs changed since it was first shown.
    case permissionsChanged = "permissions_changed"
}

@available(macOS 15.4, *)
private extension DuckDuckGoWebExtensionType {

    var installedPixel: WebExtensionPixel? {
        switch self {
        case .embedded: return .embeddedInstalled
        case .adBlockingExtension: return .adBlockingExtensionInstalled
        case .darkReader, .searchToken: return nil
        }
    }

    func upgradedPixel(fromVersion: String?, toVersion: String?) -> WebExtensionPixel? {
        switch self {
        case .embedded: return .embeddedUpgraded(fromVersion: fromVersion, toVersion: toVersion)
        case .adBlockingExtension: return .adBlockingExtensionUpgraded(fromVersion: fromVersion, toVersion: toVersion)
        case .darkReader, .searchToken: return nil
        }
    }

    func installErrorPixel(error: Error) -> WebExtensionPixel? {
        switch self {
        case .embedded: return .embeddedInstallError(error: error)
        case .adBlockingExtension: return .adBlockingExtensionInstallError(error: error)
        case .darkReader, .searchToken: return nil
        }
    }

    var notLoadedPixel: WebExtensionPixel? {
        switch self {
        case .embedded: return .embeddedNotLoaded
        case .adBlockingExtension: return .adBlockingExtensionNotLoaded
        case .darkReader, .searchToken: return nil
        }
    }
}

// MARK: - WebExtensionPixelFiring Implementation

@available(macOS 15.4, *)
struct MacOSWebExtensionPixelFiring: WebExtensionPixelFiring {

    private let pixelFiring: (any PixelKitFiring)?

    init(pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    func fire(_ event: WebExtensionPixelEvent) {
        let pixel: WebExtensionPixel
        let frequency: PixelKit.Frequency
        switch event {
        case .updateCheck(let pixelExtension, let outcome):
            pixel = .updateCheck(extension: pixelExtension, outcome: outcome)
        case .updateDownloadFailed(let pixelExtension, let outcome):
            pixel = .updateDownloadFailed(extension: pixelExtension, outcome: outcome.rawValue)
        case .updateVerificationFailed(let pixelExtension, let outcome):
            pixel = .updateVerificationFailed(extension: pixelExtension, outcome: outcome.rawValue)
        case .updateVerified(let pixelExtension):
            pixel = .updateVerified(extension: pixelExtension)
        case .updateApplied(let pixelExtension):
            pixel = .updateApplied(extension: pixelExtension)
        case .updateInstallFailed(let pixelExtension, let outcome):
            pixel = .updateInstallFailed(extension: pixelExtension, outcome: outcome)
        case .updateDisabled(let catalogEntry, let version):
            pixel = .updateDisabled(extension: catalogEntry, version: version)
        case .installed(let pixelExtension):
            pixel = .installed(extension: pixelExtension)
        case .installError(let pixelExtension, let error):
            pixel = .installError(extension: pixelExtension, error: error)
        case .uninstalled(let pixelExtension):
            pixel = .uninstalled(extension: pixelExtension)
        case .uninstallError(let error):
            pixel = .uninstallError(error: error)
        case .uninstalledAll:
            pixel = .uninstalledAll
        case .uninstallAllError(let error):
            pixel = .uninstallAllError(error: error)
        case .loaded:
            pixel = .loaded
        case .loadError(let error):
            pixel = .loadError(error: error)
        case .reloadError(let type, let trigger, let phase, let error):
            let metadata = WebExtensionReloadErrorPixelMetadata(
                type: type,
                trigger: trigger,
                phase: phase,
                error: error
            )
            pixel = .reloadError(parameters: metadata.parameters)
        case .embeddedInstalled(let type):
            guard let macPixel = type.installedPixel else { return }
            pixel = macPixel
        case .embeddedUpgraded(let type, let fromVersion, let toVersion):
            guard let macPixel = type.upgradedPixel(fromVersion: fromVersion, toVersion: toVersion) else { return }
            pixel = macPixel
        case .embeddedInstallError(let type, let error):
            guard let macPixel = type.installErrorPixel(error: error) else { return }
            pixel = macPixel
        case .scriptletFetchSuccess(let type, let version, let count):
            pixel = .scriptletFetchSuccess(extensionType: type.rawValue, version: version, count: count)
        case .scriptletFetchError(let type, let error):
            pixel = .scriptletFetchError(extensionType: type.rawValue, error: error)
        case .scriptletValidationError(let type, let error):
            pixel = .scriptletValidationError(extensionType: type.rawValue, error: error)
        case .scriptletInstalled(let type, let version):
            pixel = .scriptletInstalled(extensionType: type.rawValue, version: version)
        case .scriptletInstallError(let type, let error):
            pixel = .scriptletInstallError(extensionType: type.rawValue, error: error)
        case .stateChecked:
            pixel = .stateChecked
        case .expectedExtensionNotLoaded(let type):
            guard let macPixel = type.notLoadedPixel else { return }
            pixel = macPixel
        case .adBlockingScriptletsNotFetched(let extensionLoaded):
            pixel = .adBlockingScriptletsNotFetched(extensionLoaded: extensionLoaded)
        case .cpmMessagingBreakage(let tabs):
            pixel = .cpmMessagingBreakage(tabs: tabs.rawValue)
        case .cpmMessagingBreakagePersistent:
            pixel = .cpmMessagingBreakagePersistent
        case .defaultPasswordManagerSet(let pixelExtension):
            pixel = .defaultPasswordManagerSet(extension: pixelExtension)
        case .bitwardenDailyActive(let isDefault):
            pixel = .bitwardenDailyActive(isDefault: isDefault)
        case .apiCompatibilityGaps(let catalogEntry, let version, let missingAPICount, let unsupportedURLCount):
            pixel = .apiCompatibilityGaps(extension: catalogEntry, version: version,
                                          missingAPICount: missingAPICount, unsupportedURLCount: unsupportedURLCount)
        case .enabled(let pixelExtension):
            pixel = .enabled(extension: pixelExtension)
        case .disabled(let pixelExtension):
            pixel = .disabled(extension: pixelExtension)
        case .retained14Days(let pixelExtension):
            pixel = .retained14Days(extension: pixelExtension)
        case .churned14Days(let pixelExtension):
            pixel = .churned14Days(extension: pixelExtension)
        case .remotelyDisabled(let pixelExtension):
            pixel = .remotelyDisabled(extension: pixelExtension)
        case .killSwitchDisabled(let count):
            pixel = .killSwitchDisabled(count: count)
        case .installedCount(let installed, let enabled):
            pixel = .installedCount(installed: installed, enabled: enabled)
        case .nativeMessagingBlocked(let pixelExtension):
            pixel = .nativeMessagingBlocked(extension: pixelExtension)
        }
        switch event {
        case .updateCheck, .updateDownloadFailed, .updateVerificationFailed, .updateVerified,
             .updateApplied, .updateInstallFailed:
            frequency = .dailyAndCount
        case .bitwardenDailyActive, .apiCompatibilityGaps, .installedCount:
            frequency = .daily
        case .enabled, .disabled, .remotelyDisabled, .killSwitchDisabled, .cpmMessagingBreakage, .cpmMessagingBreakagePersistent:
            frequency = .dailyAndCount
        case .defaultPasswordManagerSet, .retained14Days, .churned14Days, .nativeMessagingBlocked, .updateDisabled:
            frequency = .standard
        default:
            frequency = Self.frequency(of: event)
        }
        pixelFiring?.fire(pixel, frequency: frequency)
    }

    private static func frequency(of event: WebExtensionPixelEvent) -> PixelKit.Frequency {
        let frequency: PixelKit.Frequency
        if case .reloadError = event {
            frequency = .dailyAndCount
        } else {
            frequency = .dailyAndStandard
        }
        return frequency
    }
}
