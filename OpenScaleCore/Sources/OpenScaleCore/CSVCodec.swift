import Foundation

/// RFC 4180 style CSV import/export for measurements.
///
/// The header is the full metric set. Older exports only carried a subset —
/// `decode` looks columns up by name, so both shapes import fine.
public enum CSVCodec {
    public static let header = [
        "date",
        "weight_kg",
        "bmi",
        "body_age",
        "body_fat_percent",
        "fat_mass_kg",
        "subcutaneous_fat_percent",
        "subcutaneous_fat_kg",
        "visceral_fat",
        "muscle_percent",
        "muscle_mass_kg",
        "skeletal_muscle_percent",
        "skeletal_muscle_kg",
        "bone_percent",
        "bone_kg",
        "body_water_percent",
        "water_mass_kg",
        "protein_percent",
        "protein_mass_kg",
        "lean_body_mass_kg",
        "bmr_kcal",
        "waist_cm",
        "hip_cm",
        "chest_cm",
        "waist_to_height",
        "waist_to_hip",
        "note"
    ]

    public static func encode(_ samples: [MeasurementSample], user: UserSample? = nil) -> String {
        let formatter = isoFormatter()
        var lines = [header.joined(separator: ",")]
        for sample in samples.sorted(by: { $0.date < $1.date }) {
            let fields: [String] = [
                formatter.string(from: sample.date),
                number(sample.weightKg),
                number(sample.bmi),
                number(sample.bodyAge),
                number(sample.bodyFatPercent),
                number(sample.fatMassKg),
                number(sample.subcutaneousFatPercent),
                number(sample.subcutaneousFatMassKg),
                number(sample.visceralFat),
                number(sample.musclePercent),
                number(sample.muscleMassKg),
                number(sample.skeletalMusclePercent),
                number(sample.skeletalMuscleMassKg),
                number(sample.bonePercent),
                number(sample.boneKg),
                number(sample.bodyWaterPercent),
                number(sample.waterMassKg),
                number(sample.proteinPercent),
                number(sample.proteinMassKg),
                number(sample.leanBodyMassKg),
                number(sample.bmrKcal),
                number(sample.waistCm),
                number(sample.hipCm),
                number(sample.chestCm),
                number(sample.waistToHeightRatio),
                number(sample.waistToHipRatio),
                sample.note
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    public static func decode(_ text: String) -> [MeasurementSample] {
        let rows = parseRows(text)
        guard let headerRow = rows.first else { return [] }

        let normalizedHeader = headerRow.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        var index: [String: Int] = [:]
        for (position, name) in normalizedHeader.enumerated() where index[name] == nil {
            index[name] = position
        }

        func field(_ row: [String], _ names: String...) -> String? {
            for name in names {
                if let position = index[name], position < row.count {
                    let value = row[position].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty { return value }
                }
            }
            return nil
        }

        var samples: [MeasurementSample] = []
        for row in rows.dropFirst() where !row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            let dateRaw = field(row, "date", "time", "日期") ?? ""
            guard let date = parseDate(dateRaw) else { continue }
            let sample = MeasurementSample(
                date: date,
                weightKg: numeric(field(row, "weight_kg", "weight", "体重")),
                bmi: numeric(field(row, "bmi", "身体质量指数")),
                bodyAge: numeric(field(row, "body_age", "身体年龄")),
                bodyFatPercent: numeric(field(row, "body_fat_percent", "bodyfat", "体脂率")),
                fatMassKg: numeric(field(row, "fat_mass_kg", "脂肪量")),
                subcutaneousFatPercent: numeric(field(row, "subcutaneous_fat_percent", "皮下脂肪率")),
                subcutaneousFatMassKg: numeric(field(row, "subcutaneous_fat_kg", "皮下脂肪量")),
                visceralFat: numeric(field(row, "visceral_fat", "内脏脂肪")),
                musclePercent: numeric(field(row, "muscle_percent", "muscle", "肌肉率")),
                muscleMassKg: numeric(field(row, "muscle_mass_kg", "肌肉量")),
                skeletalMusclePercent: numeric(field(row, "skeletal_muscle_percent", "骨骼肌率")),
                skeletalMuscleMassKg: numeric(field(row, "skeletal_muscle_kg", "骨骼肌量")),
                bonePercent: numeric(field(row, "bone_percent", "骨率")),
                boneKg: numeric(field(row, "bone_kg", "bone", "骨量")),
                bodyWaterPercent: numeric(field(row, "body_water_percent", "water", "体水分率", "体水分")),
                waterMassKg: numeric(field(row, "water_mass_kg", "体水分量")),
                proteinPercent: numeric(field(row, "protein_percent", "蛋白质率")),
                proteinMassKg: numeric(field(row, "protein_mass_kg", "蛋白质量")),
                leanBodyMassKg: numeric(field(row, "lean_body_mass_kg", "去脂体重")),
                bmrKcal: numeric(field(row, "bmr_kcal", "bmr", "基础代谢率", "基础代谢")),
                waistCm: numeric(field(row, "waist_cm", "waist", "腰围")),
                hipCm: numeric(field(row, "hip_cm", "hip", "臀围")),
                chestCm: numeric(field(row, "chest_cm", "chest", "胸围")),
                waistToHeightRatio: numeric(field(row, "waist_to_height", "腰高比")),
                waistToHipRatio: numeric(field(row, "waist_to_hip", "腰臀比")),
                note: field(row, "note", "备注") ?? "",
                source: .imported
            )
            guard !sample.isEmpty else { continue }
            samples.append(sample)
        }
        return samples
    }

    // MARK: - Helpers

    private static func numeric(_ raw: String?) -> Double? {
        guard var raw else { return nil }
        raw = raw.replacingOccurrences(of: ",", with: ".")
        return Double(raw)
    }

    private static func isoFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }

    private static func parseDate(_ raw: String) -> Date? {
        if raw.isEmpty { return nil }
        if let date = isoFormatter().date(from: raw) { return date }

        let fallbackFormats = [
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy/MM/dd"
        ]
        for format in fallbackFormats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = .current
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) { return date }
        }
        return nil
    }

    private static func number(_ value: Double?) -> String {
        guard let value else { return "" }
        if value == value.rounded() {
            return String(format: "%.0f", value)
        }
        return String(format: "%.2f", value)
    }

    private static func escape(_ field: String) -> String {
        if field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r") {
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return field
    }

    /// Splits RFC 4180 text into rows, honouring quoted fields and embedded newlines.
    public static func parseRows(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var index = text.startIndex

        func endField() {
            row.append(field)
            field = ""
        }

        func endRow() {
            endField()
            rows.append(row)
            row = []
        }

        while index < text.endIndex {
            let character = text[index]
            if inQuotes {
                if character == "\"" {
                    let next = text.index(after: index)
                    if next < text.endIndex, text[next] == "\"" {
                        field.append("\"")
                        index = next
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(character)
                }
            } else {
                switch character {
                case "\"":
                    inQuotes = true
                case ",":
                    endField()
                default:
                    // Character.isNewline treats CRLF as one character.
                    if character.isNewline {
                        endRow()
                    } else {
                        field.append(character)
                    }
                }
            }
            index = text.index(after: index)
        }

        if !field.isEmpty || !row.isEmpty {
            endRow()
        }
        // Drop a trailing empty row produced by a final newline.
        if let last = rows.last, last.count == 1, last[0].isEmpty {
            rows.removeLast()
        }
        return rows
    }
}
