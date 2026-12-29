//
//  LegacyExtensionPixels.swift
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

public extension LegacyNamedPixel {

    static let autofillActiveUser = Self(name: "m_autofill_activeuser")
    static let autofillExtensionEnabled = Self(name: "autofill_extension_enabled")
    static let autofillExtensionPasswordSelected = Self(name: "autofill_extension_password_selected")
    static let autofillExtensionPasswordsDismissed = Self(name: "autofill_extension_passwords_dismissed")
    static let autofillExtensionPasswordsOpened = Self(name: "autofill_extension_passwords_opened")
    static let autofillExtensionPasswordsSearch = Self(name: "autofill_extension_passwords_search")
    static let autofillExtensionQuickTypeCancelled = Self(name: "autofill_extension_quicktype_cancelled")
    static let autofillExtensionQuickTypeConfirmed = Self(name: "autofill_extension_quicktype_confirmed")
    static let autofillExtensionWelcomeDismiss = Self(name: "autofill_extension_welcome_dismiss")
    static let autofillExtensionWelcomeLaunchApp = Self(name: "autofill_extension_welcome_launch_app")
    static let autofillLoginsStacked = Self(name: "m_autofill_logins_stacked")
    static let autofillManagementCopyPassword = Self(name: "m_autofill_management_copy_password")
    static let autofillManagementCopyUsername = Self(name: "m_autofill_management_copy_username")
    static let networkProtectionActiveUser = Self(name: "m_netp_daily_active_d")
    static let networkProtectionAdapterEndTemporaryShutdownStateAttemptFailure = Self(name: "m_netp_adapter_end_temporary_shutdown_state_attempt_failure")
    static let networkProtectionAdapterEndTemporaryShutdownStateRecoveryFailure = Self(name: "m_netp_adapter_end_temporary_shutdown_state_recovery_failure")
    static let networkProtectionAdapterEndTemporaryShutdownStateRecoverySuccess = Self(name: "m_netp_adapter_end_temporary_shutdown_state_recovery_success")
    static let networkProtectionClientFailedToEncodeRegisterKeyRequest = Self(name: "m_netp_backend_api_error_encoding_register_request_body_failed")
    static let networkProtectionClientFailedToFetchRegisteredServers = Self(name: "m_netp_backend_api_error_failed_to_fetch_registered_servers")
    static let networkProtectionClientFailedToFetchServerList = Self(name: "m_netp_backend_api_error_failed_to_fetch_server_list")
    static let networkProtectionClientFailedToFetchServerStatus = Self(name: "m_netp_server_migration_failed_to_fetch_status")
    static let networkProtectionClientFailedToParseRegisteredServersResponse = Self(name: "m_netp_backend_api_error_parsing_device_registration_response_failed")
    static let networkProtectionClientFailedToParseServerListResponse = Self(name: "m_netp_backend_api_error_parsing_server_list_response_failed")
    static let networkProtectionClientFailedToParseServerStatusResponse = Self(name: "m_netp_server_migration_failed_to_parse_response")
    static let networkProtectionClientInvalidAuthToken = Self(name: "m_netp_backend_api_error_invalid_auth_token")
    static let networkProtectionConnectionFailureLoopDetected = Self(name: "m_netp_connection_failure_loop_detected")
    static let networkProtectionConnectionTesterExtendedFailureDetected = Self(name: "m_netp_connection_tester_extended_failure")
    static let networkProtectionConnectionTesterExtendedFailureRecovered = Self(name: "m_netp_connection_tester_extended_failure_recovered")
    static let networkProtectionConnectionTesterFailureDetected = Self(name: "m_netp_connection_tester_failure")
    static let networkProtectionConnectionTesterFailureRecovered = Self(name: "m_netp_connection_tester_failure_recovered")
    static let networkProtectionDisconnected = Self(name: "m_netp_vpn_disconnect")
    static let networkProtectionEnableAttemptConnecting = Self(name: "m_netp_ev_enable_attempt")
    static let networkProtectionEnableAttemptFailure = Self(name: "m_netp_ev_enable_attempt_failure")
    static let networkProtectionEnableAttemptSuccess = Self(name: "m_netp_ev_enable_attempt_success")
    static let networkProtectionFailureRecoveryCompletedHealthy = Self(name: "m_netp_ev_failure_recovery_completed_server_healthy")
    static let networkProtectionFailureRecoveryCompletedUnhealthy = Self(name: "m_netp_ev_failure_recovery_completed_server_unhealthy")
    static let networkProtectionFailureRecoveryFailed = Self(name: "m_netp_ev_failure_recovery_failed")
    static let networkProtectionFailureRecoveryStarted = Self(name: "m_netp_ev_failure_recovery_started")
    static let networkProtectionKeychainDeleteError = Self(name: "m_netp_keychain_error_delete_failed")
    static let networkProtectionKeychainErrorFailedToCastKeychainValueToData = Self(name: "m_netp_keychain_error_failed_to_cast_keychain_value_to_data")
    static let networkProtectionKeychainReadError = Self(name: "m_netp_keychain_error_read_failed")
    static let networkProtectionKeychainUpdateError = Self(name: "m_netp_keychain_error_update_failed")
    static let networkProtectionKeychainWriteError = Self(name: "m_netp_keychain_error_write_failed")
    static let networkProtectionLatencyError = Self(name: "m_netp_ev_latency_error_d")
    static let networkProtectionMemoryCritical = Self(name: "m_netp_vpn_memory_critical")
    static let networkProtectionMemoryWarning = Self(name: "m_netp_vpn_memory_warning")
    static let networkProtectionNoAccessTokenFoundError = Self(name: "m_netp_no_access_token_found_error")
    static let networkProtectionPixelStorageSetupFailure = Self(name: "m_netp_vpn_pixel_storage_setup_failure")
    static let networkProtectionRekeyAttempt = Self(name: "m_netp_rekey_attempt")
    static let networkProtectionRekeyCompleted = Self(name: "m_netp_rekey_completed")
    static let networkProtectionRekeyFailure = Self(name: "m_netp_rekey_failure")
    static let networkProtectionServerMigrationAttempt = Self(name: "m_netp_ev_server_migration_attempt")
    static let networkProtectionServerMigrationAttemptFailure = Self(name: "m_netp_ev_server_migration_attempt_failed")
    static let networkProtectionServerMigrationAttemptSuccess = Self(name: "m_netp_ev_server_migration_attempt_success")
    static let networkProtectionTunnelConfigurationCouldNotGetInterfaceAddressRange = Self(name: "m_netp_tunnel_config_error_could_not_get_interface_address_range")
    static let networkProtectionTunnelConfigurationCouldNotGetPeerHostName = Self(name: "m_netp_tunnel_config_error_could_not_get_peer_host_name")
    static let networkProtectionTunnelConfigurationCouldNotGetPeerPublicKey = Self(name: "m_netp_tunnel_config_error_could_not_get_peer_public_key")
    static let networkProtectionTunnelConfigurationCouldNotSelectClosestServer = Self(name: "m_netp_tunnel_config_error_could_not_select_closest_server")
    static let networkProtectionTunnelConfigurationNoServerRegistrationInfo = Self(name: "m_netp_tunnel_config_error_no_server_registration_info")
    static let networkProtectionTunnelFailureDetected = Self(name: "m_netp_ev_tunnel_failure")
    static let networkProtectionTunnelFailureRecovered = Self(name: "m_netp_ev_tunnel_failure_recovered")
    static let networkProtectionTunnelStartAttempt = Self(name: "m_netp_tunnel_start_attempt")
    static let networkProtectionTunnelStartAttemptOnDemandWithoutAccessToken = Self(name: "m_netp_tunnel_start_attempt_on_demand_without_access_token")
    static let networkProtectionTunnelStartFailure = Self(name: "m_netp_tunnel_start_failure")
    static let networkProtectionTunnelStartSuccess = Self(name: "m_netp_tunnel_start_success")
    static let networkProtectionTunnelStopAttempt = Self(name: "m_netp_tunnel_stop_attempt")
    static let networkProtectionTunnelStopFailure = Self(name: "m_netp_tunnel_stop_failure")
    static let networkProtectionTunnelStopSuccess = Self(name: "m_netp_tunnel_stop_success")
    static let networkProtectionTunnelUpdateAttempt = Self(name: "m_netp_tunnel_update_attempt")
    static let networkProtectionTunnelUpdateFailure = Self(name: "m_netp_tunnel_update_failure")
    static let networkProtectionTunnelUpdateSuccess = Self(name: "m_netp_tunnel_update_success")
    static let networkProtectionTunnelWakeFailure = Self(name: "m_netp_tunnel_wake_failure")
    static let networkProtectionUnhandledError = Self(name: "m_netp_unhandled_error")
    static let networkProtectionUnmanagedSubscriptionError = Self(name: "m_vpn_access_unmanaged_error")
    static let networkProtectionVPNAccessRevoked = Self(name: "m_vpn_access_revoked")
    static let networkProtectionWidgetConnectAttempt = Self(name: "m_netp_widget_connect_attempt")
    static let networkProtectionWidgetConnectCancelled = Self(name: "m_netp_widget_connect_cancelled")
    static let networkProtectionWidgetConnectFailure = Self(name: "m_netp_widget_connect_failure")
    static let networkProtectionWidgetConnectSuccess = Self(name: "m_netp_widget_connect_success")
    static let networkProtectionWidgetDisconnectAttempt = Self(name: "m_netp_widget_disconnect_attempt")
    static let networkProtectionWidgetDisconnectCancelled = Self(name: "m_netp_widget_disconnect_cancelled")
    static let networkProtectionWidgetDisconnectFailure = Self(name: "m_netp_widget_disconnect_failure")
    static let networkProtectionWidgetDisconnectSuccess = Self(name: "m_netp_widget_disconnect_success")
    static let networkProtectionWireguardErrorCannotLocateTunnelFileDescriptor = Self(name: "m_netp_wireguard_error_cannot_locate_tunnel_file_descriptor")
    static let networkProtectionWireguardErrorCannotSetNetworkSettings = Self(name: "m_netp_wireguard_error_cannot_set_network_settings")
    static let networkProtectionWireguardErrorCannotSetWireguardConfig = Self(name: "m_netp_wireguard_error_cannot_set_wireguard_config")
    static let networkProtectionWireguardErrorCannotStartWireguardBackend = Self(name: "m_netp_wireguard_error_cannot_start_wireguard_backend")
    static let networkProtectionWireguardErrorFailedDNSResolution = Self(name: "m_netp_wireguard_error_failed_dns_resolution")
    static let networkProtectionWireguardErrorInvalidState = Self(name: "m_netp_wireguard_error_invalid_state")
    static let secureVaultError = Self(name: "m_secure_vault_error")
    static let secureVaultFailedToOpenDatabaseError = Self(name: "m_secure-vault_error_failed-to-open-database")
    static let secureVaultInitFailedError = Self(name: "m_secure-vault_error_init-failed")
    static let subscriptionKeychainAccessError = Self(name: "m_privacy-pro_keychain_access_error")
    static let vpnControlCenterConnectAttempt = Self(name: "m_vpn_control-center_connect_attempt")
    static let vpnControlCenterConnectCancelled = Self(name: "m_vpn_control-center_connect_cancelled")
    static let vpnControlCenterConnectFailure = Self(name: "m_vpn_control-center_connect_failure")
    static let vpnControlCenterConnectSuccess = Self(name: "m_vpn_control-center_connect_success")
    static let vpnControlCenterDisconnectAttempt = Self(name: "m_vpn_control-center_disconnect_attempt")
    static let vpnControlCenterDisconnectCancelled = Self(name: "m_vpn_control-center_disconnect_cancelled")
    static let vpnControlCenterDisconnectFailure = Self(name: "m_vpn_control-center_disconnect_failure")
    static let vpnControlCenterDisconnectSuccess = Self(name: "m_vpn_control-center_disconnect_success")

    static func networkProtectionLatency(quality: String) -> LegacyNamedPixel {
        LegacyNamedPixel(name: "m_netp_ev_\(quality)_latency")
    }

    static func couldNotLoadVPNConfiguration(_ configuration: String) -> LegacyNamedPixel {
        LegacyNamedPixel(name: "m_debug_\(configuration)_load_failed_vpn".lowercased())
    }

    static func couldNotParseVPNConfiguration(_ configuration: String) -> LegacyNamedPixel {
        LegacyNamedPixel(name: "m_debug_\(configuration)_parse_failed_vpn".lowercased())
    }

    static func networkProtectionConfigurationInvalidPayload(_ configuration: String) -> LegacyNamedPixel {
        LegacyNamedPixel(name: "m_netp_vpn_configuration_\(configuration)_invalid_payload")
    }

}
