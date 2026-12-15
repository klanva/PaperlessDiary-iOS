import SwiftUI
import UIKit
import DiaryCore

enum GradeColorPalette {
    static func color(for average: Double?, thresholds: GradeThresholds) -> Color {
        guard let average else { return .secondary }
        return color(forGrade: thresholds.roundedGrade(for: average))
    }

    /// Keep small numbers readable against both the list and the tinted grade badges.
    static func color(forGrade grade: Int) -> Color {
        let light: UInt32
        let dark: UInt32
        switch grade {
        case 5: light = 0x086936; dark = 0x68E69F
        case 4: light = 0x1359AA; dark = 0x86C3FF
        case 3: light = 0x884A00; dark = 0xFFC26B
        default: light = 0xA5222A; dark = 0xFF9191
        }
        return Color(uiColor: UIColor { traits in
            let code = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((code >> 16) & 255) / 255,
                           green: CGFloat((code >> 8) & 255) / 255,
                           blue: CGFloat(code & 255) / 255, alpha: 1)
        })
    }
}
