import SwiftUI

enum ClipboardTheme {
    static func accent(for theme: ClipboardColorTheme, colorScheme: ColorScheme) -> Color {
        switch (theme, colorScheme) {
        case (.defaultTheme, .dark): Color(red: 1.0, green: 0.48, blue: 0.35) // #FF7A59
        case (.defaultTheme, _): Color(red: 0.85, green: 0.30, blue: 0.18) // #D94D2E
        case (.gray, .dark): Color(red: 0.63, green: 0.65, blue: 0.69) // #A1A7B0
        case (.gray, _): Color(red: 0.29, green: 0.33, blue: 0.39) // #4B5563
        case (.burgundy, .dark): Color(red: 0.90, green: 0.48, blue: 0.59) // #E67A96
        case (.burgundy, _): Color(red: 0.56, green: 0.12, blue: 0.23) // #8E1F3B
        }
    }

    static func accentBorder(for theme: ClipboardColorTheme, colorScheme: ColorScheme) -> Color {
        accent(for: theme, colorScheme: colorScheme)
    }

    static func canvas(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.105, green: 0.095, blue: 0.09)
            : Color(red: 0.985, green: 0.965, blue: 0.925)
    }

    static func surface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.15, green: 0.135, blue: 0.13)
            : Color(red: 1.0, green: 0.99, blue: 0.97)
    }

    static func rowSelection(for colorScheme: ColorScheme, theme: ClipboardColorTheme) -> Color {
        selection(for: colorScheme, theme: theme)
    }

    static func previewBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.22, green: 0.2, blue: 0.19)
            : Color(red: 0.96, green: 0.93, blue: 0.88)
    }

    static func historyCanvas(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.045, green: 0.045, blue: 0.06)
            : Color(red: 0.975, green: 0.97, blue: 0.96)
    }

    static func historySurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.075, green: 0.075, blue: 0.095)
            : Color.white.opacity(0.82)
    }

    static func historyControl(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.13, green: 0.13, blue: 0.16)
            : Color(red: 0.92, green: 0.91, blue: 0.9)
    }

    static func historySelection(for colorScheme: ColorScheme, theme: ClipboardColorTheme) -> Color {
        selection(for: colorScheme, theme: theme)
    }

    private static func selection(for colorScheme: ColorScheme, theme: ClipboardColorTheme) -> Color {
        switch (theme, colorScheme) {
        case (.defaultTheme, .dark): Color(red: 0.23, green: 0.11, blue: 0.09) // #3A1C17
        case (.defaultTheme, _): Color(red: 0.98, green: 0.88, blue: 0.85) // #FBE1D8
        case (.gray, .dark): Color(red: 0.13, green: 0.15, blue: 0.18) // #22262D
        case (.gray, _): Color(red: 0.90, green: 0.91, blue: 0.92) // #E5E7EB
        case (.burgundy, .dark): Color(red: 0.21, green: 0.07, blue: 0.12) // #35131E
        case (.burgundy, _): Color(red: 0.97, green: 0.87, blue: 0.90) // #F7DDE5
        }
    }
}
