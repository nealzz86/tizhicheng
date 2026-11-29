import Foundation
import Observation
import OpenScaleCore

/// Which metrics the dashboard shows.
///
/// Everything is visible by default; the settings page stores the metrics the user
/// turned off, so a new metric added in a later version shows up without a migration.
@Observable
final class MetricVisibilityStore {
    static let shared = MetricVisibilityStore()

    private static let key = "hiddenMetricTypes"

    private(set) var hidden: Set<MeasurementType>

    private init() {
        let raw = UserDefaults.standard.string(forKey: Self.key) ?? ""
        hidden = Set(raw.split(separator: ",").compactMap { MeasurementType(rawValue: String($0)) })
    }

    func isVisible(_ type: MeasurementType) -> Bool {
        !hidden.contains(type)
    }

    func setVisible(_ visible: Bool, for type: MeasurementType) {
        if visible {
            hidden.remove(type)
        } else {
            hidden.insert(type)
        }
        persist()
    }

    func showAll() {
        hidden.removeAll()
        persist()
    }

    var hiddenCount: Int { hidden.count }

    private func persist() {
        let raw = hidden.map(\.rawValue).sorted().joined(separator: ",")
        UserDefaults.standard.set(raw, forKey: Self.key)
    }
}
