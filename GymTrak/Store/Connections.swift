import Foundation
import Observation
import HealthKit

/// A run from Apple Health (watch or Strava synced into Health), matched to plan days by date.
struct RunActivity: Codable, Identifiable, Hashable, Sendable {
    enum Source: String, Codable, Sendable { case health = "Health" }
    var id: String
    var source: Source
    var name: String
    var date: String        // local yyyy-MM-dd
    var start: Date
    var minutes: Double
    var miles: Double
    var avgHR: Double?

    var summary: String {
        var parts = [String(format: "%.1f mi", miles), "\(Int(minutes.rounded())) min"]
        if let avgHR { parts.append("\(Int(avgHR)) bpm") }
        return parts.joined(separator: " · ")
    }
}

/// One day's movement from Apple Health.
struct DayActivity: Codable, Hashable, Sendable {
    var steps: Int = 0
    var calories: Double = 0     // active energy, kcal
    var miles: Double = 0        // walking + running
}

/// Runs, steps, calories and sleep from Apple Health.
@MainActor
@Observable
final class Connections {
    private(set) var runs: [RunActivity] = []
    private(set) var healthConnected = UserDefaults.standard.bool(forKey: "gt_health_on")
    private(set) var lastError: String?
    private(set) var refreshing = false
    /// Steps, active calories and distance by local date, Monday of last week through today.
    private(set) var activity: [String: DayActivity] = [:]
    /// Minutes asleep, by the date you woke up. Apple's Sleep Score itself isn't readable by other apps.
    private(set) var sleepMinutes: [String: Double] = [:]
    /// Weekly average body weight in pounds, oldest first, for the last eight weeks.
    private(set) var weights: [WeekWeight] = []
    /// Resting heart rate, HRV and VO2 max when Health has them. Used only to ease the race plan.
    private(set) var recovery = RecoverySignals()

    private let cacheURL = URL.documentsDirectory.appending(path: Store.isDemo ? "gymtrak-demo-runs.json" : "runs.json")
    private let health = HKHealthStore()

    init() {
        if let data = try? Data(contentsOf: cacheURL), let cached = try? JSONDecoder().decode([RunActivity].self, from: data) {
            runs = cached
        }
        if Store.isDemo && runs.isEmpty {
            runs = DemoRuns.halfPrep()
            try? JSONEncoder().encode(runs).write(to: cacheURL, options: .atomic)
        }
    }

    /// Best run logged on a plan date (longest wins when there are several).
    func run(on date: String) -> RunActivity? {
        runs.filter { $0.date == date }.max { $0.minutes < $1.minutes }
    }

    /// Every date that has a recorded run.
    var runDates: Set<String> { Set(runs.map(\.date)) }

    // MARK: Refresh

    func refresh() async {
        if Store.isDemo && !healthConnected {
            if runs.isEmpty { runs = DemoRuns.halfPrep() }
            return
        }
        guard !refreshing, healthConnected else { return }
        refreshing = true
        defer { refreshing = false }
        var merged: [RunActivity] = []
        if healthConnected {
            lastError = nil
            // Asks only for types not answered yet (sleep, for people who connected before it was added).
            try? await health.requestAuthorization(toShare: Self.healthShare, read: Self.healthRead)
            do { merged += try await healthRuns() } catch { lastError = "Health: \(error.localizedDescription)" }
            activity = await healthActivity()
            sleepMinutes = await healthSleep()
            recovery = await healthRecovery()
            weights = await healthWeights()
        }
        if Store.isDemo && merged.isEmpty {
            merged = DemoRuns.halfPrep()
        }
        // A failed Health read keeps what was already here.
        guard lastError == nil || !merged.isEmpty else { return }
        runs = mergeRuns(fetched: merged, cached: runs, since: Self.runsSince())
        try? JSONEncoder().encode(runs).write(to: cacheURL, options: .atomic)
    }

    // MARK: Apple Health

    /// HealthKit needs an entitlement only paid developer teams get.
    var healthAvailable: Bool {
        (Bundle.main.infoDictionary?["HealthEnabled"] as? String)?.uppercased() == "YES" && HKHealthStore.isHealthDataAvailable()
    }

    private static let healthRead: Set<HKObjectType> = [
        HKObjectType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning),
        HKQuantityType(.stepCount), HKQuantityType(.activeEnergyBurned), HKCategoryType(.sleepAnalysis),
        HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN), HKQuantityType(.vo2Max),
        HKQuantityType(.bodyMass)]
    private static let healthShare: Set<HKSampleType> = [HKObjectType.workoutType()]

    func connectHealth() async {
        guard healthAvailable else { return }
        do {
            try await health.requestAuthorization(toShare: Self.healthShare, read: Self.healthRead)
            healthConnected = true
            UserDefaults.standard.set(true, forKey: "gt_health_on")
            await refresh()
        } catch {
            lastError = "Health: \(error.localizedDescription)"
        }
    }

    func disconnectHealth() {
        healthConnected = false
        UserDefaults.standard.set(false, forKey: "gt_health_on")
        runs.removeAll { $0.source == .health }
        if Store.isDemo { runs = DemoRuns.halfPrep() }
    }

    /// How far back runs are read from Health on each refresh. Older runs stay from earlier reads.
    static let runWindowDays = 365
    static func runsSince(_ now: Date = Date()) -> Date { now.addingTimeInterval(-Double(runWindowDays) * 86_400) }

    private func healthRuns() async throws -> [RunActivity] {
        let since = Self.runsSince()
        let predicate = HKQuery.predicateForWorkouts(with: .running)
        let range = HKQuery.predicateForSamples(withStart: since, end: nil)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(NSCompoundPredicate(andPredicateWithSubpredicates: [predicate, range]))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1000)
        let workouts = try await descriptor.result(for: health)
        return workouts.map { w in
            let meters = w.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter()) ?? 0
            let hr = w.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?
                .doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
            return RunActivity(id: "health-\(w.uuid)", source: .health, name: "Run", date: DateKey.key(w.startDate),
                               start: w.startDate, minutes: w.duration / 60, miles: meters / 1609.344, avgHR: hr)
        }
    }

    /// Time asleep over the last week, by wake date. Overlapping samples (watch + phone) count once.
    private func healthSleep() async -> [String: Double] {
        let since = Date().addingTimeInterval(-8 * 86_400)
        let asleep = HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis),
                                         predicate: HKQuery.predicateForSamples(withStart: since, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        guard let samples = try? await descriptor.result(for: health) else { return [:] }
        return sleepByWakeDate(samples.filter { asleep.contains($0.value) }.map { DateInterval(start: $0.startDate, end: $0.endDate) })
    }

    /// Body weight readings from the last eight weeks, averaged per week.
    private func healthWeights() async -> [WeekWeight] {
        let start = DateKey.date(DateKey.addDays(DateKey.mondayKey(Date()), -49))
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyMass), predicate: HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        guard let samples = try? await descriptor.result(for: health) else { return [] }
        return weeklyWeights(samples.map { (DateKey.key($0.startDate), $0.quantity.doubleValue(for: .pound())) })
    }

    /// Latest resting HR, HRV and VO2, plus a short baseline from the last two weeks.
    private func healthRecovery() async -> RecoverySignals {
        var out = RecoverySignals(sleepMinutes: sleepMinutes)
        out.restingHR = await latest(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), days: 2)
        out.restingHRBaseline = await average(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), days: 14)
        out.hrv = await latest(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), days: 2)
        out.hrvBaseline = await average(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), days: 14)
        out.vo2Max = await latest(.vo2Max, unit: HKUnit(from: "ml/kg*min"), days: 30)
        return out
    }

    private func latest(_ id: HKQuantityTypeIdentifier, unit: HKUnit, days: Int) async -> Double? {
        let start = Date().addingTimeInterval(-Double(days) * 86_400)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
        return try? await descriptor.result(for: health).first?.quantity.doubleValue(for: unit)
    }

    private func average(_ id: HKQuantityTypeIdentifier, unit: HKUnit, days: Int) async -> Double? {
        let start = Date().addingTimeInterval(-Double(days) * 86_400)
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(id), predicate: HKQuery.predicateForSamples(withStart: start, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 40)
        guard let samples = try? await descriptor.result(for: health), !samples.isEmpty else { return nil }
        let values = samples.map { $0.quantity.doubleValue(for: unit) }
        return values.reduce(0, +) / Double(values.count)
    }

    /// Daily sums for steps, active calories and distance, from last Monday to today.
    private func healthActivity() async -> [String: DayActivity] {
        let cal = DateKey.calendar
        let start = cal.date(byAdding: .day, value: -7, to: DateKey.date(DateKey.mondayKey(Date()))) ?? Date()
        var out: [String: DayActivity] = [:]
        func sums(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit) async -> [String: Double] {
            let type = HKQuantityType(id)
            let query = HKStatisticsCollectionQueryDescriptor(
                predicate: .quantitySample(type: type, predicate: HKQuery.predicateForSamples(withStart: start, end: nil)),
                options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1))
            guard let result = try? await query.result(for: health) else { return [:] }
            var d: [String: Double] = [:]
            result.enumerateStatistics(from: start, to: Date()) { stats, _ in
                if let v = stats.sumQuantity()?.doubleValue(for: unit) { d[DateKey.key(stats.startDate)] = v }
            }
            return d
        }
        for (k, v) in await sums(.stepCount, .count()) { out[k, default: .init()].steps = Int(v.rounded()) }
        for (k, v) in await sums(.activeEnergyBurned, .kilocalorie()) { out[k, default: .init()].calories = v }
        for (k, v) in await sums(.distanceWalkingRunning, .mile()) { out[k, default: .init()].miles = v }
        return out
    }

    /// Save a finished lift to Apple Health as a strength workout.
    func saveLift(start: Date, end: Date) async {
        guard healthConnected, healthAvailable else { return }
        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        let builder = HKWorkoutBuilder(healthStore: health, configuration: config, device: .local())
        do {
            try await builder.beginCollection(at: start)
            try await builder.endCollection(at: end)
            _ = try await builder.finishWorkout()
        } catch {
            lastError = "Health: \(error.localizedDescription)"
        }
    }
}

/// The runs to keep after a Health read. Inside the read window Health is the truth, so a run deleted there goes.
/// Runs from before the window were read earlier and stay, so History never loses old runs as time passes.
/// The same run saved twice (say, by the watch and by Strava) counts once.
func mergeRuns(fetched: [RunActivity], cached: [RunActivity], since: Date) -> [RunActivity] {
    var seen: [String: RunActivity] = [:]
    for r in fetched + cached.filter({ $0.start < since }) {
        let key = "\(r.date)-\(Int(r.start.timeIntervalSince1970 / 600))"
        if seen[key] == nil { seen[key] = r }
    }
    return seen.values.sorted { $0.start > $1.start }
}

/// Minutes asleep per wake date. Overlaps merge first so two sources don't double count.
/// A stretch belongs to the date six hours after it ends: a night ending 7 AM and an afternoon nap both count for that day.
func sleepByWakeDate(_ intervals: [DateInterval]) -> [String: Double] {
    var merged: [DateInterval] = []
    for i in intervals.sorted(by: { $0.start < $1.start }) {
        if let last = merged.last, i.start <= last.end {
            merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, i.end))
        } else {
            merged.append(i)
        }
    }
    var out: [String: Double] = [:]
    for m in merged { out[DateKey.key(m.end.addingTimeInterval(6 * 3600)), default: 0] += m.duration / 60 }
    return out
}
