import SwiftUI
import OpenScaleCore

enum Fmt {
    static func number(_ value: Double?, digits: Int = 1) -> String {
        guard let value else { return "—" }
        return String(format: "%.\(digits)f", value)
    }

    static func metric(_ value: Double?, type: MeasurementType, user: UserProfile) -> String {
        guard let value else { return "—" }
        if type.isLength {
            let shown = UnitConverter.displayLength(centimeters: value, unit: user.lengthUnit)
            return "\(number(shown, digits: type.precision)) \(user.lengthUnit.symbol)"
        }
        if type.isMass {
            let shown = UnitConverter.displayWeight(kilograms: value, unit: user.weightUnit)
            return "\(number(shown, digits: type.precision)) \(user.weightUnit.symbol)"
        }
        return "\(number(value, digits: type.precision)) \(type.unitSymbol)"
    }

    /// The unit suffix for a metric in the user's units.
    static func metricUnit(_ type: MeasurementType, user: UserProfile) -> String {
        if type.isLength { return user.lengthUnit.symbol }
        if type.isMass { return user.weightUnit.symbol }
        return type.unitSymbol
    }

    static func weight(_ kilograms: Double?, unit: WeightUnit) -> String {
        guard let kilograms else { return "—" }
        return String(format: "%.1f %@", UnitConverter.displayWeight(kilograms: kilograms, unit: unit), unit.symbol)
    }

    static func delta(_ delta: Double, unit: WeightUnit) -> String {
        let value = UnitConverter.displayWeight(kilograms: abs(delta), unit: unit)
        let sign = delta > 0 ? "+" : (delta < 0 ? "−" : "")
        return String(format: "%@%.1f %@", sign, value, unit.symbol)
    }

    static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "今天" }
        if Calendar.current.isDateInYesterday(date) { return "昨天" }
        return date.formatted(.dateTime.year().month().day())
    }

    static func time(_ date: Date) -> String {
        date.formatted(.dateTime.hour().minute())
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(.dateTime.year().month().day().hour().minute())
    }

    static func bmi(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f", value)
    }

    static func icon(for type: MeasurementType) -> String {
        switch type {
        case .weight: return "scalemass.fill"
        case .bmi: return "figure.arms.open"
        case .bodyAge: return "hourglass"
        case .bodyFat: return "drop.fill"
        case .fatMass: return "drop.halffull"
        case .subcutaneousFat: return "drop"
        case .subcutaneousFatMass: return "drop.triangle"
        case .visceralFat: return "waveform.path.ecg"
        case .muscle: return "figure.strengthtraining.traditional"
        case .muscleMass: return "figure.strengthtraining.functional"
        case .skeletalMuscle: return "figure.core.training"
        case .skeletalMuscleMass: return "figure.cross.training"
        case .bonePercent: return "figure.stand"
        case .bone: return "figure.walk"
        case .bodyWater: return "humidity.fill"
        case .waterMass: return "humidity"
        case .protein: return "fork.knife"
        case .proteinMass: return "leaf.fill"
        case .leanBodyMass: return "figure.mixed.cardio"
        case .bmr: return "flame.fill"
        case .waist: return "ruler"
        case .hip: return "ruler.fill"
        case .chest: return "arrow.left.and.right"
        case .waistToHeight: return "arrow.up.and.down.text.horizontal"
        case .waistToHip: return "arrow.left.and.right.text.vertical"
        }
    }
}

/// A summary tile laid out like the ones in Health's Summary tab.
struct MetricCard: View {
    let title: String
    let value: String
    let systemImage: String
    var tint: Color = HealthTheme.accent
    /// Reference-range evaluation, when the metric has a published range.
    var status: MetricStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 26, height: 26)
                    .background(tint.opacity(0.15), in: Circle())
                Spacer(minLength: 2)
                if let status {
                    Text(status.label)
                        .font(.system(size: 9, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .foregroundStyle(HealthTheme.color(for: status))
                        .background(HealthTheme.color(for: status).opacity(0.14), in: Capsule())
                }
            }

            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Text(value)
                .font(.headline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(value == "—" ? Color.secondary : Color.primary)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(HealthTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.title3.weight(.bold))
            .foregroundStyle(.primary)
            .textCase(nil)
    }
}

struct EmptyHint: View {
    let title: String
    let message: String
    let systemImage: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

/// A number field that keeps its text state and reports the parsed value.
struct NumberField: View {
    let title: String
    let unit: String
    @Binding var text: String
    var keyboard: UIKeyboardType = .decimalPad

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("—", text: $text)
                .keyboardType(keyboard)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(maxWidth: 110)
            Text(unit)
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .leading)
        }
    }
}
