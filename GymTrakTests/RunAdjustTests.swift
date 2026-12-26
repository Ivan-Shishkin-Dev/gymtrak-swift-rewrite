import Foundation
import Testing
@testable import GymTrak

/// The Zone 2 plan adjusting to the runs done, the weekly on-track numbers, and the lift rules on new exercises.
/// Plan weeks (Mon/Wed/Sat minutes): Dec 28 20/25/40, Jan 4 25/25/44, Jan 11 25/30/48, Jan 18 20/25/40, Jan 25 30/30/50.
@Suite struct RunAdjustTests {
    func plan() -> Snapshot { PlanUpdateTests.after() }

    func run(_ date: String, _ minutes: Double, hr: Double? = nil, miles: Double = 2) -> RunRecord {
        RunRecord(id: date, date: date, minutes: minutes, miles: miles, avgHR: hr)
    }

    func health(_ date: String, _ minutes: Double, hr: Double? = nil, miles: Double = 2) -> RunActivity {
        RunActivity(id: "h-" + date, source: .health, name: "Run", date: date, start: DateKey.date(date).addingTimeInterval(8 * 3600),
                    minutes: minutes, miles: miles, avgHR: hr)
    }

    func minutes(_ s: Snapshot) -> [String] {
        s.weeks.map { w in "\(w.startDate) " + w.slots.compactMap { $0.run.map { "\($0.durationMin)" } }.joined(separator: "/") }
    }

    let week1 = ["2026-12-28", "2026-12-30", "2027-01-02"]

    // MARK: Repeat a thin week

    @Test func aWeekWithOneRunRepeatsAndLaterWeeksMoveBack() {
        var s = plan()
        let before = minutes(s)
        // One run in week 1; a longer run earlier in December keeps the longest-run cap out of this.
        let runs = [run("2026-12-28", 20), run("2026-12-12", 45)]
        let did1 = s.adjustRuns(runs: runs, today: "2027-01-04", now: 9_000)
        #expect(did1)
        let m = minutes(s)
        #expect(m.count == 9 && Array(m.prefix(3)) == ["2026-12-28 20/25/40", "2027-01-04 20/25/40", "2027-01-11 25/25/44"])
        #expect(m.last == "2027-02-22 25/30/40")
        #expect(s.weeks.map(\.id) == Array(1...9) && s.isZone2Plan)
        let change = s.latestRunChange(today: "2027-01-06")
        #expect(change?.reason == "Last week: 1 of 3 runs. Repeating it; later weeks move back one.")
        // Once per week: checking again changes nothing.
        let did2 = s.adjustRuns(runs: runs, today: "2027-01-05", now: 9_100)
        #expect(!did2)
        #expect(minutes(s) == m)
        // Undo puts the weeks back, and the rule does not fire again for that week.
        s.undoLatestRunChange()
        #expect(minutes(s) == before && s.activeRunChanges.isEmpty && s.latestRunChange(today: "2027-01-06") == nil)
        let did3 = s.adjustRuns(runs: runs, today: "2027-01-06", now: 9_200)
        #expect(!did3)
        #expect(minutes(s) == before)
    }

    @Test func aWeekUnderSixtyPercentOfItsMinutesRepeats() {
        var s = plan()
        // 20 + 25 = 45 of 85 planned: under 60%.
        let did4 = s.adjustRuns(runs: [run("2026-12-28", 20), run("2026-12-30", 25)], today: "2027-01-04", now: 9_000)
        #expect(did4)
        #expect(s.weeks.count == 9)
        #expect(s.activeRunChanges.last?.reason == "Last week: 45 of 85 min. Repeating it; later weeks move back one.")
        // Two runs and 60% is enough: 25 + 30 = 55 of 85.
        var ok = plan()
        let did5 = ok.adjustRuns(runs: [run("2026-12-28", 25), run("2026-12-30", 30), run("2026-12-20", 45)], today: "2027-01-04", now: 9_000)
        #expect(!did5)
        #expect(ok.weeks.count == 8)
    }

    @Test func theChangesSurviveSaving() throws {
        var s = plan()
        s.adjustRuns(runs: [run("2026-12-28", 20)], today: "2027-01-04", now: 9_000)
        let back = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(s))
        #expect(back.runChanges == s.runChanges && minutes(back) == minutes(s))
        // Data saved before weeks had steps still reads, and counts steps from the week numbers.
        var old = plan()
        old.programWeeks = old.programWeeks?.map { var w = $0; w.step = nil; return w }
        let reread = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(old))
        #expect(reread.weeks.map(\.zone2Step) == Array(0...7))
    }

    // MARK: Nothing extra

    @Test func aGoodWeekChangesNothingAndNeverAddsMinutes() {
        var s = plan()
        let before = minutes(s)
        // Every run done, and longer than planned: the plan stays as written.
        let runs = [run("2026-12-28", 35, hr: 140), run("2026-12-30", 40, hr: 141), run("2027-01-02", 70, hr: 139)]
        let did6 = s.adjustRuns(runs: runs, today: "2027-01-04", now: 9_000)
        #expect(!did6)
        #expect(minutes(s) == before && (s.runChanges ?? []).isEmpty)
    }

    @Test func aMissedRunIsNotMovedOrStacked() {
        var s = plan()
        let before = minutes(s)
        // Monday's run missed; Wednesday comes and the week is as written.
        let did7 = s.adjustRuns(runs: [run("2026-12-26", 25)], today: "2026-12-30", now: 9_000)
        #expect(!did7)
        #expect(minutes(s) == before)
        #expect(s.plannedRun(on: "2026-12-30", today: "2026-12-30")?.durationMin == 25)
        #expect(s.plannedRun(on: "2026-12-29", today: "2026-12-30") == nil)
    }

    @Test func nothingHappensWithoutRunsOrBeforeThePlanStarts() {
        var s = plan()
        let did8 = s.adjustRuns(runs: [], today: "2027-01-25", now: 9_000)
        #expect(!did8)
        let did9 = s.adjustRuns(runs: [run("2026-12-01", 30)], today: "2026-12-26", now: 9_000)
        #expect(!did9)
        // A long gap before the first week: week 1 is already the gentle start.
        let did0 = s.adjustRuns(runs: [run("2026-12-05", 30)], today: "2026-12-29", now: 9_000)
        #expect(!did0)
        #expect((s.runChanges ?? []).isEmpty)
        var none = Snapshot(days: [], programWeeks: [PlanUpdateTests.oldWeek()])
        let did10 = none.adjustRuns(runs: [run("2026-12-01", 30)], today: "2027-01-25", now: 9_000)
        #expect(!did10)
    }

    // MARK: Heart rate

    @Test func aWeekRunTooHardHoldsNextWeeksMinutes() {
        var s = plan()
        let runs = [run(week1[0], 20, hr: 155), run(week1[1], 25, hr: 156), run(week1[2], 40, hr: 150)]
        let did11 = s.adjustRuns(runs: runs, today: "2027-01-04", now: 9_000)
        #expect(did11)
        // Next week keeps last week's minutes; nothing moves back.
        #expect(Array(minutes(s).prefix(3)) == ["2026-12-28 20/25/40", "2027-01-04 20/25/40", "2027-01-11 25/30/48"])
        #expect(s.weeks.count == 8)
        #expect(s.activeRunChanges.last?.reason == "Last week's runs averaged HR 154. Same minutes this week: slow down, walk sooner.")
        // At or under 150 on average, or only one run with a heart rate: no hold.
        var easy = plan()
        let did12 = easy.adjustRuns(runs: [run(week1[0], 20, hr: 152), run(week1[1], 25, hr: 148), run(week1[2], 40, hr: 150)],
                                 today: "2027-01-04", now: 9_000)
        #expect(!did12)
        var one = plan()
        let did13 = one.adjustRuns(runs: [run(week1[0], 20, hr: 170), run(week1[1], 25), run(week1[2], 40)], today: "2027-01-04", now: 9_000)
        #expect(!did13)
    }

    // MARK: Longest run

    @Test func noRunIsMoreThanTenPercentLongerThanTheLongestInThirtyDays() {
        var s = plan()
        // Saturday cut short to 30: the next long run is 33, not 44.
        let runs = [run(week1[0], 20), run(week1[1], 25), run(week1[2], 30)]
        let did14 = s.adjustRuns(runs: runs, today: "2027-01-04", now: 9_000)
        #expect(did14)
        #expect(minutes(s)[1] == "2027-01-04 25/25/33" && minutes(s)[2] == "2027-01-11 25/30/48")
        #expect(s.activeRunChanges.last?.reason == "Longest run in 30 days is 30 min. Sat 33 min, not 44.")
        // 40 allows 44 exactly, and the first week is never trimmed.
        var fine = plan()
        let did15 = fine.adjustRuns(runs: [run(week1[0], 20), run(week1[1], 25), run(week1[2], 40)], today: "2027-01-04", now: 9_000)
        #expect(!did15)
        var first = plan()
        let did16 = first.adjustRuns(runs: [run("2026-12-20", 15)], today: "2026-12-28", now: 9_000)
        #expect(!did16)
        #expect(minutes(first)[0] == "2026-12-28 20/25/40")
        // Runs already past this week are left alone.
        var midweek = plan()
        let did17 = midweek.adjustRuns(runs: runs + [run("2027-01-04", 25)], today: "2027-01-06", now: 9_000)
        #expect(did17)
        #expect(minutes(midweek)[1] == "2027-01-04 25/25/33")
    }

    // MARK: Restart

    @Test func afterMoreThanTenDaysOffItRestartsAtSeventyPercentAndBuildsAgain() {
        var s = plan()
        let runs = [run(week1[0], 20), run(week1[1], 25), run(week1[2], 40),
                    run("2027-01-04", 25), run("2027-01-06", 25), run("2027-01-09", 44)]
        // Ten days off is not enough.
        let did18 = s.adjustRuns(runs: runs, today: "2027-01-19", now: 9_000)
        #expect(!did18 || s.activeRunChanges.allSatisfy { !$0.id.hasPrefix("restart") })
        var r = plan()
        let did19 = r.adjustRuns(runs: runs, today: "2027-01-25", now: 9_000)
        #expect(did19)
        let m = minutes(r)
        // This week is 70% of the last full week (25/25/44), then that week again, then the weeks after it.
        #expect(Array(m[4...7]) == ["2027-01-25 18/18/31", "2027-02-01 25/25/44", "2027-02-08 25/30/48", "2027-02-15 20/25/40"])
        #expect(m.count == 12 && m.last == "2027-03-15 25/30/40")
        #expect(r.activeRunChanges.map(\.reason) == ["16 days without a run. This week is 70% of your last full week, then it builds again."])
        #expect(r.isZone2Plan && r.weeks.map(\.id) == Array(1...12))
        r.undoLatestRunChange()
        #expect(minutes(r) == minutes(plan()))
    }

    // MARK: Counting runs

    @Test func aRunOnTheSameDayInHealthAndInTheAppCountsOnce() {
        var s = plan()
        let log = RunLog(label: .easy, dow: .mon, plannedMin: 20, hrZoneMin: 135, hrZoneMax: 150, hrHardCap: 150,
                         strides: false, actualMin: 21, actualMi: 1.6)
        s.sessions.append(Session(id: "r1", dayId: 0, date: "2026-12-28", startedAt: 0, finishedAt: 1, updatedAt: 0, type: .run, run: log))
        s.sessions.append(Session(id: "r2", dayId: 0, date: "2026-12-30", startedAt: 0, finishedAt: 1, updatedAt: 0, type: .run, run: log))
        let synced = [health("2026-12-28", 20, hr: 145), health("2026-12-26", 25, hr: 140)]
        let all = s.allRuns(synced: synced)
        let w = RunAdjust.weekRuns(all, monday: "2026-12-28")
        // Monday is in both: once. Wednesday is only in the app. The Saturday before the plan is not in week 1.
        #expect(w.days == 2 && w.minutes == 41 && w.heartRates == [145])
        let t = s.trackWeek(today: DateKey.date("2026-12-31"), synced: synced)
        #expect(t.runsDone == 2 && t.minutesDone == 41 && t.runsPlanned == 3 && t.minutesPlanned == 85)
    }

    // MARK: On track

    @Test func theWeekShowsWhatWasDoneAgainstThePlan() {
        var s = plan()
        for (n, date) in ["2027-01-04", "2027-01-05"].enumerated() {
            s.sessions.append(Session(id: "l\(n)", dayId: 7 + n, date: date, startedAt: 7_000, finishedAt: 7_100 + Double(n),
                                      updatedAt: 7_100, type: .lift))
            s.sets.append(WorkoutSet(id: "l\(n)-0", sessionId: "l\(n)", exerciseId: n == 0 ? "ua-press" : "la-press",
                                     exerciseName: "x", setIndex: 0, weight: n == 0 ? "2 pl + 20" : "5 pl + 25", reps: "× 6",
                                     completedAt: 7_100, updatedAt: 7_100))
        }
        let synced = [health("2027-01-04", 25, hr: 149), health("2027-01-06", 26, hr: 153), health("2027-01-02", 40, hr: 148, miles: 3.2)]
        let t = s.trackWeek(today: DateKey.date("2027-01-07"), synced: synced)
        #expect(t.liftsDone == 2 && t.liftsPlanned == 4)
        #expect(t.runsDone == 2 && t.runsPlanned == 3 && t.minutesDone == 51 && t.minutesPlanned == 94)
        #expect(t.runsWithHR == 2 && t.runsInZone == 1)
        // The Jan 2 pace test: 40 min for 3.2 mi is 12:30, which reaches the 13:00 step. Next is 12:00.
        #expect(t.testPace == 12.5 && t.paceStep == 13 && t.nextStep == 12)

        let goals = s.goalLines()
        #expect(goals.map(\.name) == ["Machine Press", "T-Bar", "Single-Arm Pec Dec", "Lat Pulldown", "Leg Press",
                                      "Single-Leg Extension", "Single-Leg Curl"])
        let press = goals.first { $0.name == "Machine Press" }
        #expect(press?.current == "2 pl + 20 × 6" && press?.goal == "3 pl × 6")
        #expect((press?.fraction ?? 0) > 0.7 && (press?.fraction ?? 1) < 1)
        let pull = goals.first { $0.name == "Lat Pulldown" }
        #expect(pull?.current == nil && pull?.goal == "250 lb × 6")
    }

    @Test func bodyWeightIsAveragedPerWeek() {
        let w = weeklyWeights([("2026-12-21", 172), ("2026-12-23", 173), ("2026-12-28", 173.5), ("2026-12-27", 174)])
        #expect(w == [WeekWeight(monday: "2026-12-21", pounds: 173), WeekWeight(monday: "2026-12-28", pounds: 173.5)])
        #expect(weeklyWeights([]).isEmpty)
    }

    // MARK: Reminders

    @Test func theOptionalRunBeforeThePlanGetsNoReminder() {
        let s = plan()
        let saturday = DateKey.date("2026-12-26").addingTimeInterval(6 * 3600)
        let p = Notifier.plan(s, runs: [], prefs: NotificationPrefs(), now: saturday)
        #expect(!p.contains { $0.id.hasSuffix("2026-12-26") && !$0.id.hasPrefix("gt-recap") })
        let missed = p.first { $0.id == "gt-missed-2026-12-28" }
        #expect(missed != nil && missed?.body == "It's on today's plan if you still want it.")
        var off = NotificationPrefs()
        off.missed = false
        #expect(!Notifier.plan(s, runs: [], prefs: off, now: saturday).contains { $0.id.hasPrefix("gt-missed") })
    }

    // MARK: Lifting rules on the new exercises

    /// Machine Hip Thrust is new in Lower B with no load. Log it on Fridays and ask what comes next.
    func thrustAdvice(reps: [[Int]], rir: Int?, today: String) -> LiftAdvice {
        var s = plan()
        let ex = s.exercises.first { $0.name.contains("Hip Thrust") }!
        for (n, done) in reps.enumerated() {
            let id = "t\(n)"
            s.sessions.append(Session(id: id, dayId: 10, date: DateKey.addDays("2027-01-01", n * 7), startedAt: 6_000 + Double(n),
                                      finishedAt: 6_500 + Double(n), updatedAt: 6_500, type: .lift))
            for (i, r) in done.enumerated() {
                var st = WorkoutSet(id: "\(id)-\(i)", sessionId: id, exerciseId: ex.id, exerciseName: ex.name, setIndex: i,
                                    weight: "100 lb", reps: "× \(r)", targetWeight: "100 lb", targetReps: "× 8",
                                    completedAt: 6_500, updatedAt: 6_500)
                if i == 0 { st.rir = rir }
                s.sets.append(st)
            }
        }
        return s.liftAdvice(for: ex, today: today)
    }

    @Test func aNewExerciseProgressesLikeAnyOther() {
        // 8s twice at the same load: add weight.
        let up = thrustAdvice(reps: [[8, 8, 8], [8, 8, 8]], rir: nil, today: "2027-01-15")
        #expect(up.kind == .push && up.steps == 1)
        // Once is not enough.
        #expect(thrustAdvice(reps: [[8, 8, 8]], rir: nil, today: "2027-01-08").steps == 0)
    }

    @Test func aTopSetToFailureNeverRaisesTheLoad() {
        let a = thrustAdvice(reps: [[8, 8, 8], [8, 8, 8]], rir: 0, today: "2027-01-15")
        #expect(a.steps == 0 && a.kind == .hold)
    }

    @Test func aWeekOrMoreOffALiftRepeatsTheLastLoad() {
        // Last done Jan 8. The next Friday is the usual week; the one after means a week was missed.
        #expect(thrustAdvice(reps: [[8, 8, 8], [8, 8, 8]], rir: nil, today: "2027-01-15").kind == .push)
        let off = thrustAdvice(reps: [[8, 8, 8], [8, 8, 8]], rir: nil, today: "2027-01-22")
        #expect(off.kind == .hold && off.steps == 0 && off.why.contains("14 days off"))
    }
}
