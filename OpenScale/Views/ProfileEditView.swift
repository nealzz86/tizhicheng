import SwiftUI
import SwiftData
import OpenScaleCore

struct ProfileEditView: View {
    let user: UserProfile

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage("healthKitAutoSync") private var healthKitAutoSync = false

    @State private var name: String
    @State private var gender: Gender
    @State private var birthDate: Date
    @State private var unitSystem: UnitSystem
    @State private var heightText: String
    @State private var goalText: String

    init(user: UserProfile) {
        self.user = user
        _name = State(initialValue: user.name)
        _gender = State(initialValue: user.gender)
        _birthDate = State(initialValue: user.birthDate)
        _unitSystem = State(initialValue: user.unitSystem)
        _heightText = State(initialValue: String(format: "%.1f", UnitConverter.displayLength(
            centimeters: user.heightCm,
            unit: user.unitSystem.lengthUnit
        )))
        _goalText = State(initialValue: user.goalWeightKg.map {
            String(format: "%.1f", UnitConverter.displayWeight(kilograms: $0, unit: user.unitSystem.weightUnit))
        } ?? "")
    }

    private func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return Double(trimmed.replacingOccurrences(of: ",", with: "."))
    }

    private var bmiPreview: Double? {
        guard let heightCm = parse(heightText).map({
            UnitConverter.centimeters(fromDisplayLength: $0, unit: unitSystem.lengthUnit)
        }), heightCm > 0 else { return nil }
        guard let weight = latestWeightKg else { return nil }
        return Metrics.bmi(weightKg: weight, heightCm: heightCm)
    }

    @Query(sort: \MeasurementRecord.date, order: .reverse) private var records: [MeasurementRecord]
    private var latestWeightKg: Double? {
        records.first(where: { $0.userID == user.id && $0.weightKg != nil })?.weightKg
    }

    var body: some View {
        Form {
            Section("基本信息") {
                TextField("昵称", text: $name)
                Picker("性别", selection: $gender) {
                    ForEach(Gender.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                DatePicker("出生日期", selection: $birthDate, in: ...Date.now, displayedComponents: .date)
                LabeledContent("年龄", value: "\(Metrics.ageYears(birthDate: birthDate)) 岁")
            }

            Section("身体数据") {
                NumberField(title: "身高", unit: unitSystem.lengthUnit.symbol, text: $heightText)
                NumberField(title: "目标体重", unit: unitSystem.weightUnit.symbol, text: $goalText)
                if let bmiPreview {
                    LabeledContent("当前 BMI", value: "\(Fmt.bmi(bmiPreview))（\(Metrics.bmiCategory(bmiPreview))）")
                        .foregroundStyle(.secondary)
                }
            }

            Section("单位") {
                Picker("单位制", selection: $unitSystem) {
                    ForEach(UnitSystem.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .navigationTitle("个人资料")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
                    .fontWeight(.semibold)
            }
        }
        .onChange(of: unitSystem) { oldValue, newValue in
            convertFields(from: oldValue, to: newValue)
        }
    }

    private func convertFields(from old: UnitSystem, to new: UnitSystem) {
        guard old != new else { return }
        if let value = parse(heightText) {
            let cm = UnitConverter.centimeters(fromDisplayLength: value, unit: old.lengthUnit)
            heightText = String(format: "%.1f", UnitConverter.displayLength(centimeters: cm, unit: new.lengthUnit))
        }
        if let value = parse(goalText) {
            let kg = UnitConverter.kilograms(fromDisplayWeight: value, unit: old.weightUnit)
            goalText = String(format: "%.1f", UnitConverter.displayWeight(kilograms: kg, unit: new.weightUnit))
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        user.name = trimmedName.isEmpty ? user.name : trimmedName
        user.gender = gender
        user.birthDate = birthDate
        user.unitSystem = unitSystem

        let previousHeight = user.heightCm
        if let height = parse(heightText) {
            let cm = UnitConverter.centimeters(fromDisplayLength: height, unit: unitSystem.lengthUnit)
            if cm > 0 { user.heightCm = cm }
        }
        if let goal = parse(goalText) {
            user.goalWeightKg = UnitConverter.kilograms(fromDisplayWeight: goal, unit: unitSystem.weightUnit)
        } else {
            user.goalWeightKg = nil
        }

        try? context.save()

        // Keep 身高 in the Health app in step with the profile, so its BMI and body
        // composition use the same number this app does.
        if healthKitAutoSync, abs(user.heightCm - previousHeight) > 0.05 {
            let height = user.heightCm
            Task { await HealthKitService.shared.saveHeight(height) }
        }
        dismiss()
    }
}
