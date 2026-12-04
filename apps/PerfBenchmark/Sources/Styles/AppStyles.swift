@_spi(Host) import SwiftOmniUI

/// The benchmark's styles: the shared look of each control type, resolved on the
/// Swift side so hosts receive concrete properties. Keeping color-scheme-aware
/// colors here means the app follows the system with nothing written per view.
enum AppStyles {
    // The sheet's builder closure is nonisolated, but a `Style<T>()` is
    // `@MainActor`; the app's `init` (a `@MainActor` `App` initializer) is the
    // isolated caller, so the sheet is built there.
    @MainActor static var sheet: StyleSheet {
        StyleSheet {
            Style<Text>()
                .foregroundStyle(Color(light: .black, dark: .white))
                .font(.system(size: 14))

            Style<Button>()
                .foregroundStyle(.white)
                .background(Color(light: Color("#512BD4"), dark: Color("#7B5CE0")))
                .font(.system(size: 13))
                .bold()
                .shape(.roundedRectangle(8))
                .contentPadding(EdgeInsets(12, 8))
        }
    }
}
