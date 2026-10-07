import SwiftUI
import Testing
import UIKit
@testable import Eddy

/// The UIKit bars SwiftUI draws (navigation titles, bar buttons, segmented controls) in JetBrains Mono: scaled with
/// Dynamic Type up to a cap, and restyled when the text size changes, not only when the palette does.
@MainActor
struct UIKitAppearanceTests {
    private func font(_ attributes: [NSAttributedString.Key: Any]?) -> UIFont? {
        attributes?[.font] as? UIFont
    }

    @Test func barFontsScaleUpToTheirCaps() {
        #expect(UIFont.eddy(.display, typeSize: .large).pointSize == 34)
        #expect(UIFont.eddy(.display, maximumPointSize: 40, typeSize: .accessibility5).pointSize == 40)
        #expect(UIFont.eddy(.headline, maximumPointSize: 22, typeSize: .accessibility5).pointSize == 22)
        #expect(UIFont.eddy(.headline, typeSize: .xSmall).pointSize < UIFont.eddy(.headline, typeSize: .large).pointSize)
    }

    @Test func navigationTitlesAreCapped() {
        let huge = EddyUIKitAppearance.navigationAppearance(.book, typeSize: .accessibility5, transparent: false)
        #expect((font(huge.titleTextAttributes)?.pointSize ?? .infinity) <= EddyUIKitAppearance.Cap.title)
        #expect((font(huge.largeTitleTextAttributes)?.pointSize ?? .infinity) <= EddyUIKitAppearance.Cap.largeTitle)
        #expect((font(huge.buttonAppearance.normal.titleTextAttributes)?.pointSize ?? .infinity)
                <= EddyUIKitAppearance.Cap.button)
        let normal = EddyUIKitAppearance.navigationAppearance(.book, typeSize: .large, transparent: false)
        #expect(font(normal.largeTitleTextAttributes)?.pointSize == 34)
    }

    @Test func segmentsAreCapped() {
        let control = UISegmentedControl(items: ["A", "B"])
        EddyUIKitAppearance.configure(control, .book, typeSize: .accessibility5)
        #expect((font(control.titleTextAttributes(for: .normal))?.pointSize ?? .infinity)
                <= EddyUIKitAppearance.Cap.segment)
    }

    @Test func aTextSizeChangeRestylesTheBars() {
        EddyUIKitAppearance.apply(.book, typeSize: .large)
        let before = font(UINavigationBar.appearance().standardAppearance.titleTextAttributes)?.pointSize ?? 0
        EddyUIKitAppearance.apply(.book, typeSize: .xxxLarge)
        let after = font(UINavigationBar.appearance().standardAppearance.titleTextAttributes)?.pointSize ?? 0
        EddyUIKitAppearance.apply(.book, typeSize: .large)
        #expect(after > before)
    }
}

/// Settings → Appearance also sets the windows' interface style, so going back to System clears a forced one.
@MainActor
struct InterfaceStyleTests {
    @Test func appearancesMapToInterfaceStyles() {
        #expect(EddyAppearance.book.interfaceStyle == .light)
        #expect(EddyAppearance.light.interfaceStyle == .light)
        #expect(EddyAppearance.dark.interfaceStyle == .dark)
        #expect(EddyAppearance.system.interfaceStyle == .unspecified)
    }

    @Test func applyingSetsAndClearsAWindowsOverride() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        EddyUIKitAppearance.applyInterfaceStyle(.dark, to: [window])
        #expect(window.overrideUserInterfaceStyle == .dark)
        EddyUIKitAppearance.applyInterfaceStyle(.system, to: [window])
        #expect(window.overrideUserInterfaceStyle == .unspecified)
    }
}
