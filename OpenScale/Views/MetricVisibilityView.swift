import SwiftUI
import OpenScaleCore

/// Chooses which metrics the dashboard shows.
struct MetricVisibilityView: View {
    @State private var store = MetricVisibilityStore.shared

    var body: some View {
        List {
            ForEach(MetricCategory.allCases) { category in
                Section(category.displayName) {
                    ForEach(MeasurementType.types(in: category)) { type in
                        Toggle(isOn: Binding(
                            get: { store.isVisible(type) },
                            set: { store.setVisible($0, for: type) }
                        )) {
                            HStack(spacing: 8) {
                                Image(systemName: Fmt.icon(for: type))
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(HealthTheme.color(for: type))
                                    .frame(width: 24, height: 24)
                                    .background(HealthTheme.color(for: type).opacity(0.15), in: Circle())
                                Text(type.displayName)
                            }
                        }
                    }
                }
            }

            Section {
                Button("全部显示") { store.showAll() }
                    .disabled(store.hiddenCount == 0)
            } footer: {
                Text("关闭的指标不会出现在摘要页，数据本身不受影响。")
            }
        }
        .navigationTitle("指标显示")
        .navigationBarTitleDisplayMode(.inline)
    }
}
