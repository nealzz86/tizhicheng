import SwiftUI
import SwiftData
import OpenScaleCore

struct MeasurementEditorView: View {
    let user: UserProfile
    let record: MeasurementRecord?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("healthKitAutoSync") private var autoSyncHealthKit = false

    @State private var date: Date
    @State private var texts: [MeasurementType: String]
    @State private var note: String
    @State private var showEmptyAlert = false

    init(user: UserProfile, record: MeasurementRecord?) {
        self.user = user
        self.record = record
        _date = State(initialValue: record?.date ?? .now)
        var initial: [MeasurementType: String] = [:]
        for type in MeasurementType.allCases {
            initial[type] = MeasurementEditorView.format(MeasurementEditorView.displayValue(record?[type], type: type, user: user))
        }
        _texts = State(initialValue: initial)
        _note = State(initialValue: record?.note ?? "")
    }

    // MARK: - Unit handling

    /// Converts a stored metric value into the unit the field shows.
    private static func displayValue(_ value: Double?, type: MeasurementType, user: UserProfile) -> Double? {
        guard let value else { return nil }
        if type.isMass {
            return UnitConverter.displayWeight(kilograms: value, unit: user.weightUnit)
        }
        if type.isLength {
            return UnitConverter.displayLength(centimeters: value, unit: user.lengthUnit)
        }
        return value
    }

    /// Converts a typed value back into the stored metric unit.
    private func storedValue(_ value: Double?, type: MeasurementType) -> Double? {
        guard let value else { return nil }
        if type.isMass {
            return UnitConverter.kilograms(fromDisplayWeight: value, unit: user.weightUnit)
        }
        if type.isLength {
            return UnitConverter.centimeters(fromDisplayLength: value, unit: user.lengthUnit)
        }
        return value
    }

    private static func format(_ value: Double?) -> String {
        guard let value else { return "" }
        if value == value.rounded() { return String(format: "%.0f", value) }
        return String(format: "%.1f", value)
    }

    private func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    private func typed(_ type: MeasurementType) -> Double? {
        storedValue(parse(texts[type] ?? ""), type: type)
    }

    private func binding(for type: MeasurementType) -> Binding<String> {
        Binding(
            get: { texts[type] ?? "" },
            set: { texts[type] = $0 }
        )
    }

    private var weightKg: Double? { typed(.weight) }

    private var bmiPreview: Double? {
        guard let weightKg else { return nil }
        return Metrics.bmi(weightKg: weightKg, heightCm: user.heightCm)
    }

    /// A filled value for the paired metric, so the form can show what will be derived.
    private func derived(_ type: MeasurementType) -> Double? {
        guard let weightKg, weightKg > 0 else { return nil }
        if let typed = typed(type) { return typed }
        if let pair = type.percentPair, let percent = typed(pair) {
            return Metrics.massKg(weightKg: weightKg, percent: percent)
        }
        if let pair = type.massPair, let mass = typed(pair) {
            return Metrics.percent(weightKg: weightKg, massKg: mass)
        }
        return nil
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("时间", selection: $date)
                }

                section(.basic)
                section(.fat)
                section(.muscle)
                section(.water)
                section(.other)
                circumferenceSection

                Section("备注") {
                    TextField("例如：早晨空腹", text: $note, axis: .vertical)
                        .lineLimit(2...4)
                }

                if record != nil {
                    Section {
                        LabeledContent("来源", value: record?.source.displayName ?? "—")
                    }
                }
            }
            .navigationTitle(record == nil ? "添加记录" : "编辑记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .fontWeight(.semibold)
                }
            }
            .alert("请至少填写一项指标", isPresented: $showEmptyAlert) {
                Button("好", role: .cancel) {}
            }
        }
    }

    @ViewBuilder
    private func section(_ category: MetricCategory) -> some View {
        Section(category.displayName) {
            ForEach(MeasurementType.types(in: category)) { type in
                if type.isDerived {
                    derivedRow(type)
                } else {
                    row(type)
                }
            }
            if category == .other {
                Button("按公式估算基础代谢") {
                    if let estimated = Metrics.bmrKcal(
                        weightKg: weightKg ?? 0,
                        heightCm: user.heightCm,
                        ageYears: user.ageYears,
                        gender: user.gender
                    ) {
                        texts[.bmr] = String(format: "%.0f", estimated)
                    }
                }
                .font(.footnote)
                .disabled(weightKg == nil)
            }
        }
    }

    /// A metric the app computes: shown, never typed.
    @ViewBuilder
    private func derivedRow(_ type: MeasurementType) -> some View {
        let preview = derivedPreview(type)
        LabeledContent(type.displayName) {
            if let preview {
                Text(preview)
                    .foregroundStyle(.secondary)
            } else {
                Text("—")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The value the app will compute for a derived metric, with its category for BMI.
    private func derivedPreview(_ type: MeasurementType) -> String? {
        switch type {
        case .bmi:
            guard let bmi = bmiPreview else { return nil }
            return "\(Fmt.bmi(bmi))（\(Metrics.bmiCategory(bmi))）"
        case .waistToHeight:
            guard let waist = typed(.waist),
                  let ratio = Metrics.waistToHeightRatio(waistCm: waist, heightCm: user.heightCm) else {
                return nil
            }
            return String(format: "%.2f", ratio)
        case .waistToHip:
            guard let waist = typed(.waist), let hip = typed(.hip),
                  let ratio = Metrics.waistToHipRatio(waistCm: waist, hipCm: hip) else {
                return nil
            }
            return String(format: "%.2f", ratio)
        default:
            return nil
        }
    }

    private var circumferenceSection: some View {
        Section(MetricCategory.circumference.displayName) {
            ForEach(MeasurementType.types(in: .circumference)) { type in
                if type.isDerived {
                    derivedRow(type)
                } else {
                    row(type)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ type: MeasurementType) -> some View {
        let unit = Fmt.metricUnit(type, user: user)
        NumberField(
            title: type.displayName,
            unit: unit,
            text: binding(for: type),
            keyboard: type.precision == 0 ? .numberPad : .decimalPad
        )
        if texts[type]?.isEmpty ?? true, let value = derived(type) {
            Text("将由体重推算：\(Fmt.number(value, digits: type.precision)) \(unit)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Saving

    private func save() {
        var sample = MeasurementSample(
            id: record?.id ?? UUID(),
            date: date,
            note: note.trimmingCharacters(in: .whitespacesAndNewlines),
            source: record?.source ?? .manual
        )
        for type in MeasurementType.allCases {
            sample[type] = typed(type)
        }
        sample.fillDerivedValues(heightCm: user.heightCm)
        sample.fillProfileDerivedValues(
            heightCm: user.heightCm,
            ageYears: user.ageYears,
            gender: user.gender
        )

        guard !sample.isEmpty else {
            showEmptyAlert = true
            return
        }

        if let record {
            record.apply(sample)
        } else {
            context.insert(MeasurementRecord(sample: sample, userID: user.id))
        }
        try? context.save()

        if autoSyncHealthKit {
            Task { await HealthKitService.shared.save(sample) }
        }
        dismiss()
    }
}
