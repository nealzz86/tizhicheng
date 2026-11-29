import SwiftUI
import SwiftData
import Charts
import OpenScaleCore

struct ChartsView: View {
    let user: UserProfile

    @Query private var records: [MeasurementRecord]
    @State private var metric: MeasurementType = {
        #if DEBUG
        // `-metric 12` selects the metric at that index of `MeasurementType.allCases`.
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-metric"),
           index + 1 < arguments.count,
           let value = Int(arguments[index + 1]),
           MeasurementType.allCases.indices.contains(value) {
            return MeasurementType.allCases[value]
        }
        #endif
        return .weight
    }()
    @State private var range: RangeOption = .month

    init(user: UserProfile) {
        self.user = user
        let uid = user.id
        _records = Query(
            filter: #Predicate<MeasurementRecord> { $0.userID == uid },
            sort: [SortDescriptor(\MeasurementRecord.date, order: .forward)]
        )
    }

    enum RangeOption: String, CaseIterable, Identifiable {
        case week, month, quarter, year, all

        var id: String { rawValue }

        var title: String {
            switch self {
            case .week: return "7天"
            case .month: return "30天"
            case .quarter: return "90天"
            case .year: return "1年"
            case .all: return "全部"
            }
        }

        var days: Int? {
            switch self {
            case .week: return 7
            case .month: return 30
            case .quarter: return 90
            case .year: return 365
            case .all: return nil
            }
        }
    }

    private struct ChartPoint: Identifiable {
        let id: UUID
        let date: Date
        let value: Double
    }

    private var displayValue: (Double) -> Double {
        if metric.isMass {
            return { UnitConverter.displayWeight(kilograms: $0, unit: user.weightUnit) }
        }
        if metric.isLength {
            return { UnitConverter.displayLength(centimeters: $0, unit: user.lengthUnit) }
        }
        return { $0 }
    }

    private var unitLabel: String { Fmt.metricUnit(metric, user: user) }

    private var points: [ChartPoint] {
        let cutoff: Date? = range.days.flatMap {
            Calendar.current.date(byAdding: .day, value: -$0, to: .now)
        }
        return records.compactMap { record in
            guard let raw = record[metric], raw > 0 else { return nil }
            if let cutoff, record.date < cutoff { return nil }
            return ChartPoint(id: record.id, date: record.date, value: displayValue(raw))
        }
    }

    private var yDomain: ClosedRange<Double> {
        let values = points.map(\.value)
        guard let min = values.min(), let max = values.max() else { return 0...1 }
        if max - min < 0.5 {
            return (min - 0.5)...(max + 0.5)
        }
        let padding = (max - min) * 0.12
        return (min - padding)...(max + padding)
    }

    private var tint: Color { HealthTheme.color(for: metric) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                metricPicker
                rangePicker
                chartCard
                statsCard
            }
            .padding(16)
        }
        .background(HealthTheme.pageBackground)
        .navigationTitle("图表")
        .navigationBarTitleDisplayMode(.large)
        .tint(HealthTheme.accent)
    }

    private var metricPicker: some View {
        Menu {
            ForEach(MetricCategory.allCases) { category in
                Section(category.displayName) {
                    ForEach(MeasurementType.types(in: category)) { type in
                        Button {
                            metric = type
                        } label: {
                            Label(type.displayName, systemImage: icon(for: type))
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon(for: metric))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.15), in: Circle())
                Text(metric.displayName)
                    .font(.headline)
                    .foregroundStyle(.primary)
                Spacer()
                Text(unitLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(HealthTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .tint(.primary)
    }

    private var rangePicker: some View {
        Picker("范围", selection: $range) {
            ForEach(RangeOption.allCases) { option in
                Text(option.title).tag(option)
            }
        }
        .pickerStyle(.segmented)
    }

    private var chartCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: icon(for: metric))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 24, height: 24)
                    .background(tint.opacity(0.15), in: Circle())
                Text("\(metric.displayName)趋势")
                    .font(.headline)
                Spacer()
                Text(unitLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if points.isEmpty {
                EmptyHint(
                    title: "这段时间没有数据",
                    message: "换一个时间范围，或添加一条\(metric.displayName)记录。",
                    systemImage: "chart.xyaxis.line"
                )
            } else {
                Chart {
                    ForEach(points) { point in
                        LineMark(
                            x: .value("日期", point.date),
                            y: .value(metric.displayName, point.value)
                        )
                        .interpolationMethod(.monotone)
                        .foregroundStyle(tint)

                        PointMark(
                            x: .value("日期", point.date),
                            y: .value(metric.displayName, point.value)
                        )
                        .symbolSize(points.count > 60 ? 0 : 22)
                        .foregroundStyle(tint)
                    }

                    if metric == .weight, let goal = user.goalWeightKg {
                        RuleMark(y: .value("目标", displayValue(goal)))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [5, 4]))
                            .foregroundStyle(HealthTheme.color(for: .muscle))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("目标 \(Fmt.number(displayValue(goal), digits: 1))")
                                    .font(.caption2)
                                    .foregroundStyle(HealthTheme.color(for: .muscle))
                            }
                    }
                }
                .chartYScale(domain: yDomain)
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                            .foregroundStyle(Color(.separator).opacity(0.5))
                        AxisValueLabel {
                            if let number = value.as(Double.self) {
                                Text(Fmt.number(number, digits: metric.precision == 0 ? 0 : 1))
                                    .font(.caption2)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine()
                            .foregroundStyle(Color(.separator).opacity(0.5))
                        AxisValueLabel(format: .dateTime.month().day())
                    }
                }
                .frame(height: 240)
            }
        }
        .healthCard()
    }

    private func icon(for type: MeasurementType) -> String { Fmt.icon(for: type) }

    private var statsCard: some View {
        let values = points.map(\.value)
        let latest = points.last?.value
        let change: Double? = {
            guard let first = points.first?.value, let last = points.last?.value else { return nil }
            return last - first
        }()

        return VStack(alignment: .leading, spacing: 12) {
            Text("统计")
                .font(.headline)
            HStack(spacing: 8) {
                statTile("最新", latest)
                statTile("平均", values.isEmpty ? nil : values.reduce(0, +) / Double(values.count))
                statTile("最低", values.min())
                statTile("最高", values.max())
            }
            if let change {
                HStack(spacing: 4) {
                    Text("区间变化")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(String(
                        format: "%@%@ %@",
                        change > 0 ? "+" : (change < 0 ? "−" : ""),
                        Fmt.number(abs(change), digits: max(1, metric.precision)),
                        unitLabel
                    ))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(change > 0 ? HealthTheme.color(for: .bodyFat) : HealthTheme.color(for: .muscle))
                }
            }
        }
        .healthCard()
    }

    private func statTile(_ title: String, _ value: Double?) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(Fmt.number(value, digits: max(1, metric.precision)))
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
