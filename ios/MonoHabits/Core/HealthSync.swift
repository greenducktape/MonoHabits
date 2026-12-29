import Foundation
import HealthKit

/// Fills numeric habits from Apple Health (steps, exercise, mindful minutes).
/// Which habit is linked to which metric is stored on this device only.
enum HealthSync {
    enum Metric: String, CaseIterable, Identifiable {
        case steps, exerciseMinutes, mindfulMinutes
        var id: String { rawValue }

        var label: String {
            switch self {
            case .steps: String(localized: "Steps")
            case .exerciseMinutes: String(localized: "Exercise minutes")
            case .mindfulMinutes: String(localized: "Mindful minutes")
            }
        }

        var defaultUnit: String {
            switch self {
            case .steps: String(localized: "steps")
            case .exerciseMinutes, .mindfulMinutes: "min"
            }
        }
    }

    private static let store = HKHealthStore()
    private static let key = "health_links"

    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    static func metric(for habitID: Int) -> Metric? {
        (AppGroup.defaults.dictionary(forKey: key) as? [String: String])?[String(habitID)].flatMap(Metric.init(rawValue:))
    }

    static func setMetric(_ m: Metric?, for habitID: Int) {
        var all = (AppGroup.defaults.dictionary(forKey: key) as? [String: String]) ?? [:]
        all[String(habitID)] = m?.rawValue
        AppGroup.defaults.set(all, forKey: key)
    }

    private static func readTypes(_ m: Metric) -> Set<HKObjectType> {
        switch m {
        case .steps: [HKQuantityType(.stepCount)]
        case .exerciseMinutes: [HKQuantityType(.appleExerciseTime)]
        case .mindfulMinutes: [HKCategoryType(.mindfulSession)]
        }
    }

    /// Asks once per metric (iOS only shows the sheet the first time).
    static func requestAccess(_ m: Metric) async -> Bool {
        guard isAvailable else { return false }
        do {
            try await store.requestAuthorization(toShare: [], read: readTypes(m))
            return true
        } catch {
            return false
        }
    }

    /// Today's total for a metric (rounded down).
    static func todayValue(_ m: Metric, on day: Date = Date()) async -> Int? {
        guard isAvailable else { return nil }
        let start = Day.startOfDay(day), end = Day.add(1, to: start)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        switch m {
        case .steps, .exerciseMinutes:
            let type = m == .steps ? HKQuantityType(.stepCount) : HKQuantityType(.appleExerciseTime)
            let unit: HKUnit = m == .steps ? .count() : .minute()
            return await withCheckedContinuation { cont in
                let q = HKStatisticsQuery(quantityType: type, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, stats, _ in
                    cont.resume(returning: stats?.sumQuantity().map { Int($0.doubleValue(for: unit)) })
                }
                store.execute(q)
            }
        case .mindfulMinutes:
            return await withCheckedContinuation { cont in
                let q = HKSampleQuery(sampleType: HKCategoryType(.mindfulSession), predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                    let seconds = (samples ?? []).reduce(0.0) { $0 + $1.endDate.timeIntervalSince($1.startDate) }
                    cont.resume(returning: samples == nil ? nil : Int(seconds / 60))
                }
                store.execute(q)
            }
        }
    }
}
