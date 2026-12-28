import SwiftUI
import UIKit

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    static func mooncastDynamic(light: UInt32, dark: UInt32) -> UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }
}

/// Shared colours. The onboarding screen is always dark; settings follow the system appearance.
enum Theme {
    static let accentHex: UInt32 = 0x2563EB
    static let accentUIColor = UIColor(hex: Theme.accentHex)
    static let accent = Color(uiColor: Theme.accentUIColor)

    static let darkBackgroundUIColor = UIColor(hex: 0x090C16)
    static let lightBackgroundUIColor = UIColor(hex: 0xF5F7FB)

    static let screenBackground = Color(uiColor: .mooncastDynamic(light: 0xF5F7FB, dark: 0x090C16))
    static let cardBackground = Color(uiColor: .mooncastDynamic(light: 0xFFFFFF, dark: 0x141A27))
    static let fieldBackground = Color(uiColor: .mooncastDynamic(light: 0xF1F5F9, dark: 0x0F1522))
    static let textPrimary = Color(uiColor: .mooncastDynamic(light: 0x0F172A, dark: 0xF1F5F9))
    static let textSecondary = Color(uiColor: .mooncastDynamic(light: 0x64748B, dark: 0x94A3B8))
    static let separator = Color(uiColor: .mooncastDynamic(light: 0xE2E8F0, dark: 0x243044))
    static let danger = Color(uiColor: UIColor(hex: 0xDC2626))
    static let success = Color(uiColor: UIColor(hex: 0x16A34A))
}
