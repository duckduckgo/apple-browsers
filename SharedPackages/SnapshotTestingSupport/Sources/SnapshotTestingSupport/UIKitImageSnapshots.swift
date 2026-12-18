//
//  UIKitImageSnapshots.swift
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

#if os(iOS)
import SnapshotTesting
import SwiftUI
import UIKit
import XCTest

@MainActor
public func assertImageSnapshot(
    matching view: UIView,
    strategy: SnapshotImageStrategy = .allAppearances,
    size: SnapshotImageSize,
    record: Bool = false,
    precision: Float = 0.9999,
    perceptualPrecision: Float = 0.98,
    fileID: StaticString = #fileID,
    file: StaticString = #filePath,
    testName: String = #function,
    line: UInt = #line,
    column: UInt = #column
) {
    guard !SnapshotSkipMode.skipIfEnabled(testName: testName) else { return }

    let configurations = strategy.configurations(for: .iOS, size: size)
    guard assertSnapshotConfigurations(configurations, fileID: fileID, file: file, line: line, column: column) else { return }
    guard assertSnapshotEnvironment(fileID: fileID, file: file, line: line, column: column) else { return }

    for configuration in configurations {
        view.overrideUserInterfaceStyle = configuration.appearance.userInterfaceStyle
        let snapshotSize = resolvedSize(for: view, configuration: configuration, size: size)

        assertSnapshot(
            of: view,
            as: .image(
                drawHierarchyInKeyWindow: false,
                precision: precision,
                perceptualPrecision: perceptualPrecision,
                size: snapshotSize,
                traits: configuration.traits
            ).normalizedToSRGB,
            named: configuration.name,
            record: SnapshotRecordMode.snapshotTestingRecord(record: record),
            snapshotDirectory: snapshotReferenceDirectory(file: file),
            fileID: fileID,
            file: file,
            testName: testName,
            line: line,
            column: column
        )
    }
}

@MainActor
public func assertImageSnapshot(
    matching viewController: UIViewController,
    strategy: SnapshotImageStrategy = .allAppearances,
    size: SnapshotImageSize,
    record: Bool = false,
    precision: Float = 0.9999,
    perceptualPrecision: Float = 0.98,
    fileID: StaticString = #fileID,
    file: StaticString = #filePath,
    testName: String = #function,
    line: UInt = #line,
    column: UInt = #column
) {
    guard !SnapshotSkipMode.skipIfEnabled(testName: testName) else { return }

    let configurations = strategy.configurations(for: .iOS, size: size)
    guard assertSnapshotConfigurations(configurations, fileID: fileID, file: file, line: line, column: column) else { return }
    guard assertSnapshotEnvironment(fileID: fileID, file: file, line: line, column: column) else { return }

    for configuration in configurations {
        viewController.overrideUserInterfaceStyle = configuration.appearance.userInterfaceStyle
        let snapshotSize = resolvedSize(for: viewController, configuration: configuration, size: size)

        assertSnapshot(
            of: viewController,
            as: .image(
                drawHierarchyInKeyWindow: false,
                precision: precision,
                perceptualPrecision: perceptualPrecision,
                size: snapshotSize,
                traits: configuration.traits
            ).normalizedToSRGB,
            named: configuration.name,
            record: SnapshotRecordMode.snapshotTestingRecord(record: record),
            snapshotDirectory: snapshotReferenceDirectory(file: file),
            fileID: fileID,
            file: file,
            testName: testName,
            line: line,
            column: column
        )
    }
}

@MainActor
public func assertImageSnapshot<Value: SwiftUI.View>(
    matching view: Value,
    strategy: SnapshotImageStrategy = .allAppearances,
    size: SnapshotImageSize,
    record: Bool = false,
    precision: Float = 0.9999,
    perceptualPrecision: Float = 0.98,
    drawHierarchyInKeyWindow: Bool = false,
    fileID: StaticString = #fileID,
    file: StaticString = #filePath,
    testName: String = #function,
    line: UInt = #line,
    column: UInt = #column
) {
    guard !SnapshotSkipMode.skipIfEnabled(testName: testName) else { return }

    let configurations = strategy.configurations(for: .iOS, size: size)
    guard assertSnapshotConfigurations(configurations, fileID: fileID, file: file, line: line, column: column) else { return }
    guard assertSnapshotEnvironment(fileID: fileID, file: file, line: line, column: column) else { return }
    guard assertKeyWindowAvailable(if: drawHierarchyInKeyWindow, fileID: fileID, file: file, line: line, column: column) else { return }

    for configuration in configurations {
        let rootView = view.environment(\.colorScheme, configuration.appearance.colorScheme)
        let dedicatedKeyWindow = drawHierarchyInKeyWindow ? DedicatedSnapshotKeyWindow() : nil
        defer { dedicatedKeyWindow?.tearDown() }
        assertSwiftUIImageSnapshot(
            of: rootView,
            configuration: configuration,
            size: size,
            record: record,
            precision: precision,
            perceptualPrecision: perceptualPrecision,
            drawHierarchyInKeyWindow: drawHierarchyInKeyWindow,
            fileID: fileID,
            file: file,
            testName: testName,
            line: line,
            column: column
        )
    }
}

@MainActor
private func resolvedSize(
    for view: UIView,
    configuration: SnapshotImageConfiguration,
    size: SnapshotImageSize
) -> CGSize? {
    if let width = size.fixedConstrainedWidth {
        return constrainedSize(for: view, width: width)
    }

    return size.resolvedSize(
        for: configuration,
        defaultSize: SnapshotDevice.iPhoneDefault.size
    ) ?? intrinsicSize(for: view)
}

@MainActor
private func resolvedSize(
    for viewController: UIViewController,
    configuration: SnapshotImageConfiguration,
    size: SnapshotImageSize
) -> CGSize? {
    viewController.loadViewIfNeeded()

    if let width = size.fixedConstrainedWidth {
        return constrainedSize(for: viewController.view, width: width)
    }

    return size.resolvedSize(
        for: configuration,
        defaultSize: SnapshotDevice.iPhoneDefault.size
    ) ?? intrinsicSize(for: viewController.view)
}

@MainActor
private func intrinsicSize(for view: UIView) -> CGSize? {
    view.setNeedsLayout()
    view.layoutIfNeeded()

    if view.intrinsicContentSize.isRenderableSnapshotSize {
        return view.intrinsicContentSize
    }

    let fittingSize = view.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
    if fittingSize.isRenderableSnapshotSize {
        return fittingSize
    }

    if view.frame.size.isRenderableSnapshotSize {
        return view.frame.size
    }

    return nil
}

@MainActor
private func constrainedSize(for view: UIView, width: CGFloat) -> CGSize? {
    view.setNeedsLayout()
    view.layoutIfNeeded()

    let fittingSize = view.systemLayoutSizeFitting(
        CGSize(width: width, height: UIView.layoutFittingCompressedSize.height),
        withHorizontalFittingPriority: .required,
        verticalFittingPriority: .fittingSizeLevel
    )

    if fittingSize.height.isRenderableSnapshotDimension {
        return CGSize(width: width, height: fittingSize.height)
    }

    if view.frame.height.isRenderableSnapshotDimension {
        return CGSize(width: width, height: view.frame.height)
    }

    return nil
}

@MainActor
private func assertSwiftUIImageSnapshot<Value: SwiftUI.View>(
    of view: Value,
    configuration: SnapshotImageConfiguration,
    size: SnapshotImageSize,
    record: Bool,
    precision: Float,
    perceptualPrecision: Float,
    drawHierarchyInKeyWindow: Bool,
    fileID: StaticString,
    file: StaticString,
    testName: String,
    line: UInt,
    column: UInt
) {
    switch size {
    case .intrinsicContentSize:
        assertSnapshot(
            of: view.fixedSize(),
            as: .image(
                drawHierarchyInKeyWindow: drawHierarchyInKeyWindow,
                precision: precision,
                perceptualPrecision: perceptualPrecision,
                layout: .sizeThatFits,
                traits: configuration.traits
            ).normalizedToSRGB,
            named: configuration.name,
            record: SnapshotRecordMode.snapshotTestingRecord(record: record),
            snapshotDirectory: snapshotReferenceDirectory(file: file),
            fileID: fileID,
            file: file,
            testName: testName,
            line: line,
            column: column
        )

    case .constrainedWidth:
        assertSnapshot(
            of: view.frame(width: SnapshotDevice.iPhoneDefault.size.width).fixedSize(),
            as: .image(
                drawHierarchyInKeyWindow: drawHierarchyInKeyWindow,
                precision: precision,
                perceptualPrecision: perceptualPrecision,
                layout: .sizeThatFits,
                traits: configuration.traits
            ).normalizedToSRGB,
            named: configuration.name,
            record: SnapshotRecordMode.snapshotTestingRecord(record: record),
            snapshotDirectory: snapshotReferenceDirectory(file: file),
            fileID: fileID,
            file: file,
            testName: testName,
            line: line,
            column: column
        )

    case .sheet:
        let snapshotSize = size.resolvedSize(
            for: configuration,
            defaultSize: SnapshotDevice.iPhoneDefault.size
        ) ?? SnapshotDevice.iPhoneDefault.size

        assertSnapshot(
            of: SheetSnapshotContainer(
                content: view,
                snapshotSize: snapshotSize,
                isPad: configuration.device == .iPadDefault
            ),
            as: .image(
                drawHierarchyInKeyWindow: drawHierarchyInKeyWindow,
                precision: precision,
                perceptualPrecision: perceptualPrecision,
                layout: .fixed(width: snapshotSize.width, height: snapshotSize.height),
                traits: configuration.traits
            ).normalizedToSRGB,
            named: configuration.name,
            record: SnapshotRecordMode.snapshotTestingRecord(record: record),
            snapshotDirectory: snapshotReferenceDirectory(file: file),
            fileID: fileID,
            file: file,
            testName: testName,
            line: line,
            column: column
        )

    case .screen, .tallScreen, .fixed:
        let snapshotSize = size.resolvedSize(
            for: configuration,
            defaultSize: SnapshotDevice.iPhoneDefault.size
        ) ?? SnapshotDevice.iPhoneDefault.size

        assertSnapshot(
            of: view,
            as: .image(
                drawHierarchyInKeyWindow: drawHierarchyInKeyWindow,
                precision: precision,
                perceptualPrecision: perceptualPrecision,
                layout: .fixed(width: snapshotSize.width, height: snapshotSize.height),
                traits: configuration.traits
            ).normalizedToSRGB,
            named: configuration.name,
            record: SnapshotRecordMode.snapshotTestingRecord(record: record),
            snapshotDirectory: snapshotReferenceDirectory(file: file),
            fileID: fileID,
            file: file,
            testName: testName,
            line: line,
            column: column
        )
    }
}

private enum PhoneSheetMetrics {
    static let screenInset: CGFloat = 8
    static let cornerRadius: CGFloat = 40
    static let homeIndicatorInset: CGFloat = 34
    static let grabberSize = CGSize(width: 56, height: 4)
    static let grabberTopOffset: CGFloat = 6
    static let backdropDimOpacity: Double = 0.2
}

private struct SheetSnapshotContainer<Content: SwiftUI.View>: SwiftUI.View {
    let content: Content
    let snapshotSize: CGSize
    let isPad: Bool

    var body: some SwiftUI.View {
        ZStack(alignment: alignment) {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea()

            if isPad {
                content
                    .frame(width: contentWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .clipped()
            } else {
                Color.black
                    .opacity(PhoneSheetMetrics.backdropDimOpacity)
                    .ignoresSafeArea()

                content
                    .frame(width: contentWidth)
                    .bottomSafeAreaPadding(PhoneSheetMetrics.homeIndicatorInset)
                    .fixedSize(horizontal: false, vertical: true)
                    .overlay(alignment: .top) {
                        Capsule()
                            .fill(Color(uiColor: .tertiaryLabel))
                            .frame(width: PhoneSheetMetrics.grabberSize.width, height: PhoneSheetMetrics.grabberSize.height)
                            .padding(.top, PhoneSheetMetrics.grabberTopOffset)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: PhoneSheetMetrics.cornerRadius, style: .continuous))
                    .padding(.bottom, PhoneSheetMetrics.screenInset)
            }
        }
        .frame(width: snapshotSize.width, height: snapshotSize.height)
    }

    private var alignment: Alignment {
        isPad ? .center : .bottom
    }

    private var contentWidth: CGFloat {
        max(snapshotSize.width - horizontalPadding * 2, 1)
    }

    private var horizontalPadding: CGFloat {
        isPad ? 140 : PhoneSheetMetrics.screenInset
    }
}

private extension SwiftUI.View {

    @ViewBuilder
    func bottomSafeAreaPadding(_ length: CGFloat) -> some SwiftUI.View {
        if #available(iOS 17, *) {
            safeAreaPadding(.bottom, length)
        } else {
            padding(.bottom, length)
        }
    }
}

extension Snapshotting where Format == UIImage {
    var normalizedToSRGB: Snapshotting {
        var normalizedDiffing = diffing
        let fromData = diffing.fromData
        normalizedDiffing.fromData = { fromData($0).normalizedToSRGB() }
        return Snapshotting(pathExtension: pathExtension, diffing: normalizedDiffing) { value in
            snapshot(value).map { $0.normalizedToSRGB() }
        }
    }
}

extension UIImage {
    func normalizedToSRGB() -> UIImage {
        guard let cgImage, !cgImage.isEightBitSRGB,
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: cgImage.width,
                height: cgImage.height,
                bitsPerComponent: 8,
                bytesPerRow: cgImage.width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return self }

        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: cgImage.width, height: cgImage.height))
        guard let normalized = context.makeImage() else { return self }
        return UIImage(cgImage: normalized, scale: scale, orientation: imageOrientation)
    }
}

private extension CGImage {
    var isEightBitSRGB: Bool {
        bitsPerComponent == 8
            && bitsPerPixel == 32
            && !bitmapInfo.contains(.floatComponents)
            && colorSpace?.name == CGColorSpace.sRGB
    }
}

private extension SnapshotImageConfiguration {
    var traits: UITraitCollection {
        var traits = [
            UITraitCollection(displayScale: CGFloat(SnapshotEnvironment.expectedIOSDisplayScale)),
            UITraitCollection(userInterfaceStyle: appearance.userInterfaceStyle)
        ]

        if let device {
            traits.append(device.traits)
        }

        return UITraitCollection(traitsFrom: traits)
    }
}

private extension SnapshotDevice {
    var traits: UITraitCollection {
        UITraitCollection(traitsFrom: [
            UITraitCollection(userInterfaceIdiom: userInterfaceIdiom),
            UITraitCollection(horizontalSizeClass: horizontalSizeClass),
            UITraitCollection(verticalSizeClass: verticalSizeClass)
        ])
    }
}

@MainActor
private func assertKeyWindowAvailable(
    if drawHierarchyInKeyWindow: Bool,
    fileID: StaticString,
    file: StaticString,
    line: UInt,
    column: UInt
) -> Bool {
    guard drawHierarchyInKeyWindow, !hasKeyWindow else { return true }

    recordSnapshotIssue(
        "drawHierarchyInKeyWindow requires an app-hosted test target (e.g. iOS/DuckDuckGoTests); package test targets have no key window.",
        fileID: fileID,
        file: file,
        line: line,
        column: column
    )
    return false
}

@MainActor
private var sharedApplication: UIApplication? {
    let sharedApplication = NSSelectorFromString("sharedApplication")
    guard UIApplication.responds(to: sharedApplication) else { return nil }
    return UIApplication.perform(sharedApplication)?.takeUnretainedValue() as? UIApplication
}

@MainActor
private var hasKeyWindow: Bool {
    guard let application = sharedApplication else { return false }

    return application.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)
        .contains(where: \.isKeyWindow)
}

/// An empty key window for one `drawHierarchyInKeyWindow` snapshot.
///
/// SnapshotTesting draws into whatever window is key. In an app-hosted test run, that can be a window that an earlier
/// test left behind, with its view controllers and views, and the snapshot then renders that state. A new window
/// gives every snapshot the same empty starting point.
@MainActor
private final class DedicatedSnapshotKeyWindow {
    private let window: UIWindow

    init?() {
        guard let scene = sharedApplication?.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return nil }
        window = UIWindow(windowScene: scene)
        window.makeKeyAndVisible()
    }

    func tearDown() {
        window.rootViewController = nil
        window.isHidden = true
        window.windowScene = nil
    }
}

private extension SnapshotAppearance {
    var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .light:
            return .light
        case .dark:
            return .dark
        }
    }
}

private extension CGSize {
    var isRenderableSnapshotSize: Bool {
        width.isRenderableSnapshotDimension && height.isRenderableSnapshotDimension
    }
}

private extension CGFloat {
    var isRenderableSnapshotDimension: Bool {
        isFinite && self > 0
    }
}
#endif
