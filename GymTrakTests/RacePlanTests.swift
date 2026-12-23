import Foundation
import Testing
@testable import GymTrak

@Suite struct RacePlanTests {
    let today = "2026-12-23"
    let raceDay = "2027-01-23"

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

    @Test func lowFitnessKeepsVolumeCloseToCurrent() {
        let fit = RacePlanner.fitness(runs: lowRuns(), today: today)
        let plan = RacePlanner.generate(today: today, raceDate: raceDay, goalSeconds: nil,
                                        fitness: fit, template: week(), days: days())
        let firstWeek = plan.filter { $0.key >= today && $0.key <= "2026-12-27" }
        let minutes = firstWeek.values.map(\.durationMin).reduce(0, +)
        #expect(fit.weeklyMiles < 12)
        #expect(minutes < 180)
        let longs = plan.filter { $0.value.label == .long }.map { Double($0.value.durationMin) }
        #expect(longs.allSatisfy { $0 <= 90 })
    }

    @Test func highFitnessStillCapsLongRuns() {
        let fit = RacePlanner.fitness(runs: highRuns(), today: today)
        #expect(fit.weeklyMiles > 18)
        let plan = RacePlanner.generate(today: today, raceDate: raceDay, goalSeconds: nil,
                                        fitness: fit, template: week(), days: days())
        let longMiles = plan.filter { $0.value.label == .long }.map { rx in
            Double(rx.value.durationMin) / (fit.easyPace ?? 11)
        }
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
        done.append(run("2026-12-23", miles: 4, minutes: 38, hr: 150))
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
        let peak = s.race!.runs.filter { $0.key >= "2026-12-28" && $0.key <= "2027-01-03" }.values.map(\.durationMin).reduce(0, +)
        let taperMin = taper.values.map(\.durationMin).reduce(0, +)
        #expect(taperMin < peak || peak == 0)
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
        let fit = RacePlanner.fitness(runs: fitRuns(), today: today)
        let plan = RacePlanner.generate(today: today, raceDate: raceDay, goalSeconds: nil,
                                        fitness: fit, template: week(), days: days())
        func miles(_ start: String) -> Double {
            let end = DateKey.addDays(start, 6)
            return plan.filter { $0.key >= start && $0.key <= end }.values
                .map { Double($0.durationMin) / (fit.easyPace ?? 11) }.reduce(0, +)
        }
        let w1 = miles("2026-12-28")
        let w2 = miles("2027-01-04")
        if w1 > 0 { #expect(w2 <= w1 * (1 + RacePlanner.weeklyIncreaseCap) + 1.5) }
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
    }
}
