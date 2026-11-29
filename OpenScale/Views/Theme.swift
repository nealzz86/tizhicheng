import SwiftUI
import OpenScaleCore

/// Colors and card styling that follow the Apple Health app.
enum HealthTheme {
    /// Health's signature red/pink tint.
    static let accent = Color.dynamic(light: 0xFF2D55, dark: 0xFF375F)

    /// The card fill Health uses on its grouped background.
    static let card = Color(.secondarySystemGroupedBackground)
    static let pageBackground = Color(.systemGroupedBackground)

    /// Health uses teal for BMI.
    static let bmi = Color.dynamic(light: 0x30B0C7, dark: 0x40C8E0)

    static func color(for type: MeasurementType) -> Color {
        switch type {
        case .weight: return Color.dynamic(light: 0xAF52DE, dark: 0xBF5AF2)
        case .bmi: return bmi
        case .bodyAge: return Color.dynamic(light: 0x5AC8FA, dark: 0x7BD7FB)
        case .bodyFat: return Color.dynamic(light: 0xFF9500, dark: 0xFF9F0A)
        case .fatMass: return Color.dynamic(light: 0xFF8A00, dark: 0xFFA033)
        case .subcutaneousFat: return Color.dynamic(light: 0xFFB340, dark: 0xFFC061)
        case .subcutaneousFatMass: return Color.dynamic(light: 0xFFC670, dark: 0xFFD08C)
        case .visceralFat: return Color.dynamic(light: 0xFF2D55, dark: 0xFF375F)
        case .muscle: return Color.dynamic(light: 0x34C759, dark: 0x30D158)
        case .muscleMass: return Color.dynamic(light: 0x28A745, dark: 0x34C759)
        case .skeletalMuscle: return Color.dynamic(light: 0x2FBF71, dark: 0x3FD180)
        case .skeletalMuscleMass: return Color.dynamic(light: 0x1F9E5C, dark: 0x2EB26C)
        case .bonePercent: return Color.dynamic(light: 0xB59372, dark: 0xC4A386)
        case .bone: return Color.dynamic(light: 0xA2845E, dark: 0xB59372)
        case .bodyWater: return Color.dynamic(light: 0x32ADE6, dark: 0x64D2FF)
        case .waterMass: return Color.dynamic(light: 0x0A84FF, dark: 0x409CFF)
        case .protein: return Color.dynamic(light: 0x64A8E0, dark: 0x84BCEA)
        case .proteinMass: return Color.dynamic(light: 0x4B8BC9, dark: 0x6BA4D9)
        case .leanBodyMass: return Color.dynamic(light: 0x8E7CF0, dark: 0xA194F5)
        case .bmr: return Color.dynamic(light: 0xFF7A1A, dark: 0xFF8F3D)
        case .waist: return Color.dynamic(light: 0x5856D6, dark: 0x5E5CE6)
        case .hip: return Color.dynamic(light: 0xAF52DE, dark: 0xBF5AF2)
        case .chest: return Color.dynamic(light: 0xFF2D55, dark: 0xFF375F)
        case .waistToHeight: return Color.dynamic(light: 0x5856D6, dark: 0x5E5CE6)
        case .waistToHip: return Color.dynamic(light: 0xAF52DE, dark: 0xBF5AF2)
        }
    }

    /// Colour for a reference-range label. 正常 is the Health green, the two
    /// middle bands use orange, and 偏低 / 过高 use the red accent.
    static func color(for status: MetricStatus) -> Color {
        switch status.level {
        case .normal: return Color.dynamic(light: 0x34C759, dark: 0x30D158)
        case .elevated: return Color.dynamic(light: 0xFF9500, dark: 0xFF9F0A)
        case .low, .high: return Color.dynamic(light: 0xFF2D55, dark: 0xFF375F)
        }
    }

    static func color(for source: MeasurementSource) -> Color {
        switch source {
        case .bluetooth: return Color.dynamic(light: 0x007AFF, dark: 0x0A84FF)
        case .healthKit: return Color.dynamic(light: 0xFF2D55, dark: 0xFF375F)
        case .imported: return Color.dynamic(light: 0x5856D6, dark: 0x5E5CE6)
        case .manual: return Color.dynamic(light: 0x8E8E93, dark: 0x98989D)
        }
    }

    static func color(for category: String) -> Color {
        switch category {
        case "正常": return Color.dynamic(light: 0x34C759, dark: 0x30D158)
        case "偏瘦": return Color.dynamic(light: 0x32ADE6, dark: 0x64D2FF)
        case "超重": return Color.dynamic(light: 0xFF9500, dark: 0xFF9F0A)
        default: return Color.dynamic(light: 0xFF2D55, dark: 0xFF375F)
        }
    }
}

extension Color {
    /// Builds a color that adapts to light and dark appearance from two hex values.
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

/// A Health-style card: white surface, rounded corners, no shadow.
struct HealthCard: ViewModifier {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(HealthTheme.card, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func healthCard(padding: CGFloat = 16, cornerRadius: CGFloat = 18) -> some View {
        modifier(HealthCard(padding: padding, cornerRadius: cornerRadius))
    }
}
