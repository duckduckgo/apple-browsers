//
//  WebExtensionPixelFiring+iOS.swift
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

import Core
import Foundation
import PixelKit
import WebExtensions

private struct CPMWebExtensionPixel: PixelKit.Event {
    let name: String
    let parameters: [String: String]?

    var standardParameters: [PixelKitStandardParameter]? { nil }
    var namePrefix: PixelKitNamePrefix { .none }
}

@available(iOS 18.4, *)
private struct WebExtensionReloadErrorPixel: PixelKit.Event {
    let metadata: WebExtensionReloadErrorPixelMetadata

    var name: String { WebExtensionReloadErrorPixelMetadata.name }
    var parameters: [String: String]? { metadata.parameters }
    var standardParameters: [PixelKitStandardParameter]? { nil }
    var namePrefix: PixelKitNamePrefix { .none }
}

@available(iOS 18.4, *)
private extension DuckDuckGoWebExtensionType {

    var installedPixel: Pixel.Event? {
        switch self {
        case .embedded: return .webExtensionEmbeddedInstalled
        case .darkReader: return .webExtensionDarkReaderInstalled
        case .adBlockingExtension: return .webExtensionAdBlockingInstalled
        case .searchToken: return nil
        }
    }

    var upgradedPixel: Pixel.Event? {
        switch self {
        case .embedded: return .webExtensionEmbeddedUpgraded
        case .darkReader: return .webExtensionDarkReaderUpgraded
        case .adBlockingExtension: return .webExtensionAdBlockingUpgraded
        case .searchToken: return nil
        }
    }

    var installErrorPixel: Pixel.Event? {
        switch self {
        case .embedded: return .webExtensionEmbeddedInstallError
        case .darkReader: return .webExtensionDarkReaderInstallError
        case .adBlockingExtension: return .webExtensionAdBlockingInstallError
        case .searchToken: return nil
        }
    }

    var notLoadedPixel: Pixel.Event? {
        switch self {
        case .embedded: return .webExtensionEmbeddedNotLoaded
        case .darkReader: return .webExtensionDarkReaderNotLoaded
        case .adBlockingExtension: return .webExtensionAdBlockingNotLoaded
        case .searchToken: return nil
        }
    }
}

@available(iOS 18.4, *)
struct iOSWebExtensionPixelFiring: WebExtensionPixelFiring {

    private let pixelFiring: (any PixelKitFiring)?

    init(pixelFiring: (any PixelKitFiring)? = PixelKit.shared) {
        self.pixelFiring = pixelFiring
    }

    func fire(_ event: WebExtensionPixelEvent) {
        switch event {
        case .installed:
            pixelFiring?.fire(Pixel.Event.webExtensionInstalled,
                          frequency: .dailyAndStandard)
        case .installError(_, let error):
            pixelFiring?.fire(Pixel.Event.webExtensionInstallError.withError(error),
                          frequency: .dailyAndStandard)
        case .uninstalled:
            pixelFiring?.fire(Pixel.Event.webExtensionUninstalled,
                          frequency: .dailyAndStandard)
        case .uninstallError(let error):
            pixelFiring?.fire(Pixel.Event.webExtensionUninstallError.withError(error),
                          frequency: .dailyAndStandard)
        case .uninstalledAll:
            pixelFiring?.fire(Pixel.Event.webExtensionUninstalledAll,
                          frequency: .dailyAndStandard)
        case .uninstallAllError(let error):
            pixelFiring?.fire(Pixel.Event.webExtensionUninstallAllError.withError(error),
                          frequency: .dailyAndStandard)
        case .loaded:
            pixelFiring?.fire(Pixel.Event.webExtensionLoaded,
                          frequency: .dailyAndStandard)
        case .loadError(let error):
            pixelFiring?.fire(Pixel.Event.webExtensionLoadError.withError(error),
                          frequency: .dailyAndStandard)
        case .reloadError(let type, let trigger, let phase, let error):
            let metadata = WebExtensionReloadErrorPixelMetadata(
                type: type,
                trigger: trigger,
                phase: phase,
                error: error
            )
            pixelFiring?.fire(WebExtensionReloadErrorPixel(metadata: metadata), frequency: .dailyAndCount)
        case .embeddedInstalled(let type):
            guard let pixel = type.installedPixel else { return }
            pixelFiring?.fire(pixel,
                          frequency: .dailyAndStandard)
        case .embeddedUpgraded(let type, let fromVersion, let toVersion):
            guard let pixel = type.upgradedPixel else { return }
            var params: [String: String] = [:]
            if let fromVersion {
                params["from_version"] = fromVersion
            }
            if let toVersion {
                params["to_version"] = toVersion
            }
            pixelFiring?.fire(pixel,
                          frequency: .dailyAndStandard,
                          options: .parameters(params))
        case .embeddedInstallError(let type, let error):
            guard let pixel = type.installErrorPixel else { return }
            pixelFiring?.fire(pixel.withError(error),
                          frequency: .dailyAndStandard)
        case .scriptletFetchSuccess(let type, let version, let count):
            pixelFiring?.fire(Pixel.Event.webExtensionScriptletFetchSuccess,
                          frequency: .dailyAndStandard,
                          options: .parameters(["extension_type": type.rawValue, "version": version, "count": "\(count)"]))
        case .scriptletFetchError(let type, let error):
            pixelFiring?.fire(Pixel.Event.webExtensionScriptletFetchError.withError(error),
                          frequency: .dailyAndStandard,
                          options: .parameters(["extension_type": type.rawValue]))
        case .scriptletValidationError(let type, let error):
            pixelFiring?.fire(Pixel.Event.webExtensionScriptletValidationError.withError(error),
                          frequency: .dailyAndStandard,
                          options: .parameters(["extension_type": type.rawValue]))
        case .scriptletInstalled(let type, let version):
            pixelFiring?.fire(Pixel.Event.webExtensionScriptletInstalled,
                          frequency: .dailyAndStandard,
                          options: .parameters(["extension_type": type.rawValue, "version": version]))
        case .scriptletInstallError(let type, let error):
            pixelFiring?.fire(Pixel.Event.webExtensionScriptletInstallError.withError(error),
                          frequency: .dailyAndStandard,
                          options: .parameters(["extension_type": type.rawValue]))
        case .stateChecked:
            pixelFiring?.fire(Pixel.Event.webExtensionStateChecked,
                          frequency: .dailyAndStandard)
        case .expectedExtensionNotLoaded(let type):
            guard let pixel = type.notLoadedPixel else { return }
            pixelFiring?.fire(pixel,
                          frequency: .dailyAndStandard)
        case .adBlockingScriptletsNotFetched(let extensionLoaded):
            pixelFiring?.fire(Pixel.Event.webExtensionAdBlockingScriptletsNotFetched,
                          frequency: .dailyAndStandard,
                          options: .parameters(["extension_loaded": extensionLoaded ? "true" : "false"]))
        case .cpmMessagingBreakage(let lastStage, let tabs):
            var parameters = ["tabs": tabs.rawValue]
            parameters["last_stage"] = lastStage.pixelValue
            fireCPMPixel(name: "web_extension_cpm_breakage", parameters: parameters)
        case .cpmMessagingBreakagePersistent:
            fireCPMPixel(name: "web_extension_cpm_breakage_persistent", parameters: [:])
        case .enabled, .disabled, .remotelyDisabled, .killSwitchDisabled:
            // Store pixels are macOS-only, but iOS debug-menu toggles still reach here, so drop rather than assert.
            break
        case .updateCheck, .updateDownloadFailed, .updateVerificationFailed, .updateVerified, .updateApplied, .updateInstallFailed, .updateDisabled:
            // Chrome Web Store updates are only enabled on macOS.
            return
        case .defaultPasswordManagerSet, .bitwardenDailyActive, .apiCompatibilityGaps, .retained14Days, .churned14Days, .installedCount,
             .nativeMessagingBlocked:
            // Chrome extensions, and so password manager extensions, are only supported on macOS, so
            // these are only sent there.
            assertionFailure("\(event) is only sent on macOS")
        }
    }

    private func fireCPMPixel(name: String, parameters: [String: String]) {
        let pixel = CPMWebExtensionPixel(name: name, parameters: parameters)
        pixelFiring?.fire(pixel, frequency: .dailyAndCount)
    }
}
