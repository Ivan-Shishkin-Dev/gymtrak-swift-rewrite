import Foundation
import Testing
@testable import GymTrak

/// The Dec 2026 plan update and the Zone 2 run plan. Fixture names and loads are made up to match the
/// shape of real data; no real logs live here.
@Suite struct PlanUpdateTests {
    static func ex(_ id: String, _ day: Int, _ order: Int, _ name: String, _ type: LoadType, _ rows: [(String, String)],
                   warmup: Bool? = nil) -> Exercise {
        let r = rows.map { SetRow(weight: $0.0, reps: "× \($0.1)") }
        return Exercise(id: id, dayId: day, order: order, name: name, sets: r.count, weight: r[0].weight, reps: r[0].reps,
                        setRows: r, loadType: type, warmup: warmup, updatedAt: 100)
    }

    static func oldWeek() -> ProgramWeek {
        ProgramWeek(id: 8, phase: "build-2", startDate: "2026-11-30", isDeload: true, slots: [
            ProgramSlot(dow: .mon, liftDayId: 7, run: makeRun(.easy, minutes: 20, timing: .afterLift)),
            ProgramSlot(dow: .tue, liftDayId: 8, run: nil),
            ProgramSlot(dow: .wed, liftDayId: nil, run: makeRun(.tempo, minutes: 25, timing: .standalone)),
            ProgramSlot(dow: .thu, liftDayId: 9, run: nil),
            ProgramSlot(dow: .fri, liftDayId: 10, run: nil),
            ProgramSlot(dow: .sat, liftDayId: nil, run: makeRun(.timeTrial, minutes: 45, timing: .standalone)),
            ProgramSlot(dow: .sun, liftDayId: nil, run: nil),
        ], updatedAt: 1)
    }

    /// Data as it stood before the update: four days, old lower days, an old run block and a race.
    static func before() -> Snapshot {
        var s = Snapshot(days: [
            Day(id: 7, order: 7, name: "Upper A", focus: "Push / pull", slug: "upper-a"),
            Day(id: 8, order: 8, name: "Lower A", focus: "Quad", slug: "lower-a"),
            Day(id: 9, order: 9, name: "Upper B", focus: "Push / pull", slug: "upper-b"),
            Day(id: 10, order: 10, name: "Lower B", focus: "Hamstring", slug: "lower-b"),
        ], programWeeks: [oldWeek()], schema: 2)
        s.exercises = [
            ex("ua-press", 7, 1, "Plate Loaded Machine Press", .plates, [("2 pl + 20", "6"), ("2 pl + 10", "6")], warmup: true),
            ex("ua-tbar", 7, 2, "Plate Loaded T-Bar", .plates, [("4 pl + 10", "6"), ("4 pl", "6")]),
            ex("ua-pec", 7, 3, "Machine Single-Arm Pec Dec", .machine, [("100 lb", "6"), ("100 lb", "6")]),
            ex("ua-pull", 7, 4, "Machine Lat Pulldown", .machine, [("225 lb", "6"), ("210 lb", "6")]),
            ex("ua-lat", 7, 5, "Machine Lateral Raise", .machine, [("50 lb", "8"), ("45 lb", "8")]),
            ex("la-smith", 8, 2, "Smith Shoulder", .weight, [("150 lb", "6"), ("140 lb", "6")], warmup: true),
            ex("la-curl", 8, 3, "Machine Preacher Curl", .machine, [("45 lb", "8"), ("45 lb", "8")]),
            ex("la-tri", 8, 4, "Single-Arm Rope Tricep", .weight, [("50 lb", "8"), ("50 lb", "8")]),
            ex("la-press", 8, 5, "Plate Loaded Leg Press", .plates, [("5 pl + 20", "6"), ("4 pl + 40", "6")], warmup: true),
            ex("la-lcurl", 8, 6, "Machine Single-Leg Curl", .machine, [("70 lb", "8"), ("70 lb", "8")]),
            ex("la-ext", 8, 7, "Machine Single-Leg Extension", .machine, [("115 lb", "7"), ("90 lb", "8")]),
            ex("ub-press", 9, 1, "Plate Loaded Machine Press", .plates, [("2 pl + 20", "6"), ("2 pl + 5", "6")]),
            ex("lb-db", 10, 1, "Dumbbell Shoulder Press", .dumbbell, [("70 lb", "6"), ("70 lb", "6")]),
            ex("lb-curl", 10, 2, "Machine Preacher Curl", .machine, [("40 lb", "6"), ("40 lb", "6")]),
            ex("lb-tri", 10, 3, "Single-Arm Rope Tricep", .weight, [("100 lb", "6"), ("100 lb", "6")]),
            ex("lb-sldl", 10, 4, "SLDL", .weight, [("335 lb", "6"), ("315 lb", "4")]),
            ex("lb-lcurl", 10, 5, "Machine Single-Leg Curl", .machine, [("70 lb", "10"), ("70 lb", "6")]),
            ex("lb-ext", 10, 6, "Machine Single-Leg Extension", .machine, [("75 lb", "5"), ("70 lb", "5")]),
            ex("lb-add", 10, 7, "Machine Adductor", .machine, [("16", "5"), ("16", "5")]),
            ex("lb-crunch", 10, 8, "Machine Cable Crunch", .machine, [("14", "8"), ("13", "8")]),
        ]
        // Two clean Lower A sessions at 45 lb: left alone, the coach would add weight.
        for (n, date) in ["2026-12-15", "2026-12-22"].enumerated() {
            let id = "s\(n)"
            s.sessions.append(Session(id: id, dayId: 8, date: date, startedAt: 200 + Double(n), finishedAt: 300 + Double(n),
                                      updatedAt: 300, type: .lift, routine: s.exercises(of: 8)))
            for i in 0..<2 {
                s.sets.append(WorkoutSet(id: "\(id)-c\(i)", sessionId: id, exerciseId: "la-curl", exerciseName: "Machine Preacher Curl",
                                         setIndex: i, weight: "45 lb", reps: "× 8", targetWeight: "45 lb", targetReps: "× 8",
                                         completedAt: 300, updatedAt: 300))
            }
        }
        s.sessions.append(Session(id: "sldl", dayId: 10, date: "2026-12-18", startedAt: 250, finishedAt: 260, updatedAt: 260,
                                  type: .lift, routine: s.exercises(of: 10)))
        s.sets.append(WorkoutSet(id: "sldl-0", sessionId: "sldl", exerciseId: "lb-sldl", exerciseName: "SLDL", setIndex: 0,
                                 weight: "335 lb", reps: "× 6", completedAt: 260, updatedAt: 260))
        s.warmups = [WorkoutSet(id: "w0", sessionId: "s0", exerciseId: "la-press", exerciseName: "Plate Loaded Leg Press", setIndex: 0,
                                weight: "2 pl", reps: "× 8", completedAt: 300, updatedAt: 300)]
        s.race = RaceGoal(date: "2027-02-27", startedOn: "2026-12-24",
                          runs: ["2026-12-28": makeRun(.tempo, minutes: 10, timing: .afterLift)], goalOutOfReach: true)
        return s
    }

    static func after(now: EpochMs = 5_000) -> Snapshot {
        var s = before()
        s.applyPlanUpdates(now: now)
        return s
    }

    func summary(_ s: Snapshot, _ day: Int) -> [String] {
        s.exercises(of: day).map { "\($0.name): \($0.rows.map { coachTarget(weight: $0.weight, reps: bareReps($0.reps)) }.joined(separator: ", "))" }
    }

    // MARK: Lifting

    @Test func lowerAIsThePlanInOrder() {
        #expect(summary(Self.after(), 8) == [
            "Machine Preacher Curl: 45 lb × 8, 45 lb × 8, 45 lb × 8",
            "Single-Arm Rope Tricep: 50 lb × 8, 50 lb × 8, 50 lb × 8",
            "Plate Loaded Leg Press: 5 pl + 25 × 6, 5 pl × 6",
            "Machine Single-Leg Extension: 115 lb × 8, 90 lb × 8, 90 lb × 8",
            "Machine Single-Leg Curl: 75 lb × 8, 75 lb × 8, 75 lb × 8",
            "Smith Shoulder: 155 lb × 6, 145 lb × 6",
            "Standing Calf Raise: 8-12 reps, 8-12 reps",
        ])
    }

    @Test func lowerBIsThePlanInOrder() {
        #expect(summary(Self.after(), 10) == [
            "Machine Preacher Curl: 45 lb × 8, 45 lb × 8, 45 lb × 8",
            "Single-Arm Rope Tricep: 50 lb × 8, 50 lb × 8, 50 lb × 8",
            "Machine Single-Leg Curl: 75 lb × 8, 75 lb × 8, 75 lb × 8",
            "Machine Hip Thrust: 8 reps, 8 reps, 8 reps",
            "Machine Single-Leg Extension: 115 lb × 8, 90 lb × 8",
            "Hip Abduction: 15 × 10-15, 15 × 10-15",
            "Machine Cable Crunch: 15 × 8, 14 × 8",
            "Seated Calf Raise: 10-15 reps, 10-15 reps",
        ])
    }

    @Test func keptLiftsKeepTheirIdsAndSettingsAndRemovedOnesGo() {
        let s = Self.after()
        #expect(s.exercises(of: 8).map(\.id).prefix(6) == ["la-curl", "la-tri", "la-press", "la-ext", "la-lcurl", "la-smith"])
        #expect(s.exercises.first { $0.id == "la-press" }?.warmup == true)
        #expect(s.exercises(of: 10).map(\.id).filter { $0.hasPrefix("lb-") } == ["lb-curl", "lb-tri", "lb-lcurl", "lb-ext", "lb-crunch"])
        #expect(!s.exercises.contains { ["lb-sldl", "lb-db", "lb-add"].contains($0.id) })
        // Hip thrust would read as a 6-rep compound by name; the plan says 8.
        #expect(s.exercises.first { $0.name == "Machine Hip Thrust" }?.repGoal == 8)
        #expect(s.exercises(of: 8).map(\.order) == Array(1...7) && s.exercises(of: 10).map(\.order) == Array(1...8))
    }

    @Test func historyAndUpperDaysAreUntouched() {
        let old = Self.before(), s = Self.after()
        #expect(s.sessions == old.sessions && s.sets == old.sets && s.warmups == old.warmups)
        #expect(s.days == old.days)
        for day in [7, 9] {
            let was = old.exercises(of: day), now = s.exercises(of: day)
            // Only the display goal is new; loads, order and the coach's baseline stamp are the same.
            let withoutGoals = now.map { e -> Exercise in var e = e; e.goal = nil; return e }
            #expect(withoutGoals == was)
        }
        // The removed lift's logged sets still open from History.
        let session = s.sessions.first { $0.id == "sldl" }!
        #expect(s.sessionExercises(session).contains { $0.name == "SLDL" })
    }

    @Test func goalsLandOnTheMainLifts() {
        let s = Self.after()
        func goal(_ id: String) -> String? { s.exercises.first { $0.id == id }?.goal.map { coachTarget(weight: $0.weight, reps: bareReps($0.reps)) } }
        #expect(goal("ua-press") == "3 pl × 6" && goal("ub-press") == "3 pl × 6")
        #expect(goal("ua-tbar") == "5 pl × 6" && goal("ua-pull") == "250 lb × 6" && goal("ua-pec") == "200 lb × 8")
        #expect(goal("la-press") == "6 pl × 8" && goal("la-ext") == "150 lb × 8" && goal("lb-lcurl") == "100 lb × 8")
        #expect(goal("ua-lat") == nil && goal("la-curl") == nil)
    }

    @Test func runsOnceAndSurvivesSaving() throws {
        var s = Self.after()
        let first = s
        #expect(s.planVersion == PlanUpdate.version && !s.needsPlanUpdate)
        let again = s.applyPlanUpdates(now: 9_000)
        #expect(!again)
        let back = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(s))
        #expect(back.exercises == first.exercises && back.programWeeks == first.programWeeks && back.planVersion == 1)
        #expect(!seedSnapshot().needsPlanUpdate)
    }

    // MARK: Coach

    @Test func coachStartsFromThePlanNotItsPendingChange() {
        let old = Self.before(), s = Self.after()
        let curlBefore = old.exercises.first { $0.id == "la-curl" }!
        // Two clean sessions: the coach was about to add 5 lb.
        #expect(old.liftAdvice(for: curlBefore, today: "2026-12-29").target == "50 lb × 8")
        let curl = s.exercises.first { $0.id == "la-curl" }!
        let a = s.liftAdvice(for: curl, today: "2026-12-29")
        #expect(a.steps == 0 && a.sets == ["45 lb × 8", "45 lb × 8", "45 lb × 8"])
        // Lower B's tricep has only heavier history; the plan's 50 lb stands.
        let tri = s.exercises.first { $0.id == "lb-tri" }!
        #expect(s.liftAdvice(for: tri, today: "2027-01-01").sets == ["50 lb × 8", "50 lb × 8", "50 lb × 8"])
    }

    @Test func startingAWorkoutUsesPlanLoadsAndKeepsRepRanges() {
        var s = Self.after()
        let id = s.startSession(day: s.day(8)!, options: StartOptions(scheduledDate: "2026-12-29", coach: true), now: 6_000)
        let mine = s.sets(of: id)
        func loads(_ ex: String) -> [String] { mine.filter { $0.exerciseId == ex }.sorted { $0.setIndex < $1.setIndex }.map { "\($0.weight) \($0.reps)" } }
        #expect(loads("la-curl") == ["45 lb × 8", "45 lb × 8", "45 lb × 8"])
        #expect(loads("la-press") == ["5 pl + 25 × 6", "5 pl × 6"])
        #expect(loads("la-ext") == ["115 lb × 8", "90 lb × 8", "90 lb × 8"])
        let calf = s.exercises.first { $0.name == "Standing Calf Raise" }!
        #expect(loads(calf.id) == [" × 8-12", " × 8-12"])
    }

    @Test func progressionResumesAfterTheFirstWorkoutOnThePlan() {
        var s = Self.after()
        let curl = s.exercises.first { $0.id == "la-curl" }!
        let id = s.startSession(day: s.day(8)!, options: StartOptions(scheduledDate: "2026-12-29", coach: true), now: 6_000)
        for st in s.sets(of: id) where st.exerciseId == "la-curl" { s.toggleSet(st.id, now: 6_100) }
        s.finishSession(id, now: 6_200)
        #expect(!s.planHolds(curl))
        // Clean at 45 lb again, on top of the clean session before the update: now it goes up.
        let a = s.liftAdvice(for: curl, today: "2027-01-05")
        #expect(a.kind == .push && a.sets == ["50 lb × 8", "50 lb × 8", "50 lb × 8"])
    }

    @Test func repRangesBuildRepsBeforeWeight() {
        let calf = Exercise(id: "calf", dayId: 1, order: 1, name: "Standing Calf Raise", sets: 2, weight: "100 lb", reps: "× 8-12",
                            setRows: [SetRow(weight: "100 lb", reps: "× 8-12"), SetRow(weight: "100 lb", reps: "× 8-12")],
                            loadType: .machine, updatedAt: 0)
        func db(_ history: [[Int]]) -> Snapshot {
            var s = Snapshot(days: [Day(id: 1, name: "Lower", focus: "")], exercises: [calf], programWeeks: [])
            for (n, reps) in history.enumerated() {
                let id = "s\(n)"
                s.sessions.append(Session(id: id, dayId: 1, date: DateKey.addDays("2027-01-05", n * 7), startedAt: Double(n) * 1e6,
                                          finishedAt: Double(n) * 1e6 + 1, updatedAt: 0, type: .lift))
                for (i, r) in reps.enumerated() {
                    s.sets.append(WorkoutSet(id: "\(id)-\(i)", sessionId: id, exerciseId: "calf", exerciseName: calf.name, setIndex: i,
                                             weight: "100 lb", reps: "× \(r)", targetWeight: "100 lb", targetReps: "× 8-12",
                                             completedAt: 1, updatedAt: 0))
                }
            }
            return s
        }
        #expect(parseRepRange("× 8-12") == 8...12 && parseRepRange("× 8") == nil && parseRepRange("10–15") == 10...15)
        let today = "2027-01-20"
        #expect(db([]).liftAdvice(for: calf, today: today).target == "100 lb × 8-12")
        // In the range: same weight, more reps.
        let mid = db([[10, 9]]).liftAdvice(for: calf, today: "2027-01-10")
        #expect(mid.kind == .hold && mid.sets == ["100 lb × 8-12", "100 lb × 8-12"])
        // Top of the range once holds; twice adds weight.
        #expect(db([[12, 12]]).liftAdvice(for: calf, today: "2027-01-10").kind == .hold)
        let up = db([[12, 12], [12, 13]]).liftAdvice(for: calf, today: today)
        #expect(up.kind == .push && up.target == "105 lb × 8-12")
        // Under the bottom twice drops a step.
        let down = db([[7, 6], [7, 7]]).liftAdvice(for: calf, today: today)
        #expect(down.kind == .backoff && down.target == "95 lb × 8-12")
    }

    // MARK: Zone 2 plan

    @Test func zone2PlanReplacesTheRaceAndTheOldRunBlock() {
        let s = Self.after()
        #expect(s.race == nil && s.isZone2Plan)
        let minutes = s.weeks.map { w in [Dow.mon, .wed, .sat].map { w.slot($0)?.run?.durationMin ?? 0 } }
        #expect(s.weeks.map(\.startDate) == ["2026-12-28", "2027-01-04", "2027-01-11", "2027-01-18", "2027-01-25",
                                             "2027-02-01", "2027-02-08", "2027-02-15"])
        #expect(minutes == [[20, 25, 40], [25, 25, 44], [25, 30, 48], [20, 25, 40], [30, 30, 50], [30, 35, 55], [30, 40, 60], [25, 30, 40]])
        // All easy: no tempo, intervals or time trial anywhere.
        let all = s.weeks.flatMap { $0.slots.compactMap(\.run) }
        #expect(all.allSatisfy { $0.label.isEasy && $0.hrZoneMax == 150 })
        #expect(s.weeks.filter { $0.slot(.sat)?.run?.label == .paceTest }.map(\.startDate) == ["2026-12-28", "2027-01-18", "2027-02-15"])
        // Pickups end the Wednesday run from Jan 25, and no other run.
        #expect(s.weeks.filter { $0.slot(.wed)?.run?.strides == true }.map(\.startDate) == ["2027-01-25", "2027-02-01", "2027-02-08", "2027-02-15"])
        #expect(all.filter(\.strides).count == 4)
    }

    @Test func theWeekKeepsItsLiftDays() {
        let s = Self.after()
        for week in s.weeks {
            #expect(week.slots.map(\.liftDayId) == [7, 8, nil, 9, 10, nil, nil])
            #expect(week.slots.map { $0.run != nil } == [true, false, true, false, false, true, false])
            #expect(week.slot(.mon)?.run?.timing == .afterLift && week.slot(.sat)?.run?.timing == .standalone)
        }
        #expect(s.weeks.last?.slot(.sun)?.isRest == true)
    }

    @Test func eachDateShowsItsOwnWeek() {
        let s = Self.after()
        func run(_ date: String) -> String? {
            let d = DateKey.date(date)
            return s.scheduleWeek(d)?.slot(DateKey.dow(d))?.run.map { "\($0.label.rawValue) \($0.durationMin)" }
        }
        // The Saturday before the plan starts is a short optional easy run, and Sunday is off.
        #expect(run("2026-12-26") == "Easy Run 25" && run("2026-12-27") == nil)
        #expect(s.plannedRun(on: "2026-12-26", today: "2026-12-26")?.notes == Zone2Plan.leadInNote)
        #expect(run("2026-12-28") == "Easy Run 20" && run("2026-12-30") == "Easy Run 25" && run("2027-01-02") == "Pace Test 40")
        #expect(run("2026-12-29") == nil && run("2027-01-01") == nil && run("2027-01-03") == nil)
        #expect(run("2027-01-09") == "Long Run 44" && run("2027-02-10") == "Easy Run 40" && run("2027-02-20") == "Pace Test 40")
        // After Feb 15 the last week repeats.
        #expect(run("2027-03-01") == "Easy Run 25" && run("2027-03-06") == "Pace Test 40")
        #expect(s.plannedRun(on: "2027-01-23", today: "2026-12-26")?.durationMin == 40)
        #expect(s.zone2WeekLabel("2026-12-26") == "Starts Mon, Dec 28" && s.zone2WeekLabel("2027-01-13") == "Week 3 of 8")
        #expect(s.zone2WeekLabel("2027-03-01") == "Week 8 repeats")
    }

    @Test func editingTheScheduleKeepsThePlanWeeks() {
        var s = Self.after()
        var draft = s.scheduleTemplate!
        let i = draft.slots.firstIndex { $0.dow == .sun }!
        draft.slots[i].liftDayId = 9
        s.saveSchedule(draft)
        #expect(s.weeks.count == 8 && s.weeks.allSatisfy { $0.slot(.sun)?.liftDayId == 9 })
        #expect(s.weeks.map { $0.slot(.sat)?.run?.durationMin } == [40, 44, 48, 40, 50, 55, 60, 40])
        #expect(s.weeks.first?.slot(.sat)?.run?.label == .paceTest)
    }

    @Test func guidanceShowsMinutesPaceAndHowToRunIt() {
        let s = Self.after()
        let easy = s.zone2Advice(s.weeks[0].slot(.mon)!.run!, runs: [])
        #expect(easy.target == "20 min" && easy.pace == "About 13:00 /mi")
        #expect(easy.cues == ["Jog until HR passes 150. Walk to about 135. Repeat."])
        let pickups = s.zone2Advice(s.weeks[4].slot(.wed)!.run!, runs: [])
        #expect(pickups.cues.last == "End with 4 relaxed 20 s pickups.")
        let test = s.zone2Advice(s.weeks[0].slot(.sat)!.run!, runs: [])
        #expect(test.cues == ["10 min warm-up, then 30 min at HR 145–150.", "Same flat route. Record average pace.",
                              "Steps: 13:00, 12:00, 11:00, 10:00, 9:30 /mi."])
        #expect(s.followsZone2(on: "2026-12-28", today: "2026-12-26"))
    }

    @Test func aPaceTestMovesThePaceStep() {
        let s = Self.after()
        func run(_ date: String, minutes: Double, miles: Double, hr: Double) -> RunActivity {
            RunActivity(id: date, source: .health, name: "Run", date: date, start: DateKey.date(date).addingTimeInterval(8 * 3600),
                        minutes: minutes, miles: miles, avgHR: hr)
        }
        #expect(Zone2Plan.paceStep(for: nil) == 13 && Zone2Plan.paceStep(for: 14.2) == 13 && Zone2Plan.paceStep(for: 12.4) == 13)
        #expect(Zone2Plan.paceStep(for: 12) == 12 && Zone2Plan.paceStep(for: 10.6) == 11 && Zone2Plan.paceStep(for: 9) == 9.5)
        #expect(Zone2Plan.nextStep(after: 13) == 12 && Zone2Plan.nextStep(after: 9.5) == nil)
        // An easy run on a non-test day, however quick, is not a test.
        #expect(s.zone2Pace(runs: [run("2026-12-30", minutes: 30, miles: 3, hr: 148)]) == 13)
        // A test run hot does not move the step.
        #expect(s.zone2Pace(runs: [run("2027-01-02", minutes: 40, miles: 3.5, hr: 171)]) == 13)
        let tests = [run("2027-01-02", minutes: 40, miles: 3.2, hr: 149), run("2027-01-23", minutes: 40, miles: 3.4, hr: 148)]
        #expect(s.paceTests(runs: tests).map(\.date) == ["2027-01-23", "2027-01-02"])
        #expect(s.zone2Pace(runs: tests) == 12)
        #expect(s.zone2Advice(s.weeks[4].slot(.mon)!.run!, runs: tests).pace == "About 12:00 /mi")
    }

    // MARK: Store and Health runs

    @Test @MainActor func openingOldDataUpdatesItOnceAndKeepsACopy() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "gymtrak.json")
        let original = try JSONEncoder().encode(Self.before())
        try original.write(to: url)

        let store = Store(fileURL: url, seedIfEmpty: false)
        #expect(store.db.planVersion == 1 && store.db.isZone2Plan && store.db.race == nil)
        #expect(store.db.sessions.count == 3 && store.db.sets.count == 5)
        // The file as it was is kept, and the updated plan is already on disk.
        #expect(try Data(contentsOf: dir.appending(path: "Backups/gymtrak-before-plan-update-1.json")) == original)
        let saved = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
        #expect(saved.planVersion == 1 && saved.exercises == store.db.exercises && saved.sessions.count == 3)

        // A plan edit made afterwards is not overwritten on the next launch.
        let tri = store.db.exercises.first { $0.id == "la-tri" }!
        store.mutate { $0.setRows(tri.id, [SetRow(weight: "55 lb", reps: "× 8")]) }
        store.flush()
        #expect(Store(fileURL: url, seedIfEmpty: false).db.exercises.first { $0.id == "la-tri" }?.weight == "55 lb")
    }

    @Test func oldHealthRunsStayWhenTheReadWindowMovesOn() {
        let since = DateKey.date("2026-06-01")
        func run(_ id: String, _ date: String, hour: Double = 8) -> RunActivity {
            RunActivity(id: id, source: .health, name: "Run", date: date, start: DateKey.date(date).addingTimeInterval(hour * 3600),
                        minutes: 30, miles: 3)
        }
        let cached = [run("old", "2026-05-20"), run("deleted", "2026-07-01"), run("kept", "2026-07-04")]
        let fetched = [run("kept", "2026-07-04"), run("new", "2026-07-06"), run("strava-copy", "2026-07-06", hour: 8.05)]
        let merged = mergeRuns(fetched: fetched, cached: cached, since: since)
        // Before the window: kept from the cache. Inside it: only what Health still has, the double save once.
        #expect(merged.map(\.id) == ["new", "kept", "old"])
    }
}
