//
//  SystemPermissionClient.swift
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

import AVFoundation
import Combine
import CoreLocation
import UIKit

/// A common authorization state for camera, microphone, and location permissions.
public enum SystemPermissionAuthorizationState: Equatable, Sendable {
    case notDetermined
    case authorized
    case denied
    case restricted
    /// The system returned an unsupported authorization state or authorization could not be completed.
    case unavailable
}

/// Provides a unified interface to system authorization for camera, microphone, and location.
/// It coalesces concurrent location authorization requests and forwards location updates.
@MainActor
public final class SystemPermissionClient: NSObject {

    public typealias LocationUpdate = Result<CLLocation, Error>

    /// Pairs a tab provider's callback with its accuracy needs so several tabs can share one location manager.
    private struct LocationUpdateSubscriber {
        let highAccuracy: Bool
        let handler: (LocationUpdate) -> Void
    }

    private let locationManager: CLLocationManager
    private let avAuthorizationStatus: (AVMediaType) -> AVAuthorizationStatus
    private let avRequestAccess: (AVMediaType, @escaping @Sendable (Bool) -> Void) -> Void
    private let notificationCenter: NotificationCenter

    private var locationState: SystemPermissionAuthorizationState = .notDetermined
    private let locationAuthorizationSubject = PassthroughSubject<Void, Never>()

    /// Whether Core Location has reported location authorization yet. Until it has, the location state is a placeholder.
    public private(set) var isLocationAuthorizationReported = false
    private var locationAuthorizationContinuations = [CheckedContinuation<SystemPermissionAuthorizationState, Never>]()
    private var activeAVAuthorizationRequestCount = 0
    private var locationUpdateSubscribers = [UUID: LocationUpdateSubscriber]()

    var pendingLocationAuthorizationRequestCount: Int {
        locationAuthorizationContinuations.count
    }

    public var isAuthorizationRequestInProgress: Bool {
        !locationAuthorizationContinuations.isEmpty || activeAVAuthorizationRequestCount > 0
    }

    /// Emits on the main thread when Core Location first reports location authorization and whenever it changes.
    public var locationAuthorizationChanges: AnyPublisher<Void, Never> {
        locationAuthorizationSubject.eraseToAnyPublisher()
    }

    public override convenience init() {
        self.init(locationManager: CLLocationManager(),
                  avAuthorizationStatus: AVCaptureDevice.authorizationStatus,
                  avRequestAccess: AVCaptureDevice.requestAccess,
                  notificationCenter: .default)
    }

    init(locationManager: CLLocationManager,
         avAuthorizationStatus: @escaping (AVMediaType) -> AVAuthorizationStatus,
         avRequestAccess: @escaping (AVMediaType, @escaping @Sendable (Bool) -> Void) -> Void,
         notificationCenter: NotificationCenter) {
        self.locationManager = locationManager
        self.avAuthorizationStatus = avAuthorizationStatus
        self.avRequestAccess = avRequestAccess
        self.notificationCenter = notificationCenter
        super.init()

        // Core Location reports the current authorization to the delegate once it's set.
        locationManager.delegate = self
        notificationCenter.addObserver(self,
                                       selector: #selector(applicationDidBecomeActive),
                                       name: UIApplication.didBecomeActiveNotification,
                                       object: nil)
    }

    deinit {
        notificationCenter.removeObserver(self)
    }

    public func authorizationState(for permissionType: SitePermissionType) -> SystemPermissionAuthorizationState {
        switch permissionType {
        case .camera:
            Self.state(from: avAuthorizationStatus(.video))
        case .microphone:
            Self.state(from: avAuthorizationStatus(.audio))
        case .location:
            locationState
        }
    }

    public func requestAuthorization(for permissionType: SitePermissionType) async -> SystemPermissionAuthorizationState {
        switch permissionType {
        case .camera:
            return await requestAVAuthorization(for: .video)
        case .microphone:
            return await requestAVAuthorization(for: .audio)
        case .location:
            return await requestLocationAuthorization()
        }
    }

    public func startUpdatingLocation() {
        locationManager.startUpdatingLocation()
    }

    public func stopUpdatingLocation() {
        locationManager.stopUpdatingLocation()
    }

    /// Shares the client's single location manager across independent tab providers.
    @discardableResult
    public func addLocationUpdateHandler(highAccuracy: Bool = false,
                                         _ handler: @escaping (LocationUpdate) -> Void) -> UUID {
        let identifier = UUID()
        let shouldStartUpdating = locationUpdateSubscribers.isEmpty
        locationUpdateSubscribers[identifier] = LocationUpdateSubscriber(highAccuracy: highAccuracy,
                                                                          handler: handler)
        updateDesiredLocationAccuracy()
        if shouldStartUpdating {
            startUpdatingLocation()
        }
        return identifier
    }

    public func updateLocationUpdateHandler(_ identifier: UUID, highAccuracy: Bool) {
        guard let subscriber = locationUpdateSubscribers[identifier],
              subscriber.highAccuracy != highAccuracy else { return }
        locationUpdateSubscribers[identifier] = LocationUpdateSubscriber(highAccuracy: highAccuracy,
                                                                          handler: subscriber.handler)
        updateDesiredLocationAccuracy()
    }

    public func removeLocationUpdateHandler(_ identifier: UUID) {
        guard locationUpdateSubscribers.removeValue(forKey: identifier) != nil else { return }
        updateDesiredLocationAccuracy()
        if locationUpdateSubscribers.isEmpty {
            stopUpdatingLocation()
        }
    }

    private func updateDesiredLocationAccuracy() {
        locationManager.desiredAccuracy = locationUpdateSubscribers.values.contains(where: \.highAccuracy)
            ? kCLLocationAccuracyBest
            : kCLLocationAccuracyHundredMeters
    }

    private func completePendingLocationAuthorizationRequestsIfNeeded() {
        guard locationState != .notDetermined else { return }

        let continuations = locationAuthorizationContinuations
        locationAuthorizationContinuations.removeAll()
        continuations.forEach { $0.resume(returning: locationState) }
    }

    private func requestAVAuthorization(for mediaType: AVMediaType) async -> SystemPermissionAuthorizationState {
        let currentState = Self.state(from: avAuthorizationStatus(mediaType))
        guard currentState == .notDetermined else { return currentState }

        activeAVAuthorizationRequestCount += 1
        defer { activeAVAuthorizationRequestCount -= 1 }
        return await withCheckedContinuation { continuation in
            avRequestAccess(mediaType) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else {
                        continuation.resume(returning: .unavailable)
                        return
                    }
                    continuation.resume(returning: Self.state(from: self.avAuthorizationStatus(mediaType)))
                }
            }
        }
    }

    private func requestLocationAuthorization() async -> SystemPermissionAuthorizationState {
        guard locationState == .notDetermined else { return locationState }

        return await withCheckedContinuation { continuation in
            let shouldRequest = locationAuthorizationContinuations.isEmpty
            locationAuthorizationContinuations.append(continuation)
            if shouldRequest {
                locationManager.requestWhenInUseAuthorization()
            }
        }
    }

    @objc private func applicationDidBecomeActive() {
        // Core Location ignores authorization requests made while the app is inactive, so retry when it returns.
        if locationState == .notDetermined, !locationAuthorizationContinuations.isEmpty {
            locationManager.requestWhenInUseAuthorization()
        }
    }

    private static func state(from status: AVAuthorizationStatus) -> SystemPermissionAuthorizationState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .authorized:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .unavailable
        }
    }

    private static func state(from status: CLAuthorizationStatus) -> SystemPermissionAuthorizationState {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .authorizedAlways, .authorizedWhenInUse:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        @unknown default:
            return .unavailable
        }
    }
}

extension SystemPermissionClient: @preconcurrency CLLocationManagerDelegate {

    public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Read authorizationStatus only here, as Apple recommends. Elsewhere it's a synchronous call to locationd,
        // which has blocked the main thread past the watchdog limit.
        let state = Self.state(from: manager.authorizationStatus)
        let didChange = !isLocationAuthorizationReported || state != locationState
        isLocationAuthorizationReported = true
        locationState = state
        completePendingLocationAuthorizationRequestsIfNeeded()
        if didChange {
            locationAuthorizationSubject.send()
        }
    }

    public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last(where: {
            $0.horizontalAccuracy >= 0 && CLLocationCoordinate2DIsValid($0.coordinate)
        }) else { return }
        let update = LocationUpdate.success(location)
        Array(locationUpdateSubscribers.values).forEach { $0.handler(update) }
    }

    public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let update = LocationUpdate.failure(error)
        Array(locationUpdateSubscribers.values).forEach { $0.handler(update) }
    }
}
