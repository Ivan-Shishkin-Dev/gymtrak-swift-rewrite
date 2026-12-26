import Foundation

// The Zone 2 plan adjusting itself from the runs actually done. Small fixed rules, checked when runs refresh:
//
//  - After more than 10 days without a run: restart at 70% of the last full week, then build again.
//  - A finished week with fewer than 2 runs, or under 60% of its minutes: repeat it; later weeks move back one.
//  - A finished week whose runs averaged over HR 150 (two or more with heart rate): next week keeps the same minutes.
//  - No run this week may be more than 10% longer than the longest run of the last 30 days (first week exempt).
//
// A missed run is never made up or moved to another day, and nothing here ever adds minutes.
// Each change is recorded with a one-line reason and the weeks as they were, so it can be undone.
// An undone change stays recorded, so the same rule does not fire again for that week.

/// One change the app made to the run plan.
struct RunChange: Codable, Hashable, Identifiable, Sendable {
    /// The rule and the week it was for ("week-2027-01-04"), so each fires once.
    var id: String
    var date: String
    var reason: String
    /// The plan weeks just before this change.
    var before: [ProgramWeek]
    var undone: Bool?

    var isUndone: Bool { undone ?? false }
}

/// What was run in one Monday–Sunday week.
struct WeekRuns: Equatable, Sendable {
    /// Days with a run.
    var days = 0
    var minutes: Double = 0
    /// Average heart rate of each run that has one.
    var heartRates: [Double] = []

    var averageHR: Double? { heartRates.isEmpty ? nil : heartRates.reduce(0, +) / Double(heartRates.count) }
}

enum RunAdjust {
    static let minRunsForWeek = 2
    static let minShareOfMinutes = 0.6
    static let daysOffRestart = 10
    static let restartShare = 0.7
    static let longestGrowth = 1.1
    static let longestWindowDays = 30
    /// Shorter than this is not counted as a run.
    static let minRunMinutes = 5.0

    static func weekRuns(_ runs: [RunRecord], monday: String) -> WeekRuns {
        let sunday = DateKey.addDays(monday, 6)
        let mine = runs.filter { $0.date >= monday && $0.date <= sunday && $0.minutes >= minRunMinutes }
        return WeekRuns(days: Set(mine.map(\.date)).count, minutes: mine.reduce(0) { $0 + $1.minutes },
                        heartRates: mine.compactMap(\.avgHR))
    }

    /// A week counts as done with at least 2 runs (or all of them, if fewer were planned) and 60% of its minutes.
    static func isFull(_ week: ProgramWeek, _ done: WeekRuns) -> Bool {
        let planned = week.slots.filter { $0.run != nil }.count
        return done.days >= min(minRunsForWeek, planned) && done.minutes >= Double(week.runMinutes) * minShareOfMinutes
    }
}

extension ProgramWeek {
    /// Which written week of the Zone 2 plan this is. Weeks saved before steps existed go by their number.
    var zone2Step: Int { step ?? id - 1 }
}

extension Snapshot {
    /// Changes still in force, oldest first.
    var activeRunChanges: [RunChange] { (runChanges ?? []).filter { !$0.isUndone } }

    /// The newest change in force made this week, for the one-line reason on Today.
    func latestRunChange(today: String) -> RunChange? {
        let monday = DateKey.mondayKey(DateKey.date(today))
        return activeRunChanges.last { $0.date >= monday }
    }

    /// Put the plan back as it was before the newest change. Older ones undo in turn.
    mutating func undoLatestRunChange() {
        guard var list = runChanges, let i = list.lastIndex(where: { !$0.isUndone }) else { return }
        programWeeks = list[i].before
        list[i].undone = true
        runChanges = list
    }

    private mutating func record(_ id: String, today: String, reason: String, before: [ProgramWeek], now: EpochMs) {
        runChanges = (runChanges ?? []) + [RunChange(id: id, date: today, reason: reason, before: before)]
        // Weeks stay numbered in date order.
        programWeeks = (programWeeks ?? []).sorted { $0.startDate < $1.startDate }.enumerated().map { n, week in
            var w = week
            if w.step == nil { w.step = w.id - 1 }
            w.id = n + 1
            w.updatedAt = now
            return w
        }
    }

    /// Check the rules against the runs done and change the plan where one applies. Returns true when it changed.
    /// `runs` is every run, synced and logged, with no day counted twice (`allRuns`).
    @discardableResult
    mutating func adjustRuns(runs: [RunRecord], today: String = DateKey.key(Date()), now: EpochMs = nowMs()) -> Bool {
        guard let start = zone2Start, today >= start, !raceActive(on: today, today: today) else { return false }
        let past = runs.filter { $0.date <= today && $0.minutes >= RunAdjust.minRunMinutes }
        // Without any run on record there is nothing to judge by (Health may not be connected).
        guard let lastRun = past.map(\.date).max() else { return false }
        let handled = Set((runChanges ?? []).map(\.id))
        let thisMonday = DateKey.mondayKey(DateKey.date(today))
        let lastMonday = DateKey.addDays(thisMonday, -7)
        var changed = false
        var restarted = false

        let daysOff = RacePlanner.dayCount(from: lastRun, to: today)
        // The plan's own first week is already the gentle start, so a gap before it changes nothing.
        if daysOff > RunAdjust.daysOffRestart, thisMonday > start {
            if !handled.contains("restart-\(thisMonday)") {
                restarted = restart(thisMonday: thisMonday, daysOff: daysOff, runs: past, today: today, now: now)
                changed = restarted
            }
        } else if lastMonday >= start, !handled.contains("week-\(lastMonday)") {
            changed = judgeWeek(lastMonday, thisMonday: thisMonday, runs: past, today: today, now: now)
        }
        // A restart week is already short; the cap is for weeks that follow the plan.
        if !restarted, !handled.contains("cap-\(thisMonday)") {
            if capToLongest(thisMonday: thisMonday, runs: past, today: today, now: now) { changed = true }
        }
        return changed
    }

    /// Repeat a thin week, or hold the minutes after a week run too hard.
    private mutating func judgeWeek(_ monday: String, thisMonday: String, runs: [RunRecord], today: String, now: EpochMs) -> Bool {
        let list = weeks
        guard let i = list.firstIndex(where: { $0.startDate == monday }), i + 1 < list.count else { return false }
        let week = list[i]
        let done = RunAdjust.weekRuns(runs, monday: monday)
        let planned = week.slots.filter { $0.run != nil }.count

        if !RunAdjust.isFull(week, done) {
            var copy = week
            copy.startDate = thisMonday
            var out = Array(list[...i]) + [copy]
            out += list[(i + 1)...].map { w in var w = w; w.startDate = DateKey.addDays(w.startDate, 7); return w }
            programWeeks = out
            let what = done.days < min(RunAdjust.minRunsForWeek, planned)
                ? "\(done.days) of \(planned) runs"
                : "\(Int(done.minutes.rounded())) of \(week.runMinutes) min"
            record("week-\(monday)", today: today, reason: "Last week: \(what). Repeating it; later weeks move back one.",
                   before: list, now: now)
            return true
        }

        if done.heartRates.count >= 2, let hr = done.averageHR, hr > Double(Zone2Plan.jogCap) {
            var next = list[i + 1]
            var held = false
            for n in next.slots.indices {
                guard let run = next.slots[n].run, let last = week.slot(next.slots[n].dow)?.run, run.durationMin > last.durationMin else { continue }
                next.slots[n].run?.durationMin = last.durationMin
                held = true
            }
            guard held else { return false }
            programWeeks = list.map { $0.id == next.id ? next : $0 }
            record("week-\(monday)", today: today,
                   reason: "Last week's runs averaged HR \(Int(hr.rounded())). Same minutes this week: slow down, walk sooner.",
                   before: list, now: now)
            return true
        }
        return false
    }

    /// After a long gap: this week at 70% of the last full week, then that week again, then on as written.
    private mutating func restart(thisMonday: String, daysOff: Int, runs: [RunRecord], today: String, now: EpochMs) -> Bool {
        let list = weeks
        guard let first = list.first else { return false }
        let earlier = list.filter { $0.startDate < thisMonday }
        let base = earlier.last { RunAdjust.isFull($0, RunAdjust.weekRuns(runs, monday: $0.startDate)) } ?? first
        var eased = base
        eased.slots = eased.slots.map { slot in
            var s = slot
            if let run = slot.run {
                s.run = Zone2Plan.run(run.label == .paceTest ? .long : run.label,
                                      minutes: max(10, Int((Double(run.durationMin) * RunAdjust.restartShare).rounded())),
                                      timing: run.timing)
            }
            return s
        }
        // Every written week after that one comes round again, once each, in order.
        var later: [ProgramWeek] = []
        for week in list where week.zone2Step > base.zone2Step {
            if let n = later.firstIndex(where: { $0.zone2Step == week.zone2Step }) { later[n] = week } else { later.append(week) }
        }
        var ahead = [eased, base] + later
        for n in ahead.indices { ahead[n].startDate = DateKey.addDays(thisMonday, n * 7) }
        programWeeks = earlier + ahead
        record("restart-\(thisMonday)", today: today,
               reason: "\(daysOff) days without a run. This week is 70% of your last full week, then it builds again.",
               before: list, now: now)
        return true
    }

    /// Trim this week's remaining runs to 110% of the longest run in the last 30 days. The plan's first week is exempt.
    private mutating func capToLongest(thisMonday: String, runs: [RunRecord], today: String, now: EpochMs) -> Bool {
        let list = weeks
        guard let i = list.firstIndex(where: { $0.startDate == thisMonday }), list[i].zone2Step > 0 else { return false }
        let since = DateKey.addDays(today, -RunAdjust.longestWindowDays)
        guard let longest = runs.filter({ $0.date >= since }).map(\.minutes).max() else { return false }
        let cap = max(10, Int(longest * RunAdjust.longestGrowth + 0.001))
        var week = list[i]
        var trimmed: [String] = []
        for n in week.slots.indices {
            guard let run = week.slots[n].run, week.date(of: week.slots[n].dow) >= today, run.durationMin > cap else { continue }
            week.slots[n].run?.durationMin = cap
            trimmed.append("\(week.slots[n].dow.short) \(cap) min, not \(run.durationMin)")
        }
        guard !trimmed.isEmpty else { return false }
        programWeeks = list.map { $0.id == week.id ? week : $0 }
        record("cap-\(thisMonday)", today: today,
               reason: "Longest run in 30 days is \(Int(longest.rounded())) min. \(trimmed.joined(separator: "; ")).",
               before: list, now: now)
        return true
    }
}
