import AppKit
import BatonUI
import SwiftUI

// `swift run BatonPreview <dir> intro` — frames of the launch animation at fixed instants, light and dark.

@MainActor
func renderIntroPreviews() {
    for dark in [false, true] {
        for t in [0.3, 0.55, 0.9, 1.15, 1.5, 2.2, 2.6, 4.0] {
            do { try renderNativeView(IntroView(mode: .full, frozenAt: t), name: "intro-full-\(String(format: "%.2f", t))", dark: dark,
                                      width: IntroView.size.width, clear: true) }
            catch { print("failed intro \(t): \(error)") }
        }
        for t in [0.5, 1.1, 1.9] {
            do { try renderNativeView(IntroView(mode: .splash, frozenAt: t), name: "intro-splash-\(String(format: "%.1f", t))", dark: dark,
                                      width: IntroView.splashSize.width, clear: true) }
            catch { print("failed splash \(t): \(error)") }
        }
    }
}
