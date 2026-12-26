import Foundation

// The no-race Zone 2 run plan: three easy runs a week, in minutes, each week with its own lengths.
// It lives in `programWeeks` as dated weeks (phase "zone2"), so the schedule, Today and the calendar
// read it the way they read any week. After the last week, that week repeats.
// No tempo, race pace or taper runs. A race can still be set on top; while one is active it wins.

enum Zone2Plan {
    static let phase = "zone2"
    /// Jog until heart rate passes this, then walk.
    static let jogCap = 150
    /// Walk until heart rate is back to about this.
    static let walkTo = 135
    /// Pace tests hold heart rate between this and `jogCap`.
    static let testLow = 145
    /// Easy pace milestones, minutes per mile. The first is where to start.
    static let paceSteps: [Double] = [13, 12, 11, 10, 9.5]
    /// The Saturday before the plan starts: a short easy run, optional.
    static let leadInMin = 25
    static let leadInNote = "Optional. The plan starts Monday."
    static let testWarmupMin = 10
    static let testSteadyMin = 30

    struct Week: Equatable, Sendable {
        var monday: String
        /// Monday (after lifting), Wednesday, Saturday.
        var minutes: [Int]
        /// Saturday is a pace test.
        var paceTest = false
        /// Wednesday ends with four relaxed 20-second pickups.
        var pickups = false
    }

    /// The eight written weeks.
    static let table: [Week] = [
        Week(monday: "2026-12-28", minutes: [20, 25, 40], paceTest: true),
        Week(monday: "2027-01-04", minutes: [25, 25, 44]),
        Week(monday: "2027-01-11", minutes: [25, 30, 48]),
        Week(monday: "2027-01-18", minutes: [20, 25, 40], paceTest: true),
        Week(monday: "2027-01-25", minutes: [30, 30, 50], pickups: true),
        Week(monday: "2027-02-01", minutes: [30, 35, 55], pickups: true),
        Week(monday: "2027-02-08", minutes: [30, 40, 60], pickups: true),
        Week(monday: "2027-02-15", minutes: [25, 30, 40], paceTest: true, pickups: true),
    ]

    static func run(_ label: RunLabel, minutes: Int, timing: RunTiming, pickups: Bool = false) -> RunPrescription {
        RunPrescription(label: label, timing: timing, durationMin: minutes,
                        hrZoneMin: label == .paceTest ? testLow : walkTo, hrZoneMax: jogCap, hrHardCap: jogCap,
                        strides: pickups, notes: nil)
    }

    /// The plan as program weeks. `lifts` is the lift day on each weekday; runs go on Mon, Wed and Sat.
    static func weeks(lifts: [Dow: Int], now: EpochMs, table: [Week] = table) -> [ProgramWeek] {
        table.enumerated().map { i, week in
            let runs: [Dow: RunPrescription] = [
                .mon: run(.easy, minutes: week.minutes[0], timing: lifts[.mon] == nil ? .standalone : .afterLift),
                .wed: run(.easy, minutes: week.minutes[1], timing: lifts[.wed] == nil ? .standalone : .afterLift,
                          pickups: week.pickups),
                .sat: run(week.paceTest ? .paceTest : .long, minutes: week.minutes[2],
                          timing: lifts[.sat] == nil ? .standalone : .afterLift),
            ]
            return ProgramWeek(id: i + 1, phase: phase, startDate: week.monday, isDeload: false,
                               slots: Dow.allCases.map { ProgramSlot(dow: $0, liftDayId: lifts[$0], run: runs[$0]) },
                               updatedAt: now, step: i)
        }
    }

    /// The fastest step this pace has reached. Slower than the first step, or no test yet, is the first step.
    static func paceStep(for testPace: Double?) -> Double {
        guard let testPace else { return paceSteps[0] }
        return paceSteps.last { testPace <= $0 + 0.005 } ?? paceSteps[0]
    }

    /// The step after `step`, or nil at the last one.
    static func nextStep(after step: Double) -> Double? {
        guard let i = paceSteps.firstIndex(of: step), i + 1 < paceSteps.count else { return nil }
        return paceSteps[i + 1]
    }

    /// "13:00, 12:00, 11:00, 10:00, 9:30 /mi"
    static var stepsLabel: String {
        paceSteps.map { String(fmtPace($0).dropLast(4)) }.joined(separator: ", ") + " /mi"
    }

    static let jogWalkCue = "Jog until HR passes \(jogCap). Walk to about \(walkTo). Repeat."
    static let pickupsCue = "End with 4 relaxed 20 s pickups."
    static let testCues = ["\(testWarmupMin) min warm-up, then \(testSteadyMin) min at HR \(testLow)–\(jogCap).",
                           "Same flat route. Record average pace."]
}

/// One recorded pace test: the run on a pace-test day.
struct PaceTest: Equatable, Sendable {
    var date: String
    /// Average pace of the whole run, minutes per mile.
    var pace: Double
}

extension Snapshot {
    /// The Zone 2 plan sets this date's run (a race, while active, takes over).
    func followsZone2(on date: String, today: String = DateKey.key(Date())) -> Bool {
        isZone2Plan && !raceActive(on: date, today: today)
    }

    /// Recorded runs on pace-test days, newest first. A test counts when it is long enough to hold the
    /// steady half hour and heart rate stayed in zone, so a hard run never moves the pace step.
    func paceTests(runs: [RunActivity]) -> [PaceTest] {
        guard let start = zone2Start else { return [] }
        return runs.filter { $0.date >= start && $0.miles > 0.4 && $0.minutes >= Double(Zone2Plan.testSteadyMin) }
            .filter { ($0.avgHR ?? 0) <= Double(Zone2Plan.jogCap + 2) }
            .filter { run in
                let d = DateKey.date(run.date)
                return weeks.last { $0.startDate <= DateKey.mondayKey(d) }?.slot(DateKey.dow(d))?.run?.label == .paceTest
            }
            .sorted { $0.start > $1.start }
            .map { PaceTest(date: $0.date, pace: $0.minutes / $0.miles) }
    }

    /// "Week 3 of 8", "Starts Mon, Dec 28", or "Week 8 repeats" once the written weeks are over.
    func zone2WeekLabel(_ today: String) -> String {
        let list = weeks
        guard let first = list.first, let last = list.last else { return "" }
        let monday = DateKey.mondayKey(DateKey.date(today))
        if monday < first.startDate { return "Starts \(DateKey.label(first.startDate, "EEE, MMM d"))" }
        if monday > last.startDate { return "Week \(list.count) repeats" }
        let n = (list.lastIndex { $0.startDate <= monday } ?? 0) + 1
        return "Week \(n) of \(list.count)"
    }

    /// The easy pace to aim for now: the step the latest pace test reached.
    func zone2Pace(runs: [RunActivity]) -> Double {
        Zone2Plan.paceStep(for: paceTests(runs: runs).first?.pace)
    }

    /// What to do on a Zone 2 plan run: the planned minutes, the current pace step, and how to run it.
    func zone2Advice(_ rx: RunPrescription, runs: [RunActivity]) -> RunAdvice {
        let pace = zone2Pace(runs: runs)
        var cues: [String]
        if rx.label == .paceTest {
            cues = Zone2Plan.testCues + ["Steps: \(Zone2Plan.stepsLabel)."]
        } else {
            cues = [Zone2Plan.jogWalkCue]
            if rx.strides { cues.append(Zone2Plan.pickupsCue) }
        }
        return RunAdvice(target: "\(rx.durationMin) min", range: nil, pace: "About \(fmtPace(pace))",
                         why: "Zone 2 plan.", cues: cues)
    }
}
