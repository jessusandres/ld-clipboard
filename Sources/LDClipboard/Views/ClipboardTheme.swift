import SwiftUI

enum ClipboardTheme {
    static let coral = Color(red: 0.94, green: 0.37, blue: 0.25)
    static let coralBorder = Color(red: 0.98, green: 0.58, blue: 0.48)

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

    static func rowSelection(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.31, green: 0.16, blue: 0.13)
            : Color(red: 1.0, green: 0.90, blue: 0.85)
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

    static func historySelection(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.14, green: 0.14, blue: 0.18)
            : Color(red: 0.9, green: 0.86, blue: 0.82)
    }
}
