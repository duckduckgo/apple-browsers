//
//  IOKitIdleStateProvider.swift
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

import Foundation
import IOKit.hidsystem
import os.log

/// Reads the idle time that the HID system keeps for hardware input devices (`HIDIdleTime`).
/// macOS uses the same value for display sleep and the screen saver.
///
/// The Quartz event source can report a stale idle time (macOS 27.2), so it is only the fallback.
final class IOKitIdleStateProvider: DeviceIdleStateProvider {

    private let hidIdleTime: () -> TimeInterval?
    private let fallback: DeviceIdleStateProvider

    init(hidIdleTime: @escaping () -> TimeInterval? = IOKitIdleStateProvider.readHIDIdleTime,
         fallback: DeviceIdleStateProvider = QuartzIdleStateProvider()) {
        self.hidIdleTime = hidIdleTime
        self.fallback = fallback
    }

    func secondsSinceLastEvent() -> TimeInterval {
        guard let seconds = hidIdleTime() else {
            Logger.autoLock.debug("HID idle time is not available")
            return fallback.secondsSinceLastEvent()
        }

        Logger.autoLock.debug("HID idle time: \(seconds)")

        return seconds
    }

    /// The `HIDIdleTime` property of `IOHIDSystem`, converted from nanoseconds to seconds.
    static func readHIDIdleTime() -> TimeInterval? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
        guard service != IO_OBJECT_NULL else {
            return nil
        }
        defer { IOObjectRelease(service) }

        let property = IORegistryEntryCreateCFProperty(service, kIOHIDIdleTimeKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        guard let nanoseconds = (property as? NSNumber)?.uint64Value else {
            return nil
        }

        return TimeInterval(nanoseconds) / TimeInterval(NSEC_PER_SEC)
    }

}
