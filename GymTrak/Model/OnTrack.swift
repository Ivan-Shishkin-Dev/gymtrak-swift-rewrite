import Foundation

// "Am I on track?" for one Monday–Sunday week: what was planned against what was done.
// Pure sums over the plan, the sessions and the runs. Nothing here changes the plan.

struct TrackWeek: Equatable, Sendable {
    var liftsDone = 0, liftsPlanned = 0
    var runsDone = 0, runsPlanned = 0
    var minutesDone = 0, minutesPlanned = 0
    /// Runs this week with a heart rate, and how many of them averaged at or under the Zone 2 cap.
    var runsWithHR = 0, runsInZone = 0
    /// Latest pace test, minutes per mile. Nil before the first test.
    var testPace: Double?
    /// The easy pace step in force, and the one after it (nil at the last step).
    var paceStep: Double = Zone2Plan.paceSteps[0]
    var nextStep: Double?
}

/// One main lift against its goal.
struct GoalLine: Identifiable, Equatable, Sendable {
    var name: String
    /// Latest top set, "2 pl + 20 × 6". Nil before the lift has been logged.
    var current: String?
    var goal: String
    /// Latest top-set load as a share of the goal load, 0…1. Nil when either has no number.
    var fraction: Double?
    var id: String { name }
}

/// One week's average body weight.
struct WeekWeight: Identifiable, Equatable, Sendable {
    var monday: String
    var pounds: Double
    var id: String { monday }
}

enum BodyGoal {
    static let pounds = 180.0
}

/// Average of the readings in each Monday–Sunday week, oldest first.
func weeklyWeights(_ readings: [(date: String, pounds: Double)]) -> [WeekWeight] {
    Dictionary(grouping: readings) { DateKey.mondayKey(DateKey.date($0.date)) }
        .map { WeekWeight(monday: $0.key, pounds: $0.value.reduce(0) { $0 + $1.pounds } / Double($0.value.count)) }
        .sorted { $0.monday < $1.monday }
}

extension Snapshot {
    /// This week so far. `synced` is the runs from Apple Health; runs logged in the app count too, never twice.
    func trackWeek(today: Date, synced: [RunActivity]) -> TrackWeek {
        let monday = DateKey.mondayKey(today), sunday = DateKey.addDays(monday, 6)
        var t = TrackWeek()
        if let week = scheduleWeek(today) {
            t.liftsPlanned = week.slots.filter { $0.liftDayId != nil }.count
            t.runsPlanned = week.slots.filter { $0.run != nil }.count
            t.minutesPlanned = week.runMinutes
        }
        let lifted = finishedLifts.filter { $0.slotDate >= monday && $0.slotDate <= sunday && outcome($0.id) != .skipped }
        t.liftsDone = Set(lifted.map(\.slotDate)).count
        let runs = allRuns(synced: synced).filter { $0.date >= monday && $0.date <= sunday && $0.minutes >= RunAdjust.minRunMinutes }
        t.runsDone = Set(runs.map(\.date)).count
        t.minutesDone = Int(runs.reduce(0) { $0 + $1.minutes }.rounded())
        let rates = runs.compactMap(\.avgHR)
        t.runsWithHR = rates.count
        t.runsInZone = rates.filter { $0 <= Double(Zone2Plan.jogCap) }.count
        t.testPace = paceTests(runs: synced).first?.pace
        t.paceStep = Zone2Plan.paceStep(for: t.testPace)
        t.nextStep = Zone2Plan.nextStep(after: t.paceStep)
        return t
    }

    /// Each lift that has a goal, once (the same lift on two days shows its heavier latest top set).
    func goalLines() -> [GoalLine] {
        var out: [GoalLine] = []
        for ex in exercises.sorted(by: { ($0.dayId, $0.order) < ($1.dayId, $1.order) }) {
            guard let goal = ex.goal else { continue }
            let type = ex.effectiveLoadType
            let top = liftHistory(for: ex, limit: 1).first?.sets.first
            let score = top?.score
            let goalScore = loadScore(goal.weight, type: type)
            let line = GoalLine(name: shortLiftName(ex.name),
                                current: top.map { coachTarget(weight: $0.weight, reps: String($0.reps)) },
                                goal: coachTarget(weight: goal.weight, reps: bareReps(goal.reps)),
                                fraction: score.flatMap { s in goalScore.map { g in g > 0 ? min(1, max(0, s / g)) : 0 } })
            if let i = out.firstIndex(where: { $0.name == line.name }) {
                if (line.fraction ?? -1) > (out[i].fraction ?? -1) { out[i] = line }
            } else {
                out.append(line)
            }
        }
        return out
    }
}

/// "Plate Loaded Machine Press" → "Machine Press", "Machine Lat Pulldown" → "Lat Pulldown".
func shortLiftName(_ name: String) -> String {
    for prefix in ["Plate Loaded ", "Machine "] where name.hasPrefix(prefix) && name.count > prefix.count + 3 {
        return String(name.dropFirst(prefix.count))
    }
    return name
}
