import Foundation

// Adaptive half-marathon plan. The weekly schedule stays the source of truth;
// while a race is set, planned runs from today through race day overlay that week.
// Removing the race, or the day after it, brings the normal runs back.
//
// Volume grows from what he already runs, with a cutback week about every fourth
// week. Missed miles are not stacked onto later days. Easy days stay easy.
// The taper is protected.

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
    /// Frozen at the start of the plan so a refresh does not restart the build.
    var baseWeeklyMiles: Double?
    var baseLongestMiles: Double?
    var baseEasyPace: Double?
    /// Extra minutes added to later quality runs after an easier-than-planned session.
    var qualityBumpMin: Int?
    var lastStepUpOn: String?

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
    /// Saturday nearest two months from `today`. Feb 20, 2027 when today is Dec 23, 2026.
    static func defaultDate(today: String = DateKey.key(Date())) -> String {
        let target = DateKey.key(DateKey.calendar.date(byAdding: .month, value: 2, to: DateKey.date(today)) ?? DateKey.date(today))
        let dow = DateKey.dow(DateKey.date(target)).index
        let forward = (5 - dow + 7) % 7
        let backward = (dow - 5 + 7) % 7
        if forward == 0 { return target }
        // A tie goes to the later Saturday so the build is not shorter than two months.
        return forward <= backward ? DateKey.addDays(target, forward) : DateKey.addDays(target, -backward)
    }

    static var defaultDate: String { defaultDate() }
    static let halfMiles = 13.1094
    /// Weekly miles never jump more than this.
    static let weeklyIncreaseCap = 0.10
    /// Long run grows by at most this many miles in a week.
    static let longIncreaseCap = 1.0
    /// Long run never exceeds this, even for a fit runner.
    static let longMilesCap = 12.0
    /// Share of the weekly budget the long run may take, so easy and quality runs stay real.
    static let longWeekShare = 0.55
    /// Cutback weeks drop to this share of the week before.
    static let cutbackShare = 0.75

    /// How far the long run may grow past the starting longest, scaled to the time left.
    static func longGainCap(daysLeft: Int) -> Double {
        let weeks = max(1, daysLeft / 7)
        return min(6.0, max(3.0, Double(weeks - 2)))
    }
    /// Last this many days before the race are the taper.
    static let taperDays = 10
    /// Easy running stays at or under this heart rate when we have no better zone.
    static let easyHRCap = 145.0
    /// A missed-run note only covers this many days.
    static let missedLookbackDays = 3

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
        let ambitious = Int((Double(predicted) * 0.97).rounded())
        return (ambitious, fitness.basis)
    }

    /// Plain warning when a goal is faster than current fitness supports, or mileage is too low to build safely.
    static func reachability(goalSeconds: Int?, fitness: RunFitness, daysLeft: Int) -> String? {
        if !fitness.enoughForGoal {
            return "Need more runs with distance before a time goal."
        }
        guard let predicted = predictedHalfSeconds(fitness) else { return nil }
        let weeksLeft = max(1, daysLeft / 7)
        if fitness.weeklyMiles < 10 && daysLeft < 70 {
            return "Mileage is low for a half in \(weeksLeft) weeks. Weekly miles stay capped."
        }
        if fitness.longestMiles < 6 && daysLeft < 50 {
            if let goalSeconds, Double(goalSeconds) < Double(predicted) * 0.95 {
                return "Goal looks out of reach. Longest run is \(fmtMiles(fitness.longestMiles))."
            }
            if fitness.weeklyMiles < 12 {
                return "\(weeksLeft) weeks is short from \(fmtMiles(fitness.weeklyMiles))/week. Aim to finish strong."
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
        let startedOn = previous?.startedOn ?? today
        let baseWeekly = previous?.baseWeeklyMiles ?? max(fit.weeklyMiles, 3)
        let baseLongest = previous?.baseLongestMiles ?? max(fit.longestMiles, 3)
        let basePace = previous?.baseEasyPace ?? (fit.easyPace ?? 11)
        let suggestion = suggestGoal(fit)
        let daysLeft = dayCount(from: today, to: raceDate)
        let warning = reachability(goalSeconds: goalSeconds ?? suggestion?.seconds, fitness: fit, daysLeft: daysLeft)

        var bump = previous?.qualityBumpMin ?? 0
        var stepUpOn = previous?.lastStepUpOn
        let easier = easierQuality(runs: runs, today: today, previous: previous, fitness: fit)
        if easier, !fit.recoveryPoor, !ranHot(runs: runs, today: today, previous: previous),
           let last = runs.filter({ $0.date <= today }).max(by: { $0.start < $1.start }),
           stepUpOn != last.date {
            bump += 5
            stepUpOn = last.date
        }

        var built = generate(startedOn: startedOn, today: today, raceDate: raceDate,
                             goalSeconds: goalSeconds ?? suggestion?.seconds,
                             fitness: fit, baseWeekly: baseWeekly, baseLongest: baseLongest, basePace: basePace,
                             qualityBumpMin: bump, runs: runs, previous: previous, template: template, days: days)
        if let previous {
            for (date, rx) in previous.runs where date < today { built[date] = rx }
        }
        let reason = adjustmentReason(today: today, previous: previous, runs: runs, fitness: fit,
                                      easier: easier && bump > (previous?.qualityBumpMin ?? 0))
        if fit.recoveryPoor || ranHot(runs: runs, today: today, previous: previous) {
            built = softenNextHard(built, today: today, raceDate: raceDate)
        }
        return RaceGoal(date: raceDate, goalSeconds: goalSeconds, startedOn: startedOn,
                        runs: built, lastReason: reason, lastAdjustedOn: reason == nil ? nil : today,
                        suggestedGoalSeconds: suggestion?.seconds, suggestionBasis: suggestion?.basis ?? fit.basis,
                        goalOutOfReach: warning != nil, fitnessNote: warning ?? (fit.enoughForGoal ? nil : fit.basis),
                        baseWeeklyMiles: baseWeekly, baseLongestMiles: baseLongest, baseEasyPace: basePace,
                        qualityBumpMin: bump == 0 ? nil : bump, lastStepUpOn: stepUpOn)
    }

    static func generate(startedOn: String, today: String, raceDate: String, goalSeconds: Int?,
                         fitness: RunFitness, baseWeekly: Double, baseLongest: Double, basePace: Double,
                         qualityBumpMin: Int, runs: [RunActivity], previous: RaceGoal?, template: ProgramWeek, days: [Day]) -> [String: RunPrescription] {
        let pace = basePace
        let hardPace = fitness.hardPace ?? max(6.5, pace - 1.4)
        let racePace = goalSeconds.map { Double($0) / 60 / halfMiles } ?? predictedHalfSeconds(fitness).map { Double($0) / 60 / halfMiles }
        let runDows = plannedRunDays(template: template, days: days)
        let longDow = longDay(runDows, template: template, days: days)
        let qualityDow = qualityDay(runDows, long: longDow, template: template, days: days)
        let startMonday = DateKey.mondayKey(DateKey.date(startedOn))
        let daysLeft = dayCount(from: startedOn, to: raceDate)
        let longCap = min(longMilesCap, baseLongest + longGainCap(daysLeft: daysLeft))
        let historyLongest = runs.filter { $0.date < startedOn && $0.date >= DateKey.addDays(startedOn, -28) && $0.miles > 0.4 }.map(\.miles).max() ?? baseLongest

        var out: [String: RunPrescription] = [:]
        var date = startedOn
        var prevBudget = baseWeekly
        var lastBuildBudget = baseWeekly
        var lastBuildLong = baseLongest
        var peakLong = baseLongest
        var previousWasCutback = false
        var missedLongStreak = 0
        var missedWeekStreak = 0
        var lastCompletedLong = baseLongest
        var lastCompletedBuildBudget = baseWeekly
        var holdLongAtCompleted = false
        var claimed: Set<String> = []
        var observedLongs: Set<String> = []
        var observedWeeks: Set<String> = []
        var taperWeekNumber = 0

        while date <= raceDate {
            let monday = DateKey.mondayKey(DateKey.date(date))
            let weekIndex = max(0, dayCount(from: startMonday, to: monday) / 7)
            let weekEnd = DateKey.addDays(monday, 6)
            let taperStart = DateKey.addDays(raceDate, -taperDays)
            let taperWeek = monday < raceDate && taperStart <= weekEnd
            let cutback = !taperWeek && weekIndex > 0 && (weekIndex + 1) % 4 == 0
            let longDate = longDate(inWeekStarting: monday, longDow: longDow, startedOn: startedOn, raceDate: raceDate)

            // Finished long runs set the build level. A miss stays in effect after the note expires.
            if let longDate, longDate < today, !observedLongs.contains(longDate) {
                observedLongs.insert(longDate)
                let plannedMiles = previous?.runs[longDate].map { Double($0.durationMin) / pace } ?? lastBuildLong
                let hit = matchedRun(on: longDate, runs: runs, claimed: &claimed)
                let taperLong = dayCount(from: longDate, to: raceDate) <= taperDays
                if taperLong {
                    // Taper longs do not move the build level.
                } else if cutback {
                    previousWasCutback = true
                    if hit == nil { missedLongStreak += 1 } else { missedLongStreak = 0 }
                } else if let hit {
                    let short = hit.miles < plannedMiles * 0.75
                    if short {
                        // A short long run is a miss. Keep the level reached before it.
                        missedLongStreak += 1
                    } else {
                        missedLongStreak = 0
                        // A longer-than-planned run cannot raise the build past the normal step.
                        let step = weekIndex == 0 ? lastBuildLong : lastBuildLong + longIncreaseCap
                        lastBuildLong = min(max(hit.miles, weekIndex == 0 ? baseLongest : lastBuildLong), step, longCap)
                        lastCompletedLong = lastBuildLong
                        holdLongAtCompleted = false
                    }
                    peakLong = max(peakLong, lastBuildLong)
                    previousWasCutback = false
                } else {
                    missedLongStreak += 1
                    previousWasCutback = false
                }
            }

            // A finished week sets the weekly level. An empty week never becomes the base.
            if weekEnd < today, monday >= startedOn, !taperWeek, !observedWeeks.contains(monday) {
                observedWeeks.insert(monday)
                let done = completedMiles(runs: runs, monday: monday, weekEnd: weekEnd, planned: previous)
                let plannedWeek = previous.map { plannedMiles($0, monday: monday, weekEnd: weekEnd, raceDate: raceDate, easyPace: pace, hardPace: hardPace) } ?? lastBuildBudget
                var weekClaim: Set<String> = []
                let longHit = longDate.flatMap { matchedRun(on: $0, runs: runs, claimed: &weekClaim) }
                let plannedLong = longDate.flatMap { previous?.runs[$0] }.map { Double($0.durationMin) / pace } ?? lastBuildLong
                let longShort = longDate != nil && (longHit == nil || (longHit?.miles ?? 0) < plannedLong * 0.75)
                let othersDone = done >= max(0, plannedWeek - plannedLong) * 0.7
                let mostlyMissed = done < plannedWeek * 0.85 && !(longShort && othersDone)
                if mostlyMissed {
                    missedWeekStreak += 1
                    let factor = missedWeekStreak >= 3 ? 0.50 : (missedWeekStreak == 2 ? 0.70 : 0.85)
                    lastBuildBudget = max(lastCompletedBuildBudget * factor, done)
                    prevBudget = lastBuildBudget
                    holdLongAtCompleted = true
                    previousWasCutback = false
                } else if cutback {
                    missedWeekStreak = 0
                    previousWasCutback = true
                } else if longShort {
                    // Only the long run was missed or short. Keep the week, and do not lower the long-run level.
                    missedWeekStreak = 0
                    lastBuildBudget = max(lastCompletedBuildBudget, done)
                    prevBudget = lastBuildBudget
                    previousWasCutback = false
                } else {
                    missedWeekStreak = 0
                    lastCompletedBuildBudget = max(done, plannedWeek)
                    lastBuildBudget = lastCompletedBuildBudget
                    prevBudget = lastBuildBudget
                    previousWasCutback = false
                }
            }

            var budget: Double
            if taperWeek {
                // Step down from the last build week once per taper week, even after that week is over.
                taperWeekNumber += 1
                budget = lastBuildBudget * pow(0.70, Double(taperWeekNumber))
            } else if cutback && missedWeekStreak == 0 {
                budget = lastBuildBudget * cutbackShare
            } else if previousWasCutback {
                budget = lastBuildBudget * (1 + weeklyIncreaseCap)
            } else if weekIndex == 0 {
                budget = baseWeekly
            } else {
                budget = min(baseWeekly * pow(1 + weeklyIncreaseCap, Double(weekIndex)), prevBudget * (1 + weeklyIncreaseCap), lastBuildBudget * (1 + weeklyIncreaseCap))
            }

            let ceiling = longCeiling(runs: runs, today: today, startedOn: startedOn, historyLongest: historyLongest,
                                      missedLongStreak: missedLongStreak, previousWasCutback: previousWasCutback, lastBuildLong: lastBuildLong)

            var weekSessions: [(String, RunLabel, Double, Bool)] = []
            var cursor = monday
            while cursor <= weekEnd && cursor <= raceDate {
                if cursor == raceDate {
                    cursor = DateKey.addDays(cursor, 1)
                    continue
                }
                let dow = DateKey.dow(DateKey.date(cursor))
                let left = dayCount(from: cursor, to: raceDate)
                let taper = left <= taperDays
                if runDows.contains(dow) {
                    if dow == longDow {
                        var target: Double
                        if taper {
                            target = min(max(2.5, peakLong * 0.60), max(2.5, lastBuildLong))
                        } else if cutback {
                            target = lastBuildLong * cutbackShare
                        } else if weekIndex == 0 {
                            target = baseLongest
                        } else {
                            target = lastBuildLong + longIncreaseCap
                        }
                        if !taper { target = min(target, ceiling + longIncreaseCap) }
                        if holdLongAtCompleted && !taper && !cutback { target = min(target, lastCompletedLong) }
                        target = min(target, longCap, budget * longWeekShare)
                        if !taper && !cutback && cursor >= today { lastBuildLong = target }
                        peakLong = max(peakLong, taper || cutback ? peakLong : target)
                        weekSessions.append((cursor, .long, target, taper))
                    } else if dow == qualityDow && !taper && !cutback && left > 4 {
                        let label: RunLabel = weekIndex >= 2 ? .tempo : .intervals
                        weekSessions.append((cursor, label, 0, false))
                    } else {
                        weekSessions.append((cursor, .easy, 0, taper || cutback))
                    }
                }
                cursor = DateKey.addDays(cursor, 1)
            }

            allocate(&weekSessions, budget: budget, qualityBumpMin: qualityBumpMin)
            weekSessions = trimToBudget(weekSessions, budget: budget, easyPace: pace, hardPace: hardPace)

            for (key, label, miles, taper) in weekSessions where key >= today {
                let usePace = label.isEasy ? pace : hardPace
                out[key] = session(label, miles: miles, pace: usePace, racePace: racePace,
                                   timing: template.slot(DateKey.dow(DateKey.date(key)))?.liftDayId == nil ? .standalone : .afterLift,
                                   taper: taper, weekIndex: weekIndex)
            }
            if raceDate >= monday && raceDate <= weekEnd && raceDate >= today {
                out[raceDate] = raceDay(goalSeconds: goalSeconds, racePace: racePace, fitness: fitness)
            }

            let planned = weekSessions.reduce(0.0) { sum, s in
                let p = s.1.isEasy ? pace : hardPace
                return sum + Double(RunCoach.round5(s.2 * p)) / p
            }
            if weekEnd >= today {
                prevBudget = planned > 0 ? planned : budget
                if !taperWeek && !cutback {
                    lastBuildBudget = prevBudget
                    previousWasCutback = false
                } else if cutback {
                    previousWasCutback = true
                }
            }
            date = DateKey.addDays(weekEnd, 1)
        }
        return out
    }

    private static func longDate(inWeekStarting monday: String, longDow: Dow, startedOn: String, raceDate: String) -> String? {
        var cursor = monday
        let end = DateKey.addDays(monday, 6)
        while cursor <= end {
            if DateKey.dow(DateKey.date(cursor)) == longDow, cursor >= startedOn, cursor < raceDate { return cursor }
            cursor = DateKey.addDays(cursor, 1)
        }
        return nil
    }

    /// Longest completed run the next long run may grow from.
    private static func longCeiling(runs: [RunActivity], today: String, startedOn: String, historyLongest: Double,
                                    missedLongStreak: Int, previousWasCutback: Bool, lastBuildLong: Double) -> Double {
        if missedLongStreak >= 2 {
            let recent = runs.filter { $0.date < today && $0.date >= DateKey.addDays(today, -21) && $0.miles > 0.4 }.map(\.miles).max()
            return recent ?? historyLongest
        }
        if previousWasCutback { return lastBuildLong }
        let sinceStart = runs.filter { $0.date < today && $0.date >= startedOn && $0.miles > 0.4 }.map(\.miles).max() ?? 0
        return max(historyLongest, sinceStart, lastBuildLong)
    }

    private static func completedMiles(runs: [RunActivity], monday: String, weekEnd: String, planned: RaceGoal?) -> Double {
        var total = 0.0
        var counted: Set<String> = []
        var claimed: Set<String> = []
        if let planned {
            for day in planned.runs.keys.sorted() where day >= monday && day <= weekEnd {
                if let hit = matchedRun(on: day, runs: runs, claimed: &claimed) {
                    total += hit.miles
                    counted.insert(hit.id)
                }
            }
        }
        for run in runs where run.date >= monday && run.date <= weekEnd && !counted.contains(run.id) {
            total += run.miles
        }
        return total
    }

    private static func plannedMiles(_ race: RaceGoal, monday: String, weekEnd: String, raceDate: String, easyPace: Double, hardPace: Double) -> Double {
        race.runs.filter { $0.key >= monday && $0.key <= weekEnd && $0.key != raceDate }.reduce(0) { sum, item in
            let pace = item.value.label.isEasy ? easyPace : hardPace
            return sum + Double(item.value.durationMin) / pace
        }
    }

    static func mondayOf(_ day: String) -> String { DateKey.mondayKey(DateKey.date(day)) }

    static func miles(runs: [RunActivity], from: String, to: String) -> Double {
        runs.filter { $0.date >= from && $0.date <= to }.map(\.miles).reduce(0, +)
    }

    /// Longest run in the last two weeks, ignoring anything dated after today.
    static func completedLongest(runs: [RunActivity], today: String, fallback: Double) -> Double {
        let recent = runs.filter { $0.date <= today && $0.date >= DateKey.addDays(today, -14) && $0.miles > 0.4 }
        return recent.map(\.miles).max() ?? fallback
    }

    /// A planned run counts if it was done that day or one day early or late.
    static func matchedRun(on planned: String, runs: [RunActivity], claimed: inout Set<String>) -> RunActivity? {
        let window = [planned, DateKey.addDays(planned, -1), DateKey.addDays(planned, 1)]
        let hit = runs.filter { window.contains($0.date) && !claimed.contains($0.id) }.max { $0.miles < $1.miles }
        if let hit { claimed.insert(hit.id) }
        return hit
    }

    /// Fill easy and quality miles from what the long run leaves in the weekly budget.
    private static func allocate(_ sessions: inout [(String, RunLabel, Double, Bool)], budget: Double, qualityBumpMin: Int) {
        guard let longIndex = sessions.firstIndex(where: { $0.1 == .long }) else {
            let each = sessions.isEmpty ? 0 : budget / Double(sessions.count)
            for i in sessions.indices { sessions[i].2 = max(1.0, each) }
            return
        }
        var remaining = max(0, budget - sessions[longIndex].2)
        let others = sessions.indices.filter { $0 != longIndex }
        guard !others.isEmpty else { return }
        let quality = others.filter { !sessions[$0].1.isEasy }
        let easy = others.filter { sessions[$0].1.isEasy }
        if let q = quality.first {
            let qMiles = min(5.0, max(1.5, remaining * 0.45)) + Double(qualityBumpMin) / 10.0
            sessions[q].2 = min(qMiles, remaining * 0.55)
            remaining -= sessions[q].2
        }
        if !easy.isEmpty {
            let each = max(1.0, remaining / Double(easy.count))
            for i in easy { sessions[i].2 = min(5.0, each) }
        } else if quality.count > 1 {
            let each = remaining / Double(quality.count - 1)
            for i in quality.dropFirst() { sessions[i].2 = max(1.0, each) }
        }
    }

    /// After 5-minute rounding, shrink easy then quality until the week fits the budget.
    private static func trimToBudget(_ sessions: [(String, RunLabel, Double, Bool)], budget: Double,
                                     easyPace: Double, hardPace: Double) -> [(String, RunLabel, Double, Bool)] {
        var out = sessions
        func total() -> Double {
            out.reduce(0) { sum, s in
                let pace = s.1.isEasy ? easyPace : hardPace
                return sum + Double(RunCoach.round5(s.2 * pace)) / pace
            }
        }
        var guardCount = 0
        while total() > budget + 0.05 && guardCount < 40 {
            guardCount += 1
            if let i = out.indices.reversed().first(where: { out[$0].1 == .easy && out[$0].2 > 1.0 }) {
                out[i].2 = max(1.0, out[i].2 - 0.4)
            } else if let i = out.indices.reversed().first(where: { !out[$0].1.isEasy && out[$0].1 != .long && out[$0].2 > 1.2 }) {
                out[i].2 = max(1.2, out[i].2 - 0.4)
            } else if let i = out.indices.first(where: { out[$0].1 == .long && out[$0].2 > 2.0 }) {
                out[i].2 = max(2.0, out[i].2 - 0.3)
            } else {
                break
            }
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

    static func easierQuality(runs: [RunActivity], today: String, previous: RaceGoal?, fitness: RunFitness) -> Bool {
        guard let previous else { return false }
        var claimed: Set<String> = []
        guard let plannedDate = previous.runs.keys.sorted().last(where: { date in
            date <= today && date >= DateKey.addDays(today, -2) && previous.runs[date]?.label.isEasy == false
        }), let planned = previous.runs[plannedDate],
              let last = matchedRun(on: plannedDate, runs: runs, claimed: &claimed) else { return false }
        if let hr = last.avgHR, hr < Double(planned.hrZoneMin) - 5 { return true }
        guard last.miles > 0.4 else { return false }
        let pace = last.minutes / last.miles
        let reference = fitness.hardPace ?? ((previous.baseEasyPace ?? 11) - 1.2)
        // Clearly quicker than this runner's own hard pace, not a fixed clock time.
        return pace < reference - 0.40 && (last.avgHR ?? Double(planned.hrZoneMax)) < Double(planned.hrZoneMax)
    }

    /// A miss only counts if it was planned in the last few days and still has no run nearby.
    static func missedRun(today: String, previous: RaceGoal?, runs: [RunActivity]) -> String? {
        guard let previous else { return nil }
        var claimed: Set<String> = []
        let earliest = DateKey.addDays(today, -missedLookbackDays)
        let planned = previous.runs.keys.filter { $0 < today && $0 >= previous.startedOn }.sorted()
        var missed: String?
        for date in planned {
            let hit = matchedRun(on: date, runs: runs, claimed: &claimed)
            if hit == nil, date >= earliest { missed = date }
        }
        return missed
    }

    static func missedLongRun(today: String, previous: RaceGoal?, runs: [RunActivity]) -> Bool {
        guard let previous else { return false }
        var claimed: Set<String> = []
        for date in previous.runs.keys.sorted() where date < today && previous.runs[date]?.label == .long {
            let planned = previous.runs[date]!
            guard let hit = matchedRun(on: date, runs: runs, claimed: &claimed) else {
                if date >= DateKey.addDays(today, -8) { return true }
                continue
            }
            let plannedMiles = Double(planned.durationMin) / (previous.baseEasyPace ?? 11)
            if hit.miles < plannedMiles * 0.75, date >= DateKey.addDays(today, -8) { return true }
        }
        return false
    }

    // MARK: Internals

    private static func adjustmentReason(today: String, previous: RaceGoal?, runs: [RunActivity],
                                         fitness: RunFitness, easier: Bool) -> String? {
        guard previous != nil else { return nil }
        if ranHot(runs: runs, today: today, previous: previous) {
            return "Last run ran hot. Next hard day stays easy."
        }
        if fitness.recoveryPoor {
            return "Recovery looks low. Hard work waits."
        }
        if easier {
            return "Quality run felt easy. Next one steps up a little."
        }
        if missedLongRun(today: today, previous: previous, runs: runs) {
            return "Missed the long run. The next one stays close to your recent longest."
        }
        if let missed = missedRun(today: today, previous: previous, runs: runs) {
            return "Missed \(DateKey.label(missed, "EEE")). The next week grows from what you ran."
        }
        return nil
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
        let minutes = RunCoach.round5(max(1.0, miles) * pace)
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
        return makeRun(.timeTrial, minutes: minutes, timing: .standalone,
                       notes: goalSeconds.map { "Half marathon. Goal \(fmtRaceTime($0)). Even splits." } ?? "Half marathon. Even splits.")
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

    /// Training miles in a Monday–Sunday week, excluding race day.
    static func weekMiles(_ plan: [String: RunPrescription], monday: String, raceDate: String,
                          easyPace: Double, hardPace: Double) -> Double {
        let sunday = DateKey.addDays(monday, 6)
        return plan.filter { $0.key >= monday && $0.key <= sunday && $0.key != raceDate }.reduce(0) { sum, item in
            let pace = item.value.label.isEasy ? easyPace : hardPace
            return sum + Double(item.value.durationMin) / pace
        }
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
    func raceActive(on date: String, today: String = DateKey.key(Date())) -> Bool {
        guard let race, race.isActive(on: today) else { return false }
        return date >= race.startedOn && date <= race.date
    }

    func plannedRun(on date: String, today: String = DateKey.key(Date())) -> RunPrescription? {
        if raceActive(on: date, today: today) { return race?.runs[date] }
        let d = DateKey.date(date)
        return scheduleTemplate?.slot(DateKey.dow(d))?.run
    }

    mutating func saveRace(date: String, goalSeconds: Int?, runs: [RunActivity], recovery: RecoverySignals,
                           today: String = DateKey.key(Date())) {
        guard let template = scheduleTemplate else { return }
        // Editing the date keeps the original start and baseline so the build does not restart.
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
