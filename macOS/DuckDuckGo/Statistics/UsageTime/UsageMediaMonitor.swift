//
//  UsageMediaMonitor.swift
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

import Combine
import WebKit

@MainActor
protocol UsageMediaSource: AnyObject {
    func checkUsageMediaPlayback(_ completion: @escaping @MainActor (Bool) -> Void)
}

extension WKWebView: UsageMediaSource {
    func checkUsageMediaPlayback(_ completion: @escaping @MainActor (Bool) -> Void) {
        // WebKit may report a paused player while another element in the same page is audible.
        if isPlayingAudio {
            completion(true)
            return
        }
        requestMediaPlaybackState { completion($0 == .playing) }
    }
}

/// Samples only loaded web views. Concurrent playback in several tabs contributes one media interval.
@MainActor
final class UsageMediaMonitor {
    private let sources: () -> [UsageMediaSource]
    private let onChange: (Bool) -> Void
    private var timer: AnyCancellable?
    private var sampleNumber = 0
    private var pending: [ObjectIdentifier: Int] = [:]
    private var playing = Set<ObjectIdentifier>()
    private var reportedPlaying = false

    convenience init(onChange: @escaping (Bool) -> Void) {
        self.init(sources: {
            let windows = Application.appDelegate.windowControllersManager
            let tabs = windows.allTabCollectionViewModels.flatMap(\.loadedTabs)
            let pins = windows.pinnedTabsManagerProvider.currentPinnedTabManagers.flatMap(\.tabCollection.loadedTabs)
            return (tabs + pins).map(\.webView)
        }, onChange: onChange)
    }

    init(sources: @escaping () -> [UsageMediaSource], onChange: @escaping (Bool) -> Void) {
        self.sources = sources
        self.onChange = onChange
    }

    func start(onTick: @escaping () -> Void = {}) {
        guard timer == nil else { return }
        timer = Timer.publish(every: 3, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                onTick()
                self?.sample()
            }
        sample()
    }

    func stop() {
        timer = nil
        pending.removeAll()
        playing.removeAll()
        reportChange()
    }

    func sample() {
        guard timer != nil else { return }
        sampleNumber += 1
        let loaded = sources()
        let identifiers = Set(loaded.map(ObjectIdentifier.init))
        pending = pending.filter { identifiers.contains($0.key) }
        playing.formIntersection(identifiers)
        reportChange()

        var sampled = Set<ObjectIdentifier>()
        for source in loaded {
            let id = ObjectIdentifier(source)
            guard sampled.insert(id).inserted else { continue }
            if let outstanding = pending[id] {
                guard sampleNumber - outstanding >= 2 else { continue }
                // An unresponsive web process must not keep contributing its last playing state.
                playing.remove(id)
            }
            let request = sampleNumber
            pending[id] = request
            source.checkUsageMediaPlayback { [weak self] isPlaying in
                guard let self, pending[id] == request else { return }
                pending.removeValue(forKey: id)
                if isPlaying {
                    playing.insert(id)
                } else {
                    playing.remove(id)
                }
                reportChange()
            }
        }
        reportChange()
    }

    private func reportChange() {
        let isPlaying = !playing.isEmpty
        guard isPlaying != reportedPlaying else { return }
        reportedPlaying = isPlaying
        onChange(isPlaying)
    }
}
