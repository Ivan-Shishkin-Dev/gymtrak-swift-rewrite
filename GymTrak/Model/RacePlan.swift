import Foundation

// Adaptive half-marathon plan. The weekly schedule stays the source of truth;
// while a race is set, planned runs from today through race day overlay that week.
// Removing the race, or the day after it, brings the normal runs back.
//
// A month is short, so volume grows from what he already runs. Missed miles
// are not stacked onto later days. Easy days stay easy. The taper is protected.

/// Half marathon the owner is training for. Optional on Snapshot so old backups still load.
struct RaceGoal: Codable, Hashable, Sendable {
    var date: String
    /// Goal finish time in seconds. Nil means no time goal.
    var goalSeconds: Int?
    var startedOn: String
    /// Planned run by local date, from `startedOn` through race day. A missing date is a rest from running.
    var runs: [String: RunPrescription]
    var lastReason: String?
    var lastAdjustedOn: String?
    var suggestedGoalSeconds: Int?
    var suggestionBasis: String?
    var goalOutOfReach: Bool
    var fitnessNote: String?

    func isActive(on today: String) -> Bool { today <= date }
}

/// Sleep and heart signals already on the phone, or readily readable from Apple Health.
struct RecoverySignals: Equatable, Sendable {
    /// Minutes asleep, keyed by wake date.
    var sleepMinutes: [String: Double] = [:]
    var restingHR: Double?
    var restingHRBaseline: Double?
    var hrv: Double?
    var hrvBaseline: Double?
    var vo2Max: Double?
}

/// What recent running (and recovery) say about current fitness.
struct RunFitness: Equatable, Sendable {
    var runCount: Int
    var weeklyMiles: Double
    var longestMiles: Double
    /// Minutes per mile.
    var easyPace: Double?
    var hardPace: Double?
    var avgHR: Double?
    var enoughForGoal: Bool
    var basis: String
    var recoveryPoor: Bool
}

enum RacePlanner {
    static let defaultDate = "2027-01-23"
    static let halfMiles = 13.1094
    /// Weekly miles never jump more than this.
    static let weeklyIncreaseCap = 0.10
    /// Long run grows by at most this many miles in a week.
    static let longIncreaseCap = 1.0
    /// Long run never exceeds this, even for a fit runner.
    static let longMilesCap = 12.0
    /// Last this many days before the race are the taper.
    static let taperDays = 10
    /// Easy running stays at or under this heart rate when we have no better zone.
    static let easyHRCap = 145.0

    // MARK: Fitness

    static func fitness(runs: [RunActivity], today: String, recovery: RecoverySignals = .init()) -> RunFitness {
        let recent = runs.filter { $0.date <= today && $0.date >= DateKey.addDays(today, -28) && $0.minutes >= 8 }
        let withMiles = recent.filter { $0.miles > 0.4 }
        let miles = withMiles.map(\.miles).reduce(0, +)
        let weeks = max(1.0, min(4.0, Double(Set(withMiles.map { DateKey.mondayKey(DateKey.date($0.date)) }).count)))
        let weekly = miles / weeks
        let longest = withMiles.map(\.miles).max() ?? 0
        let easy = easyPace(from: withMiles)
        let hard = hardPace(from: withMiles)
        let hr = recent.compactMap(\.avgHR)
        let enough = withMiles.count >= 3 && weekly >= 4 && longest >= 2
        let basis: String
        if withMiles.isEmpty {
            basis = "No recent runs with distance."
        } else if !enough {
            basis = "Only \(withMiles.count) recent \(withMiles.count == 1 ? "run" : "runs") with distance."
        } else {
            var parts = ["\(withMiles.count) runs", String(format: "%.0f mi/week", weekly), String(format: "long %.1f mi", longest)]
            if let easy { parts.append(fmtPace(easy)) }
            basis = parts.joined(separator: " · ")
        }
        return RunFitness(runCount: withMiles.count, weeklyMiles: weekly, longestMiles: longest,
                          easyPace: easy, hardPace: hard,
                          avgHR: hr.isEmpty ? nil : hr.reduce(0, +) / Double(hr.count),
                          enoughForGoal: enough, basis: basis,
                          recoveryPoor: recoveryPoor(recovery, today: today))
    }

    /// Ambitious but realistic half time, or nil when the data is too thin.
    static func suggestGoal(_ fitness: RunFitness) -> (seconds: Int, basis: String)? {
        guard fitness.enoughForGoal, let predicted = predictedHalfSeconds(fitness) else { return nil }
        // About 3% faster than the current prediction: a stretch, not a fantasy.
        let ambitious = Int((Double(predicted) * 0.97).rounded())
        return (ambitious, fitness.basis)
    }

    /// Plain warning when a goal is faster than current fitness supports.
    static func reachability(goalSeconds: Int?, fitness: RunFitness, daysLeft: Int) -> String? {
        if !fitness.enoughForGoal {
            return "Need more runs with distance before a time goal."
        }
        guard let predicted = predictedHalfSeconds(fitness) else { return nil }
        if fitness.longestMiles < 6 && daysLeft < 40 {
            if let goalSeconds, Double(goalSeconds) < Double(predicted) * 0.95 {
                return "Goal looks out of reach. Longest run is \(fmtMiles(fitness.longestMiles))."
            }
            if fitness.weeklyMiles < 12 {
                return "A month is short from \(fmtMiles(fitness.weeklyMiles))/week. Aim to finish strong."
            }
        }
        if let goalSeconds, Double(goalSeconds) < Double(predicted) * 0.92 {
            return "Goal looks out of reach for current fitness (\(fmtRaceTime(predicted)) predicted)."
        }
        return nil
    }

    static func predictedHalfSeconds(_ fitness: RunFitness) -> Int? {
        let pace: Double
        if let hard = fitness.hardPace {
            // Riegel from a ~5K effort at hard pace.
            let fiveK = hard * 3.10686
            pace = (fiveK * pow(halfMiles / 3.10686, 1.06)) / halfMiles
        } else if let easy = fitness.easyPace {
            pace = max(6.5, easy - 1.15)
        } else {
            return nil
        }
        return Int((pace * halfMiles * 60).rounded())
    }

    // MARK: Build / adjust

    /// Fresh plan, or a re-plan of remaining days. Past planned days stay as they were.
    static func plan(today: String, raceDate: String, goalSeconds: Int?,
                     runs: [RunActivity], recovery: RecoverySignals,
                     template: ProgramWeek, days: [Day],
                     previous: RaceGoal?) -> RaceGoal {
        let fit = fitness(runs: runs, today: today, recovery: recovery)
        let suggestion = suggestGoal(fit)
        let daysLeft = dayCount(from: today, to: raceDate)
        let warning = reachability(goalSeconds: goalSeconds ?? suggestion?.seconds, fitness: fit, daysLeft: daysLeft)
        var built = generate(today: today, raceDate: raceDate, goalSeconds: goalSeconds ?? suggestion?.seconds,
                             fitness: fit, template: template, days: days)
        if let previous {
            for (date, rx) in previous.runs where date < today { built[date] = rx }
        }
        let reason = adjustmentReason(today: today, previous: previous, runs: runs, fitness: fit, template: template)
        if fit.recoveryPoor || ranHot(runs: runs, today: today, previous: previous) {
            built = softenNextHard(built, today: today, raceDate: raceDate)
        }
        return RaceGoal(date: raceDate, goalSeconds: goalSeconds, startedOn: previous?.startedOn ?? today,
                        runs: built, lastReason: reason, lastAdjustedOn: reason == nil ? previous?.lastAdjustedOn : today,
                        suggestedGoalSeconds: suggestion?.seconds, suggestionBasis: suggestion?.basis ?? fit.basis,
                        goalOutOfReach: warning != nil, fitnessNote: warning ?? (fit.enoughForGoal ? nil : fit.basis))
    }

    static func generate(today: String, raceDate: String, goalSeconds: Int?,
                         fitness: RunFitness, template: ProgramWeek, days: [Day]) -> [String: RunPrescription] {
        let pace = fitness.easyPace ?? 11.0
        let racePace = goalSeconds.map { Double($0) / 60 / halfMiles } ?? predictedHalfSeconds(fitness).map { Double($0) / 60 / halfMiles }
        let baseMiles = max(fitness.weeklyMiles, 6)
        let runDows = plannedRunDays(template: template, days: days)
        let longDow = longDay(runDows, template: template, days: days)
        let qualityDow = qualityDay(runDows, long: longDow, template: template, days: days)

        var out: [String: RunPrescription] = [:]
        var date = today
        var weekIndex = 0
        var prevWeekMiles = baseMiles
        var longMiles = max(fitness.longestMiles, 3)
        var lastMonday = DateKey.mondayKey(DateKey.date(today))

        while date <= raceDate {
            let monday = DateKey.mondayKey(DateKey.date(date))
            if monday != lastMonday {
                weekIndex += 1
                lastMonday = monday
            }
            let daysLeft = dayCount(from: date, to: raceDate)
            let taper = daysLeft <= taperDays && date != raceDate
            var weekMiles = baseMiles * pow(1.0 + min(0.08, weeklyIncreaseCap), Double(weekIndex))
            weekMiles = min(weekMiles, prevWeekMiles * (1 + weeklyIncreaseCap))
            if taper { weekMiles = min(weekMiles, prevWeekMiles * 0.65) }
            if date == raceDate {
                out[date] = raceDay(goalSeconds: goalSeconds, racePace: racePace, fitness: fitness)
                break
            }

            let dow = DateKey.dow(DateKey.date(date))
            if runDows.contains(dow) {
                let remainingRunDays = runDows.filter { d in
                    let key = DateKey.addDays(monday, d.index)
                    return key >= today && key <= raceDate && key >= date
                }.count
                let share = max(1, remainingRunDays)
                if dow == longDow {
                    let cap = min(longMilesCap, fitness.longestMiles + 3, max(longMiles, fitness.longestMiles))
                    var target = min(longMiles + (weekIndex == 0 ? 0 : longIncreaseCap), cap)
                    if taper { target = min(target, max(3, longMiles * 0.6)) }
                    target = min(target, weekMiles * 0.45)
                    longMiles = max(longMiles, target)
                    out[date] = session(.long, miles: target, pace: pace, racePace: racePace,
                                        timing: template.slot(dow)?.liftDayId == nil ? .standalone : .afterLift,
                                        taper: taper, weekIndex: weekIndex)
                } else if dow == qualityDow && !taper && daysLeft > 4 {
                    let qMiles = min(5.0, max(3.0, weekMiles / Double(share)))
                    let label: RunLabel = weekIndex >= 2 ? .tempo : .intervals
                    out[date] = session(label, miles: qMiles, pace: fitness.hardPace ?? max(6.5, pace - 1.4),
                                        racePace: racePace,
                                        timing: template.slot(dow)?.liftDayId == nil ? .standalone : .afterLift,
                                        taper: false, weekIndex: weekIndex)
                } else {
                    let easyMiles = min(5.0, max(2.0, (weekMiles - longMiles) / Double(max(1, share - 1))))
                    let miles = taper ? min(easyMiles, 3.5) : easyMiles
                    out[date] = session(daysLeft <= 3 ? .easy : .easy, miles: miles, pace: pace, racePace: racePace,
                                        timing: template.slot(dow)?.liftDayId == nil ? .standalone : .afterLift,
                                        taper: taper, weekIndex: weekIndex)
                }
            }
            if dow == .sun { prevWeekMiles = weekMiles }
            date = DateKey.addDays(date, 1)
        }
        return out
    }

    // MARK: Days

    static func plannedRunDays(template: ProgramWeek, days: [Day]) -> [Dow] {
        var dows = template.slots.compactMap { $0.run != nil ? $0.dow : nil }
        if dows.count < 3 {
            for dow in Dow.allCases where !dows.contains(dow) {
                let slot = template.slot(dow)
                if slot?.liftDayId == nil && !dayAfterHeavyLegs(dow, template: template, days: days) {
                    dows.append(dow)
                    if dows.count >= 3 { break }
                }
            }
        }
        return dows.sorted { $0.index < $1.index }
    }

    static func isHeavyLegs(_ day: Day) -> Bool {
        let t = "\(day.name) \(day.focus) \(day.slug ?? "")".lowercased()
        return t.contains("lower") || t.contains("leg") || t.contains("quad") || t.contains("hamstring") || t.contains("squat")
    }

    static func dayAfterHeavyLegs(_ dow: Dow, template: ProgramWeek, days: [Day]) -> Bool {
        let prev = Dow.allCases[(dow.index + 6) % 7]
        guard let id = template.slot(prev)?.liftDayId, let day = days.first(where: { $0.id == id }) else { return false }
        return isHeavyLegs(day)
    }

    static func longDay(_ runDows: [Dow], template: ProgramWeek, days: [Day]) -> Dow {
        if runDows.contains(.sat) { return .sat }
        if let existing = template.slots.first(where: { $0.run?.label == .long })?.dow, runDows.contains(existing) {
            return existing
        }
        let safe = runDows.filter { !dayAfterHeavyLegs($0, template: template, days: days) }
        return (safe.isEmpty ? runDows : safe).last ?? .sat
    }

    static func qualityDay(_ runDows: [Dow], long: Dow, template: ProgramWeek, days: [Day]) -> Dow? {
        let candidates = runDows.filter { $0 != long }
        let safe = candidates.filter { !dayAfterHeavyLegs($0, template: template, days: days) && template.slot($0)?.liftDayId == nil }
        return safe.first ?? candidates.first
    }

    // MARK: Recovery / effort

    static func recoveryPoor(_ r: RecoverySignals, today: String) -> Bool {
        if let s = r.sleepMinutes[today], s > 0, s < 360 { return true }
        let last3 = (0..<3).compactMap { r.sleepMinutes[DateKey.addDays(today, -$0)] }.filter { $0 > 0 }
        if last3.count >= 2, last3.reduce(0, +) / Double(last3.count) < 360 { return true }
        if let hr = r.restingHR, let base = r.restingHRBaseline, hr >= base + 5 { return true }
        if let h = r.hrv, let base = r.hrvBaseline, base > 0, h <= base * 0.85 { return true }
        return false
    }

    static func ranHot(runs: [RunActivity], today: String, previous: RaceGoal?) -> Bool {
        guard let last = runs.filter({ $0.date <= today && $0.minutes >= 8 }).max(by: { $0.start < $1.start }) else { return false }
        let planned = previous?.runs[last.date]
        if let hr = last.avgHR {
            if let planned {
                if planned.label.isEasy, hr > Double(planned.hrZoneMax + 5) { return true }
                if !planned.label.isEasy, hr > Double(planned.hrHardCap) { return true }
            } else if hr > easyHRCap + 5 {
                return true
            }
        }
        return false
    }

    static func missedRun(today: String, previous: RaceGoal?, runs: [RunActivity]) -> String? {
        guard let previous else { return nil }
        let done = Set(runs.map(\.date))
        return previous.runs.keys.filter { $0 < today && $0 >= previous.startedOn && !done.contains($0) }.sorted().last
    }

    // MARK: Internals

    private static func adjustmentReason(today: String, previous: RaceGoal?, runs: [RunActivity],
                                         fitness: RunFitness, template: ProgramWeek) -> String? {
        guard previous != nil else { return nil }
        if let missed = missedRun(today: today, previous: previous, runs: runs) {
            return "Missed \(DateKey.label(missed, "EEE")). Later days stay as planned."
        }
        if ranHot(runs: runs, today: today, previous: previous) {
            return "Last run ran hot. Next hard day stays easy."
        }
        if fitness.recoveryPoor {
            return "Recovery looks low. Hard work waits."
        }
        if let last = runs.filter({ $0.date <= today }).max(by: { $0.start < $1.start }),
           let planned = previous?.runs[last.date], !planned.label.isEasy,
           let hr = last.avgHR, hr < Double(planned.hrZoneMin) - 5 {
            return "Quality run was easy. Plan holds."
        }
        return previous?.lastReason
    }

    private static func softenNextHard(_ runs: [String: RunPrescription], today: String, raceDate: String) -> [String: RunPrescription] {
        var out = runs
        let next = runs.keys.filter { $0 >= today && $0 < raceDate }.sorted().first { key in
            guard let rx = runs[key] else { return false }
            return !rx.label.isEasy
        }
        if let next, var rx = out[next] {
            rx.label = .easy
            let hr = defaultHR(.easy)
            rx.hrZoneMin = hr.0; rx.hrZoneMax = hr.1; rx.hrHardCap = hr.2
            rx.durationMin = RunCoach.round5(Double(rx.durationMin) * 0.8)
            rx.notes = "Easy. Last session or recovery asked for a quieter day."
            rx.strides = false
            out[next] = rx
        }
        return out
    }

    private static func session(_ label: RunLabel, miles: Double, pace: Double, racePace: Double?,
                                timing: RunTiming, taper: Bool, weekIndex: Int) -> RunPrescription {
        let minutes = RunCoach.round5(miles * pace)
        var notes: String
        switch label {
        case .long:
            notes = taper ? "Taper long. Easy the whole way." : (weekIndex >= 2 ? "Long and easy. Last 10 min at race pace." : "Long and easy.")
        case .tempo:
            notes = "10 min easy, then steady hard, 10 min easy."
        case .intervals:
            notes = "10 min easy, hard reps, easy jog between."
        default:
            notes = taper ? "Taper. Keep it easy." : "Easy. Stay in zone."
        }
        if let racePace, label == .long, weekIndex >= 2, !taper {
            notes += " Race pace \(fmtPace(racePace))."
        }
        var rx = makeRun(label, minutes: minutes, timing: timing, notes: notes, strides: label == .easy && !taper)
        if label.isEasy { rx.hrHardCap = Int(easyHRCap) }
        return rx
    }

    private static func raceDay(goalSeconds: Int?, racePace: Double?, fitness: RunFitness) -> RunPrescription {
        let pace = racePace ?? ((fitness.easyPace ?? 11) - 1.0)
        let minutes = RunCoach.round5(pace * halfMiles)
        var rx = makeRun(.timeTrial, minutes: minutes, timing: .standalone,
                         notes: goalSeconds.map { "Half marathon. Goal \(fmtRaceTime($0)). Even splits." } ?? "Half marathon. Even splits.")
        return rx
    }

    private static func easyPace(from runs: [RunActivity]) -> Double? {
        let zoned = runs.filter { ($0.avgHR ?? 0) > 0 && ($0.avgHR ?? 999) <= easyHRCap + 2 && $0.miles > 0.4 }
        let slower = runs.filter { $0.miles > 0.4 }.sorted { ($0.minutes / $0.miles) > ($1.minutes / $1.miles) }
        let pool = zoned.isEmpty ? Array(slower.prefix(max(1, slower.count / 2))) : zoned
        let paces = pool.map { $0.minutes / $0.miles }
        guard !paces.isEmpty else { return nil }
        return paces.reduce(0, +) / Double(paces.count)
    }

    private static func hardPace(from runs: [RunActivity]) -> Double? {
        let hard = runs.filter { $0.miles >= 2.5 && ($0.avgHR ?? 0) >= 155 }
        let fastest = runs.filter { $0.miles >= 3 }.sorted { ($0.minutes / $0.miles) < ($1.minutes / $1.miles) }
        let pool = hard.isEmpty ? Array(fastest.prefix(2)) : hard
        let paces = pool.map { $0.minutes / $0.miles }
        guard !paces.isEmpty else { return nil }
        return paces.reduce(0, +) / Double(paces.count)
    }

    static func dayCount(from: String, to: String) -> Int {
        DateKey.calendar.dateComponents([.day], from: DateKey.date(from), to: DateKey.date(to)).day ?? 0
    }
}

func fmtRaceTime(_ seconds: Int) -> String {
    let h = seconds / 3600, m = (seconds % 3600) / 60, s = seconds % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

func fmtMiles(_ miles: Double) -> String { String(format: "%.1f mi", miles) }

/// Clearly synthetic runs for tests and `-demo`. Never real Health data.
enum DemoRuns {
    static func halfPrep(today: String = DateKey.key(Date())) -> [RunActivity] {
        var out: [RunActivity] = []
        // Four weeks of Mon easy, Wed steady, Sat long. About 15 mi/week, long ~6 mi.
        for week in 1...4 {
            let monday = DateKey.addDays(DateKey.mondayKey(DateKey.date(today)), -7 * week)
            let specs: [(Int, Double, Double, Double)] = [
                (0, 40, 4.0, 132),
                (2, 38, 4.2, 158),
                (5, 62, 6.0, 136),
            ]
            for (offset, minutes, miles, hr) in specs {
                let date = DateKey.addDays(monday, offset)
                let start = DateKey.date(date).addingTimeInterval(7 * 3600)
                out.append(RunActivity(id: "demo-\(date)", source: .health, name: "Demo Run",
                                       date: date, start: start, minutes: minutes, miles: miles, avgHR: hr))
            }
        }
        return out.sorted { $0.start > $1.start }
    }
}

extension Snapshot {
    /// Race overlay is on from the start date through race day.
    func raceActive(on date: String, today: String = DateKey.key(Date())) -> Bool {
        guard let race, race.isActive(on: today) else { return false }
        return date >= race.startedOn && date <= race.date
    }

    /// Planned run for a date: race plan while it is active, otherwise the weekly schedule.
    func plannedRun(on date: String, today: String = DateKey.key(Date())) -> RunPrescription? {
        if raceActive(on: date, today: today) { return race?.runs[date] }
        let d = DateKey.date(date)
        return scheduleTemplate?.slot(DateKey.dow(d))?.run
    }

    mutating func saveRace(date: String, goalSeconds: Int?, runs: [RunActivity], recovery: RecoverySignals,
                           today: String = DateKey.key(Date())) {
        guard let template = scheduleTemplate else { return }
        race = RacePlanner.plan(today: today, raceDate: date, goalSeconds: goalSeconds, runs: runs,
                                recovery: recovery, template: template, days: self.days, previous: race)
    }

    mutating func refreshRace(runs: [RunActivity], recovery: RecoverySignals, today: String = DateKey.key(Date())) {
        guard let race, race.isActive(on: today), let template = scheduleTemplate else { return }
        self.race = RacePlanner.plan(today: today, raceDate: race.date, goalSeconds: race.goalSeconds, runs: runs,
                                     recovery: recovery, template: template, days: days, previous: race)
    }

    mutating func clearRace() { race = nil }
}
