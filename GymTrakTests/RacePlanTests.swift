import Foundation
import Testing
@testable import GymTrak

@Suite struct RacePlanTests {
    let today = "2026-12-23"
    let raceDay = "2027-02-20"
    let oneMonth = "2027-01-23"

    func week() -> ProgramWeek {
        ProgramWeek(id: 1, phase: "", startDate: "2026-12-21", isDeload: false, slots: [
            ProgramSlot(dow: .mon, liftDayId: 1, run: makeRun(.easy, minutes: 30, timing: .afterLift)),
            ProgramSlot(dow: .tue, liftDayId: 2, run: nil),
            ProgramSlot(dow: .wed, liftDayId: nil, run: makeRun(.tempo, minutes: 35, timing: .standalone)),
            ProgramSlot(dow: .thu, liftDayId: 3, run: nil),
            ProgramSlot(dow: .fri, liftDayId: 4, run: nil),
            ProgramSlot(dow: .sat, liftDayId: nil, run: makeRun(.long, minutes: 50, timing: .standalone)),
            ProgramSlot(dow: .sun, liftDayId: nil, run: nil),
        ], updatedAt: 0)
    }

    func days() -> [Day] {
        [Day(id: 1, name: "Upper A", focus: "Push", slug: "upper-a"),
         Day(id: 2, name: "Lower A", focus: "Quad", slug: "lower-a"),
         Day(id: 3, name: "Upper B", focus: "Push", slug: "upper-b"),
         Day(id: 4, name: "Lower B", focus: "Hamstring", slug: "lower-b")]
    }

    func snap() -> Snapshot {
        Snapshot(days: days(), programWeeks: [week()])
    }

    func run(_ date: String, miles: Double, minutes: Double, hr: Double) -> RunActivity {
        RunActivity(id: "demo-\(date)-\(Int(miles * 10))", source: .health, name: "Demo Run",
                    date: date, start: DateKey.date(date), minutes: minutes, miles: miles, avgHR: hr)
    }

    /// About 15 mi/week, long 6 mi, easy ~10:00 /mi. Synthetic only.
    func fitRuns() -> [RunActivity] {
        var out: [RunActivity] = []
        for w in 1...4 {
            let monday = DateKey.addDays("2026-12-21", -7 * w)
            out += [run(monday, miles: 4, minutes: 40, hr: 132),
                    run(DateKey.addDays(monday, 2), miles: 4.2, minutes: 36, hr: 158),
                    run(DateKey.addDays(monday, 5), miles: 6, minutes: 62, hr: 136)]
        }
        return out
    }

    func thinRuns() -> [RunActivity] {
        [run("2026-12-20", miles: 2, minutes: 22, hr: 140)]
    }

    func lowRuns() -> [RunActivity] {
        [run("2026-12-08", miles: 2.5, minutes: 28, hr: 138),
         run("2026-12-12", miles: 3, minutes: 34, hr: 136),
         run("2026-12-19", miles: 3.2, minutes: 36, hr: 137)]
    }

    func highRuns() -> [RunActivity] {
        var out: [RunActivity] = []
        for w in 1...4 {
            let monday = DateKey.addDays("2026-12-21", -7 * w)
            out += [run(monday, miles: 6, minutes: 54, hr: 130),
                    run(DateKey.addDays(monday, 2), miles: 7, minutes: 56, hr: 160),
                    run(DateKey.addDays(monday, 5), miles: 10, minutes: 95, hr: 134)]
        }
        return out
    }

    @Test func generatesEasyLongQualityAndRace() {
        var s = snap()
        s.saveRace(date: raceDay, goalSeconds: nil, runs: fitRuns(), recovery: .init(), today: today)
        let race = s.race!
        #expect(race.runs[raceDay]?.label == .timeTrial)
        let labels = Set(race.runs.values.map(\.label))
        #expect(labels.contains(.easy) || labels.contains(.long))
        #expect(labels.contains(.long))
        #expect(labels.contains(.tempo) || labels.contains(.intervals))
        #expect(race.suggestedGoalSeconds != nil)
        #expect(race.suggestionBasis?.contains("runs") == true)
    }

    func saved(_ runs: [RunActivity]) -> Snapshot {
        var s = snap()
        s.saveRace(date: raceDay, goalSeconds: nil, runs: runs, recovery: .init(), today: today)
        return s
    }

    func miles(_ rx: RunPrescription, easy: Double, hard: Double) -> Double {
        Double(rx.durationMin) / (rx.label.isEasy ? easy : hard)
    }

    @Test func lowFitnessKeepsVolumeCloseToCurrent() {
        let s = saved(lowRuns())
        let fit = RacePlanner.fitness(runs: lowRuns(), today: today)
        #expect(fit.weeklyMiles < 12)
        #expect(s.race?.fitnessNote?.contains("low") == true || s.race?.fitnessNote?.contains("short") == true)
        let longs = s.race!.runs.filter { $0.value.label == .long }.map { Double($0.value.durationMin) }
        #expect(longs.allSatisfy { $0 <= 90 })
    }

    @Test func highFitnessStillCapsLongRuns() {
        let fit = RacePlanner.fitness(runs: highRuns(), today: today)
        #expect(fit.weeklyMiles > 18)
        let s = saved(highRuns())
        let easy = s.race?.baseEasyPace ?? fit.easyPace ?? 11
        let longMiles = s.race!.runs.filter { $0.value.label == .long }.map { Double($0.value.durationMin) / easy }
        #expect(longMiles.allSatisfy { $0 <= RacePlanner.longMilesCap + 0.6 })
    }

    @Test func sparseDataDoesNotInventAGoal() {
        let fit = RacePlanner.fitness(runs: thinRuns(), today: today)
        #expect(!fit.enoughForGoal)
        #expect(RacePlanner.suggestGoal(fit) == nil)
        var s = snap()
        s.saveRace(date: raceDay, goalSeconds: nil, runs: thinRuns(), recovery: .init(), today: today)
        #expect(s.race?.suggestedGoalSeconds == nil)
        #expect(s.race?.fitnessNote != nil)
        #expect(RacePlanner.fitness(runs: [], today: today).enoughForGoal == false)
        #expect(RacePlanner.suggestGoal(RacePlanner.fitness(runs: [], today: today)) == nil)
    }

    @Test func missedRunIsNotPiledOntoLaterDays() {
        var s = snap()
        s.saveRace(date: raceDay, goalSeconds: nil, runs: fitRuns(), recovery: .init(), today: today)
        let before = s.race!.runs.filter { $0.key > "2026-12-28" }.values.map(\.durationMin).reduce(0, +)
        // Wednesday was done; Saturday Dec 26 was planned and skipped. Replan on Sunday.
        var done = fitRuns()
        done.append(run("2026-12-23", miles: 4, minutes: 38, hr: 132))
        s.refreshRace(runs: done, recovery: .init(), today: "2026-12-27")
        #expect(s.race?.lastReason?.contains("Missed") == true)
        let after = s.race!.runs.filter { $0.key > "2026-12-28" }.values.map(\.durationMin).reduce(0, +)
        #expect(after <= before + 15)
    }

    @Test func hotRunSoftensTheNextHardDay() {
        var s = snap()
        s.saveRace(date: raceDay, goalSeconds: nil, runs: fitRuns(), recovery: .init(), today: today)
        var hot = fitRuns()
        hot.append(run("2026-12-23", miles: 4, minutes: 38, hr: 156))
        // Saturday long is planned easy; 168 bpm is well above the easy zone.
        hot.insert(run("2026-12-26", miles: 6, minutes: 58, hr: 168), at: 0)
        s.refreshRace(runs: hot, recovery: .init(), today: "2026-12-27")
        #expect(s.race?.lastReason?.contains("hot") == true)
        // Next Wednesday would have been quality work; it stays easy instead.
        #expect(s.race!.runs["2026-12-30"]?.label.isEasy == true)
    }

    @Test func taperCutsVolumeAndEndsWithTheRace() {
        var s = snap()
        s.saveRace(date: raceDay, goalSeconds: 6300, runs: fitRuns(), recovery: .init(), today: today)
        let taperStart = DateKey.addDays(raceDay, -RacePlanner.taperDays)
        let taper = s.race!.runs.filter { $0.key >= taperStart && $0.key < raceDay }
        #expect(!taper.isEmpty)
        #expect(taper.values.allSatisfy { $0.label.isEasy || $0.label == .long })
        #expect(s.race!.runs[raceDay]?.label == .timeTrial)
        let peakLong = s.race!.runs.filter { $0.value.label == .long && $0.key < taperStart }.values.map(\.durationMin).max() ?? 0
        let taperLong = s.race!.runs.filter { $0.value.label == .long && $0.key >= taperStart }.values.map(\.durationMin).max() ?? 0
        #expect(taperLong < peakLong || peakLong == 0)
    }

    @Test func changingRaceDateRebuildsThePlan() {
        var s = snap()
        s.saveRace(date: raceDay, goalSeconds: nil, runs: fitRuns(), recovery: .init(), today: today)
        s.saveRace(date: "2027-01-30", goalSeconds: 6000, runs: fitRuns(), recovery: .init(), today: today)
        #expect(s.race?.date == "2027-01-30")
        #expect(s.race?.goalSeconds == 6000)
        #expect(s.race?.runs["2027-01-30"]?.label == .timeTrial)
        #expect(s.race?.runs[raceDay]?.label != .timeTrial)
    }

    @Test func removingRaceRestoresTheWeeklySchedule() {
        var s = snap()
        let before = s.scheduleTemplate
        s.saveRace(date: raceDay, goalSeconds: nil, runs: fitRuns(), recovery: .init(), today: today)
        #expect(s.programWeeks == [week()] || s.scheduleTemplate?.slots.map(\.run) == before?.slots.map(\.run))
        s.clearRace()
        #expect(s.race == nil)
        let sat = s.scheduleWeek(DateKey.date("2026-12-26"))?.slot(.sat)?.run
        #expect(sat?.label == .long && sat?.durationMin == 50)
        #expect(s.plannedRun(on: "2026-12-26", today: today)?.durationMin == 50)
    }

    @Test func oldBackupWithoutRaceStillLoads() throws {
        let json = """
        {"days":[],"exercises":[],"sessions":[],"sets":[],"schema":2}
        """
        let snap = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
        #expect(snap.race == nil)
        #expect(snap.days.isEmpty)
    }

    @Test func weeklyMilesDoNotJumpMoreThanTheCap() {
        assertWeeklyCap(fitRuns())
    }

    func assertWeeklyCap(_ runs: [RunActivity], raceDate: String? = nil) {
        let raceDate = raceDate ?? raceDay
        var s = snap()
        s.saveRace(date: raceDate, goalSeconds: nil, runs: runs, recovery: .init(), today: today)
        let race = s.race!
        let easy = race.baseEasyPace ?? 11
        let hard = RacePlanner.fitness(runs: runs, today: today).hardPace ?? max(6.5, easy - 1.4)
        let startMonday = DateKey.mondayKey(DateKey.date(today))
        var monday = DateKey.addDays(startMonday, 7)
        var previous = max(RacePlanner.weekMiles(race.runs, monday: startMonday, raceDate: raceDate, easyPace: easy, hardPace: hard),
                           race.baseWeeklyMiles ?? 0)
        var beforeCutback = previous
        var lastWasCutback = false
        while monday < raceDate {
            let weekIndex = RacePlanner.dayCount(from: startMonday, to: monday) / 7
            let cutback = (weekIndex + 1) % 4 == 0 && DateKey.addDays(monday, 6) < DateKey.addDays(raceDate, -RacePlanner.taperDays)
            let total = RacePlanner.weekMiles(race.runs, monday: monday, raceDate: raceDate, easyPace: easy, hardPace: hard)
            let taper = DateKey.addDays(monday, 6) >= DateKey.addDays(raceDate, -RacePlanner.taperDays)
            if !taper && total > 0 {
                if cutback {
                    #expect(total < previous)
                    beforeCutback = previous
                    lastWasCutback = true
                } else if lastWasCutback {
                    // The week back may return to the pre-cutback level plus the normal 10% step.
                    #expect(total <= beforeCutback * (1 + RacePlanner.weeklyIncreaseCap) + 0.2)
                    lastWasCutback = false
                } else {
                    #expect(total <= previous * (1 + RacePlanner.weeklyIncreaseCap) + 0.2)
                }
            }
            if total > 0 { previous = total }
            monday = DateKey.addDays(monday, 7)
        }
    }

    @Test func longRunsGrowForTheDemoRunnerAndAFitterRunner() {
        for runs in [fitRuns(), highRuns()] {
            let s = saved(runs)
            let easy = s.race?.baseEasyPace ?? 11
            let longs = s.race!.runs.filter { $0.key < DateKey.addDays(raceDay, -RacePlanner.taperDays) && $0.value.label == .long }
                .sorted { $0.key < $1.key }
                .map { Double($0.value.durationMin) / easy }
            #expect(longs.count >= 2)
            #expect(longs.last! > longs.first! + 0.4)
            let gain = RacePlanner.longGainCap(daysLeft: RacePlanner.dayCount(from: today, to: raceDay))
            #expect(longs.allSatisfy { $0 <= (s.race?.baseLongestMiles ?? 6) + gain + 0.6 })
        }
    }

    @Test func dayByDayRefreshKeepsLongRunGrowth() {
        var s = saved(fitRuns())
        var runs = fitRuns()
        var day = today
        while day <= raceDay {
            if let planned = s.race?.runs[day] {
                let pace = planned.label.isEasy ? (s.race?.baseEasyPace ?? 10) : 8.5
                runs.append(run(day, miles: Double(planned.durationMin) / pace, minutes: Double(planned.durationMin), hr: planned.label.isEasy ? 132 : 160))
            }
            day = DateKey.addDays(day, 1)
            if day <= raceDay { s.refreshRace(runs: runs, recovery: .init(), today: day) }
        }
        let easy = s.race?.baseEasyPace ?? 11
        let buildLongs = ["2026-12-26", "2027-01-02", "2027-01-09"].compactMap { key -> Double? in
            guard let rx = s.race?.runs[key], rx.label == .long else { return nil }
            return Double(rx.durationMin) / easy
        }
        #expect(buildLongs.count == 3)
        #expect(buildLongs[1] > buildLongs[0] + 0.3)
        #expect(buildLongs[2] > buildLongs[1] + 0.3)
    }

    @Test func weeklyTotalsStayCappedForLowMediumAndHighMileage() {
        assertWeeklyCap(lowRuns())
        assertWeeklyCap(fitRuns())
        assertWeeklyCap(highRuns())
    }

    @Test func repeatRefreshChangesNothing() {
        var s = saved(fitRuns())
        let before = s.race
        s.refreshRace(runs: fitRuns(), recovery: .init(), today: today)
        s.refreshRace(runs: fitRuns(), recovery: .init(), today: today)
        #expect(s.race?.runs == before?.runs)
        #expect(s.race?.baseWeeklyMiles == before?.baseWeeklyMiles)
        #expect(s.race?.baseLongestMiles == before?.baseLongestMiles)
    }

    @Test func easierQualityRunStepsUpTheNextOne() {
        var s = saved(fitRuns())
        // Complete the opening days as planned, then log an easy quality session.
        var runs = fitRuns()
        runs.append(run("2026-12-23", miles: 4, minutes: 40, hr: 132))
        runs.append(run("2026-12-26", miles: 6, minutes: 60, hr: 134))
        s.refreshRace(runs: runs, recovery: .init(), today: "2026-12-27")
        let qualityDay = s.race!.runs.keys.sorted().first { $0 >= "2026-12-27" && s.race!.runs[$0]?.label.isEasy == false && $0 < raceDay }
        #expect(qualityDay != nil)
        let before = s.race!.runs[qualityDay!]!.durationMin
        runs.append(run(qualityDay!, miles: 5, minutes: 38, hr: 130))
        let nextDay = DateKey.addDays(qualityDay!, 1)
        s.refreshRace(runs: runs, recovery: .init(), today: nextDay)
        #expect(s.race?.lastReason?.contains("steps up") == true)
        let later = s.race!.runs.keys.sorted().first { $0 >= nextDay && s.race!.runs[$0]?.label.isEasy == false && $0 < raceDay }
        if let later { #expect(s.race!.runs[later]!.durationMin >= before) }
        #expect((s.race?.qualityBumpMin ?? 0) >= 5)
    }

    @Test func missedRunMessageClears() {
        var s = saved(fitRuns())
        var runs = fitRuns()
        runs.append(run("2026-12-23", miles: 4, minutes: 40, hr: 132))
        s.refreshRace(runs: runs, recovery: .init(), today: "2026-12-27")
        #expect(s.race?.lastReason?.contains("Missed") == true)
        // Saturday stays missed, but by the next weekend the note should not stick.
        runs.append(run("2026-12-26", miles: 6, minutes: 60, hr: 134))
        runs.append(run("2026-12-28", miles: 4, minutes: 40, hr: 132))
        runs.append(run("2026-12-30", miles: 4, minutes: 40, hr: 132))
        runs.append(run("2027-01-02", miles: 6, minutes: 60, hr: 134))
        s.refreshRace(runs: runs, recovery: .init(), today: "2027-01-03")
        #expect(s.race?.lastReason?.contains("Missed") != true)
    }

    @Test func oldRaceWithoutBaselineStillLoads() throws {
        let json = """
        {"days":[],"exercises":[],"sessions":[],"sets":[],"schema":2,"race":{"date":"2027-01-23","startedOn":"2026-12-23","runs":{},"goalOutOfReach":false}}
        """
        let snap = try JSONDecoder().decode(Snapshot.self, from: Data(json.utf8))
        #expect(snap.race?.date == "2027-01-23")
        #expect(snap.race?.baseWeeklyMiles == nil)
    }

    @Test func poorRecoveryIsDetectedFromShortSleep() {
        var recovery = RecoverySignals()
        recovery.sleepMinutes = [today: 300]
        #expect(RacePlanner.recoveryPoor(recovery, today: today))
        #expect(!RacePlanner.recoveryPoor(.init(), today: today))
    }

    @Test func unreachableGoalIsFlagged() {
        let fit = RacePlanner.fitness(runs: lowRuns(), today: today)
        let warning = RacePlanner.reachability(goalSeconds: 70 * 60, fitness: fit, daysLeft: 31)
        #expect(warning != nil)
        let twoMonth = RacePlanner.reachability(goalSeconds: nil, fitness: fit, daysLeft: 59)
        #expect(twoMonth?.contains("weeks") == true)
    }

    @Test func defaultDateIsTheSaturdayNearestTwoMonthsOut() {
        #expect(RacePlanner.defaultDate(today: "2026-12-23") == "2027-02-20")
        #expect(DateKey.dow(DateKey.date(RacePlanner.defaultDate(today: today))) == .sat)
    }

    @Test func twoMonthDemoPlanPeaksThenTapers() {
        let s = saved(fitRuns())
        let easy = s.race?.baseEasyPace ?? 11
        let longs = s.race!.runs.filter { $0.value.label == .long }.sorted { $0.key < $1.key }
        let peak = longs.filter { $0.key < DateKey.addDays(raceDay, -RacePlanner.taperDays) }
            .map { Double($0.value.durationMin) / easy }.max() ?? 0
        #expect(peak >= 9.5 && peak <= 11.6)
        let peakDate = longs.first { abs(Double($0.value.durationMin) / easy - peak) < 0.6 }?.key
        #expect(peakDate != nil && peakDate! <= DateKey.addDays(raceDay, -10))
        // A cutback week drops both the long run and the weekly total.
        let startMonday = DateKey.mondayKey(DateKey.date(today))
        var sawCutback = false
        var monday = DateKey.addDays(startMonday, 7)
        let hard = RacePlanner.fitness(runs: fitRuns(), today: today).hardPace ?? 9
        while monday < DateKey.addDays(raceDay, -RacePlanner.taperDays) {
            let weekIndex = RacePlanner.dayCount(from: startMonday, to: monday) / 7
            if (weekIndex + 1) % 4 == 0 {
                let prev = RacePlanner.weekMiles(s.race!.runs, monday: DateKey.addDays(monday, -7), raceDate: raceDay, easyPace: easy, hardPace: hard)
                let now = RacePlanner.weekMiles(s.race!.runs, monday: monday, raceDate: raceDay, easyPace: easy, hardPace: hard)
                #expect(now < prev)
                sawCutback = true
            }
            monday = DateKey.addDays(monday, 7)
        }
        #expect(sawCutback)
        let easyRuns = s.race!.runs.filter { $0.value.label == .easy }.map(\.value.durationMin)
        #expect(easyRuns.allSatisfy { $0 >= 20 && $0 <= 70 })
        let quality = s.race!.runs.filter { !$0.value.label.isEasy && $0.key != raceDay }.map(\.value.durationMin)
        #expect(quality.allSatisfy { $0 >= 20 && $0 <= 60 })
    }

    @Test func lowAndFitRunnersStayInsideTheWeeklyCap() {
        assertWeeklyCap(lowRuns())
        assertWeeklyCap(highRuns())
    }

    @Test func missedLongRunDoesNotJumpTheNextOne() {
        var s = saved(fitRuns())
        var runs = fitRuns()
        // Complete week 1 except the Jan 2 long run.
        for day in ["2026-12-23", "2026-12-28", "2026-12-30"] {
            if let rx = s.race?.runs[day] {
                runs.append(run(day, miles: rx.label == .long ? 6 : 4, minutes: Double(rx.durationMin), hr: 134))
            }
        }
        if let sat = s.race?.runs["2026-12-26"] {
            runs.append(run("2026-12-26", miles: 6, minutes: Double(sat.durationMin), hr: 134))
        }
        s.refreshRace(runs: runs, recovery: .init(), today: "2027-01-03")
        #expect(s.race?.lastReason?.contains("long run") == true)
        let easy = s.race?.baseEasyPace ?? 11
        let next = s.race!.runs.keys.sorted().first { $0 >= "2027-01-03" && s.race!.runs[$0]?.label == .long && $0 < raceDay }
        #expect(next != nil)
        let nextMiles = Double(s.race!.runs[next!]!.durationMin) / easy
        #expect(nextMiles <= 6 + RacePlanner.longIncreaseCap + 0.6)
    }

    @Test func missedWeekGrowsFromWhatWasRun() {
        var s = saved(fitRuns())
        var runs = fitRuns()
        if let wed = s.race?.runs["2026-12-23"] {
            runs.append(run("2026-12-23", miles: 3.5, minutes: Double(wed.durationMin), hr: 132))
        }
        if let sat = s.race?.runs["2026-12-26"] {
            runs.append(run("2026-12-26", miles: 6, minutes: Double(sat.durationMin), hr: 134))
        }
        // Following week is skipped entirely. Refresh on the Monday after.
        s.refreshRace(runs: runs, recovery: .init(), today: "2027-01-04")
        let easy = s.race?.baseEasyPace ?? 11
        let nextLong = s.race!.runs.keys.sorted().first { $0 >= "2027-01-04" && s.race!.runs[$0]?.label == .long }
        #expect(nextLong != nil)
        let minutes = s.race!.runs[nextLong!]!.durationMin
        #expect(minutes >= 50 && minutes <= 65)
        let hard = RacePlanner.fitness(runs: fitRuns(), today: today).hardPace ?? 9
        let next = RacePlanner.weekMiles(s.race!.runs, monday: "2027-01-04", raceDate: raceDay, easyPace: easy, hardPace: hard)
        #expect(next >= 8)
        #expect(next <= (s.race?.baseWeeklyMiles ?? 14) * 1.05)
    }

    @Test func longRunADayLateStillCounts() {
        var s = saved(fitRuns())
        var runs = fitRuns()
        for day in ["2026-12-23", "2026-12-26"] {
            if let rx = s.race?.runs[day] {
                let when = day == "2026-12-26" ? "2026-12-27" : day
                runs.append(run(when, miles: day == "2026-12-26" ? 6.2 : 3.8, minutes: Double(rx.durationMin), hr: 134))
            }
        }
        s.refreshRace(runs: runs, recovery: .init(), today: "2026-12-28")
        #expect(s.race?.lastReason?.contains("Missed") != true)
        let easy = s.race?.baseEasyPace ?? 11
        let next = s.race!.runs["2027-01-02"]
        #expect(next?.label == .long)
        #expect(Double(next!.durationMin) / easy > 6.3)
    }

    @Test func fastRunnerNormalQualityDoesNotStepUp() {
        var fast: [RunActivity] = []
        for w in 1...4 {
            let monday = DateKey.addDays("2026-12-21", -7 * w)
            fast += [run(monday, miles: 5, minutes: 35, hr: 132),
                     run(DateKey.addDays(monday, 2), miles: 5, minutes: 32, hr: 160),
                     run(DateKey.addDays(monday, 5), miles: 8, minutes: 58, hr: 136)]
        }
        var s = saved(fast)
        var runs = fast
        runs.append(run("2026-12-23", miles: 4, minutes: 28, hr: 132))
        runs.append(run("2026-12-26", miles: 8, minutes: 56, hr: 134))
        s.refreshRace(runs: runs, recovery: .init(), today: "2026-12-27")
        let qualityDay = s.race!.runs.keys.sorted().first { $0 >= "2026-12-27" && s.race!.runs[$0]?.label.isEasy == false && $0 < raceDay }
        #expect(qualityDay != nil)
        // Normal effort for this runner: about 6:30 /mi, heart rate inside the quality zone.
        runs.append(run(qualityDay!, miles: 5, minutes: 32.5, hr: 162))
        s.refreshRace(runs: runs, recovery: .init(), today: DateKey.addDays(qualityDay!, 1))
        #expect(s.race?.lastReason?.contains("steps up") != true)
        #expect((s.race?.qualityBumpMin ?? 0) == 0)
    }

    struct Replay {
        var longs: [(String, Int)]
        var weeks: [(String, Double)]
        var prescriptions: [String: RunPrescription]
        var runs: [RunActivity]
        var race: RaceGoal
    }

    /// Refresh every day, completing the prescription unless that date is skipped.
    /// `halfLong` logs half the planned long-run miles. `missedWeeks` skips those Monday weeks.
    func replay(missedLongs: Set<String> = [], halfLong: String? = nil, missedWeeks: Set<String> = []) -> Replay {
        let history = DemoRuns.halfPrep(today: today)
        var s = snap()
        s.saveRace(date: raceDay, goalSeconds: nil, runs: history, recovery: .init(), today: today)
        var runs = history
        var longs: [(String, Int)] = []
        var weeks: [(String, Double)] = []
        var prescriptions: [String: RunPrescription] = [:]
        var seenWeeks: Set<String> = []
        var day = today
        while day <= raceDay {
            if day != today { s.refreshRace(runs: runs, recovery: .init(), today: day) }
            let race = s.race!
            let easy = race.baseEasyPace ?? 11
            let hard = RacePlanner.fitness(runs: history, today: today).hardPace ?? max(6.5, easy - 1.4)
            let monday = DateKey.mondayKey(DateKey.date(day))
            if !seenWeeks.contains(monday) {
                seenWeeks.insert(monday)
                weeks.append((monday, RacePlanner.weekMiles(race.runs, monday: monday, raceDate: raceDay, easyPace: easy, hardPace: hard)))
            }
            if let rx = race.runs[day] { prescriptions[day] = rx }
            if let rx = race.runs[day], rx.label == .long {
                longs.append((day, rx.durationMin))
            }
            let inMissedWeek = missedWeeks.contains(monday)
            if !inMissedWeek, day != raceDay, let rx = race.runs[day], !missedLongs.contains(day) {
                let pace = rx.label.isEasy ? easy : hard
                var miles = Double(rx.durationMin) / pace
                if halfLong == day { miles *= 0.5 }
                runs.append(run(day, miles: miles, minutes: miles * pace, hr: rx.label.isEasy ? 134 : 160))
            }
            day = DateKey.addDays(day, 1)
        }
        return Replay(longs: longs, weeks: weeks, prescriptions: prescriptions, runs: runs, race: s.race!)
    }

    func assertRaceWeekStepsDown(_ replay: Replay) {
        let firstTaper = replay.weeks.first { $0.0 == "2027-02-08" }?.1 ?? 0
        let raceWeek = replay.weeks.first { $0.0 == "2027-02-15" }?.1 ?? 999
        #expect(firstTaper > 0)
        #expect(raceWeek <= firstTaper * 0.75 + 0.15)
    }

    func assertLongRunsStayWithinCompleted(_ replay: Replay, missedLongs: Set<String>, halfLong: String? = nil) {
        let easy = replay.race.baseEasyPace ?? 11
        let taperStart = DateKey.addDays(raceDay, -RacePlanner.taperDays)
        let historyLongest = DemoRuns.halfPrep(today: today).map(\.miles).max() ?? 6
        var missedStreak = 0
        var preCutback = historyLongest
        var previousLongWasCutback = false
        for (date, minutes) in replay.longs where date < taperStart {
            let miles = Double(minutes) / easy
            let completedBefore = replay.runs.filter { $0.date < date && $0.miles > 0.4 }
            let sinceStartOrHistory = max(historyLongest, completedBefore.filter { $0.date >= DateKey.addDays(today, -28) }.map(\.miles).max() ?? 0)
            let recent = completedBefore.filter { $0.date >= DateKey.addDays(date, -21) }.map(\.miles).max() ?? historyLongest
            let ceiling: Double
            if missedStreak >= 2 {
                ceiling = recent
            } else if previousLongWasCutback {
                ceiling = preCutback
            } else {
                ceiling = sinceStartOrHistory
            }
            #expect(miles <= ceiling + RacePlanner.longIncreaseCap + 0.65)
            let missed = missedLongs.contains(date) || halfLong == date
            if missed {
                missedStreak += 1
                previousLongWasCutback = false
            } else {
                let cutback = minutes <= Int((preCutback * 0.85) * easy) && date > today
                if cutback {
                    previousLongWasCutback = true
                } else {
                    preCutback = max(preCutback, miles)
                    previousLongWasCutback = false
                }
                missedStreak = 0
            }
        }
    }

    /// Compare each week's prescription, taken at the start of that week, with the last properly completed build week.
    func assertReplayWeeklyCap(_ replay: Replay, missedWeeks: Set<String> = []) {
        let startMonday = DateKey.mondayKey(DateKey.date(today))
        var lastCompleted = max(replay.weeks.first?.1 ?? 0, replay.race.baseWeeklyMiles ?? 0)
        var beforeCutback = lastCompleted
        var lastCutback = false
        for (monday, total) in replay.weeks where monday > startMonday && monday < raceDay {
            let weekIndex = RacePlanner.dayCount(from: startMonday, to: monday) / 7
            let taper = DateKey.addDays(monday, 6) >= DateKey.addDays(raceDay, -RacePlanner.taperDays)
            let cutback = (weekIndex + 1) % 4 == 0 && !taper
            if taper || total <= 0 { continue }
            if missedWeeks.contains(monday) { continue }
            if cutback {
                #expect(total < lastCompleted + 0.2)
                beforeCutback = lastCompleted
                lastCutback = true
            } else if lastCutback {
                #expect(total <= beforeCutback * (1 + RacePlanner.weeklyIncreaseCap) + 0.6)
                lastCutback = false
                lastCompleted = total
            } else {
                #expect(total <= lastCompleted * (1 + RacePlanner.weeklyIncreaseCap) + 0.6)
                lastCompleted = total
            }
        }
    }

    func longMinutes(_ replay: Replay, _ date: String) -> Int {
        replay.longs.first { $0.0 == date }?.1 ?? -1
    }

    @Test func dayByDayNoMissesKeepsTheBuild() {
        let result = replay()
        #expect(Array(result.longs.map(\.1).prefix(7)) == [60, 70, 80, 60, 90, 100, 110])
        #expect((result.longs.last?.1 ?? 999) < 110)
        assertLongRunsStayWithinCompleted(result, missedLongs: [])
        assertReplayWeeklyCap(result)
        assertRaceWeekStepsDown(result)
    }

    @Test func dayByDayMissedJanuary2DoesNotSnapBack() {
        let missed: Set<String> = ["2027-01-02"]
        let result = replay(missedLongs: missed)
        #expect(result.longs.map(\.1).prefix(7).elementsEqual([60, 70, 70, 55, 80, 90, 100]))
        #expect(longMinutes(result, "2027-01-23") >= 75 && longMinutes(result, "2027-01-23") <= 85)
        #expect(longMinutes(result, "2027-02-06") >= 95 && longMinutes(result, "2027-02-06") <= 105)
        assertLongRunsStayWithinCompleted(result, missedLongs: missed)
        assertReplayWeeklyCap(result)
        assertRaceWeekStepsDown(result)
    }

    @Test func dayByDayTwoMissedLongsRestartFromRecentRunning() {
        let missed: Set<String> = ["2027-01-02", "2027-01-09"]
        let result = replay(missedLongs: missed)
        #expect(result.longs.map(\.1).prefix(7).elementsEqual([60, 70, 70, 45, 70, 80, 90]))
        #expect(longMinutes(result, "2027-01-23") >= 65 && longMinutes(result, "2027-01-23") <= 75)
        #expect(longMinutes(result, "2027-02-06") >= 85 && longMinutes(result, "2027-02-06") <= 95)
        assertLongRunsStayWithinCompleted(result, missedLongs: missed)
        assertReplayWeeklyCap(result)
        assertRaceWeekStepsDown(result)
    }

    @Test func dayByDayMissedJanuary16And23DoesNotJump() {
        let missed: Set<String> = ["2027-01-16", "2027-01-23"]
        let result = replay(missedLongs: missed)
        #expect(result.longs.map(\.1).prefix(7).elementsEqual([60, 70, 80, 60, 90, 90, 100]))
        #expect(longMinutes(result, "2027-01-30") >= 85 && longMinutes(result, "2027-01-30") <= 95)
        #expect(longMinutes(result, "2027-02-06") >= 95 && longMinutes(result, "2027-02-06") <= 105)
        assertLongRunsStayWithinCompleted(result, missedLongs: missed)
        assertReplayWeeklyCap(result)
        assertRaceWeekStepsDown(result)
    }

    @Test func dayByDayMissedWeekResumesFromTheLastCompletedWeek() {
        let missedWeeks: Set<String> = ["2026-12-28"]
        let result = replay(missedWeeks: missedWeeks)
        #expect(longMinutes(result, "2027-01-09") >= 55 && longMinutes(result, "2027-01-09") <= 65)
        #expect(longMinutes(result, "2027-01-16") >= 40 && longMinutes(result, "2027-01-16") <= 50)
        #expect(longMinutes(result, "2027-01-23") >= 60 && longMinutes(result, "2027-01-23") <= 75)
        #expect(longMinutes(result, "2027-02-06") >= 80)
        let jan4 = result.weeks.first { $0.0 == "2027-01-04" }?.1 ?? 0
        #expect(jan4 >= 8)
        assertLongRunsStayWithinCompleted(result, missedLongs: ["2027-01-02"])
        assertReplayWeeklyCap(result, missedWeeks: missedWeeks)
        assertRaceWeekStepsDown(result)
    }

    @Test func dayByDayHalfLongRunHoldsTheNextOne() {
        let result = replay(halfLong: "2027-01-02")
        let missed = replay(missedLongs: ["2027-01-02"])
        #expect(longMinutes(result, "2027-01-09") >= 65 && longMinutes(result, "2027-01-09") <= 75)
        #expect(longMinutes(result, "2027-02-06") >= 95)
        for (date, minutes) in result.longs where date > "2027-01-02" {
            #expect(minutes >= longMinutes(missed, date))
        }
        assertLongRunsStayWithinCompleted(result, missedLongs: [], halfLong: "2027-01-02")
        assertReplayWeeklyCap(result)
        assertRaceWeekStepsDown(result)
    }

    @Test func dayByDayTwoMissedWeeksResumeLower() {
        let missedWeeks: Set<String> = ["2026-12-28", "2027-01-04"]
        let result = replay(missedWeeks: missedWeeks)
        let one = replay(missedWeeks: ["2026-12-28"])
        #expect(longMinutes(result, "2027-01-23") <= longMinutes(one, "2027-01-23"))
        #expect(longMinutes(result, "2027-02-06") >= 55)
        let jan18 = result.weeks.first { $0.0 == "2027-01-18" }?.1 ?? 0
        let oneWeek = one.weeks.first { $0.0 == "2027-01-18" }?.1 ?? 99
        #expect(jan18 <= oneWeek + 0.4)
        #expect(jan18 >= 8)
        assertLongRunsStayWithinCompleted(result, missedLongs: ["2027-01-02", "2027-01-09"])
        assertReplayWeeklyCap(result, missedWeeks: missedWeeks)
        assertRaceWeekStepsDown(result)
    }

    @Test func dayByDayMissedCutbackWeekDoesNotCollapseTheBuild() {
        let missedWeeks: Set<String> = ["2027-01-11"]
        let result = replay(missedWeeks: missedWeeks)
        #expect(longMinutes(result, "2027-01-23") >= 70 && longMinutes(result, "2027-01-23") <= 85)
        #expect(longMinutes(result, "2027-02-06") >= 90)
        assertLongRunsStayWithinCompleted(result, missedLongs: ["2027-01-16"])
        assertReplayWeeklyCap(result, missedWeeks: missedWeeks)
        assertRaceWeekStepsDown(result)
    }

    @Test func completedPlanDoesNotDriftFromTheOpeningPlan() {
        let history = DemoRuns.halfPrep(today: today)
        var opening = snap()
        opening.saveRace(date: raceDay, goalSeconds: nil, runs: history, recovery: .init(), today: today)
        let planned = opening.race!.runs
        let result = replay()
        for (date, rx) in planned where date >= today && date < raceDay {
            let later = result.prescriptions[date]
            #expect(later?.label == rx.label)
            #expect(abs((later?.durationMin ?? 999) - rx.durationMin) <= 5)
        }
    }

    @Test func missedFirstTaperWeekDoesNotRaiseRaceWeek() {
        let full = replay()
        let missed = replay(missedWeeks: ["2027-02-08"])
        let fullRaceWeek = full.weeks.first { $0.0 == "2027-02-15" }?.1 ?? 0
        let missedRaceWeek = missed.weeks.first { $0.0 == "2027-02-15" }?.1 ?? 999
        #expect(missedRaceWeek <= fullRaceWeek + 0.15)
        assertRaceWeekStepsDown(missed)
    }

    @Test func runningMoreNeverShrinksTheLaterPlan() {
        let skipped = replay(missedLongs: ["2027-01-02"])
        let half = replay(halfLong: "2027-01-02")
        let full = replay()
        for date in skipped.longs.map(\.0) where date > "2027-01-02" {
            #expect(longMinutes(half, date) >= longMinutes(skipped, date))
            #expect(longMinutes(full, date) >= longMinutes(half, date))
        }
    }

    @Test func handPickedOneMonthRaceStillBuilds() {
        var s = snap()
        s.saveRace(date: oneMonth, goalSeconds: nil, runs: fitRuns(), recovery: .init(), today: today)
        #expect(s.race?.date == oneMonth)
        #expect(s.race?.runs[oneMonth]?.label == .timeTrial)
        let easy = s.race?.baseEasyPace ?? 11
        let longs = s.race!.runs.filter { $0.value.label == .long && $0.key < DateKey.addDays(oneMonth, -RacePlanner.taperDays) }
            .sorted { $0.key < $1.key }
            .map { Double($0.value.durationMin) / easy }
        #expect(longs.count >= 2)
        #expect(longs.last! > longs.first! + 0.3)
        assertWeeklyCap(fitRuns(), raceDate: oneMonth)
    }
}
