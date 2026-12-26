import Foundation

// One-time plan updates to existing data. Each runs once, when the app first opens a data file whose
// `planVersion` is older, and only touches the plan: sessions, sets and warm-ups are never changed.
// The Store keeps a copy of the file from just before the update in Backups.
//
// Version 1 (Dec 2026): Lower A and Lower B rebuilt, lift goals added, the half-marathon race removed
// and the Zone 2 run plan put in its place. Upper A and Upper B are left exactly as they are.

enum PlanUpdate {
    static let version = 1

    struct Lift {
        /// Lowercase words that find the exercise already on the day, so its id and history stay.
        var match: String
        /// Name for a new exercise when none matches.
        var name: String
        var type: LoadType
        var rows: [SetRow]
        var compound: Bool? = nil
    }

    private static func rows(_ loads: [String], _ reps: String) -> [SetRow] { loads.map { SetRow(weight: $0, reps: "× \(reps)") } }

    // Loads come from the plan and the last logged sessions. A blank load has no real history yet.
    static let lowerA: [Lift] = [
        Lift(match: "preacher curl", name: "Machine Preacher Curl", type: .machine, rows: rows(["45 lb", "45 lb", "45 lb"], "8")),
        Lift(match: "tricep", name: "Single-Arm Rope Tricep", type: .weight, rows: rows(["50 lb", "50 lb", "50 lb"], "8")),
        Lift(match: "leg press", name: "Plate Loaded Leg Press", type: .plates, rows: rows(["5 pl + 25", "5 pl"], "6")),
        Lift(match: "leg extension", name: "Machine Single-Leg Extension", type: .machine, rows: rows(["115 lb", "90 lb", "90 lb"], "8")),
        Lift(match: "leg curl", name: "Seated Single-Leg Curl", type: .machine, rows: rows(["75 lb", "75 lb", "75 lb"], "8")),
        Lift(match: "smith shoulder", name: "Smith Shoulder", type: .weight, rows: rows(["155 lb", "145 lb"], "6"), compound: true),
        Lift(match: "standing calf", name: "Standing Calf Raise", type: .machine, rows: rows(["", ""], "8-12")),
    ]

    static let lowerB: [Lift] = [
        Lift(match: "preacher curl", name: "Machine Preacher Curl", type: .machine, rows: rows(["45 lb", "45 lb", "45 lb"], "8")),
        Lift(match: "tricep", name: "Single-Arm Rope Tricep", type: .weight, rows: rows(["50 lb", "50 lb", "50 lb"], "8")),
        Lift(match: "leg curl", name: "Seated Single-Leg Curl", type: .machine, rows: rows(["75 lb", "75 lb", "75 lb"], "8")),
        // "Hip thrust" reads as a compound lift by name; the plan is sets of 8.
        Lift(match: "hip thrust", name: "Machine Hip Thrust", type: .machine, rows: rows(["", "", ""], "8"), compound: false),
        Lift(match: "leg extension", name: "Machine Single-Leg Extension", type: .machine, rows: rows(["115 lb", "90 lb"], "8")),
        // 15 is the pin last logged for Hip Abduction (Sep–Oct 2026).
        Lift(match: "hip abduction", name: "Hip Abduction", type: .machine, rows: rows(["15", "15"], "10-15")),
        Lift(match: "cable crunch", name: "Machine Cable Crunch", type: .machine, rows: rows(["15", "14"], "8")),
        Lift(match: "seated calf", name: "Seated Calf Raise", type: .machine, rows: rows(["", ""], "10-15")),
    ]

    /// Exercises taken off each day. Their logged history stays.
    static let removedFromLowerA = ["cable crunch"]
    static let removedFromLowerB = ["sldl", "shoulder press", "adductor"]

    /// Where each main lift is headed. Matched by name on any day.
    static let goals: [(match: String, goal: SetRow)] = [
        ("machine press", SetRow(weight: "3 pl", reps: "× 6")),
        ("t-bar", SetRow(weight: "5 pl", reps: "× 6")),
        ("pulldown", SetRow(weight: "250 lb", reps: "× 6")),
        ("pec dec", SetRow(weight: "200 lb", reps: "× 8")),
        ("leg press", SetRow(weight: "6 pl", reps: "× 8")),
        ("leg extension", SetRow(weight: "150 lb", reps: "× 8")),
        ("leg curl", SetRow(weight: "100 lb", reps: "× 8")),
    ]
}

extension Snapshot {
    var needsPlanUpdate: Bool { (planVersion ?? 0) < PlanUpdate.version }

    /// Apply every plan update this data has not had yet. Returns true when something was applied.
    @discardableResult
    mutating func applyPlanUpdates(now: EpochMs = nowMs()) -> Bool {
        guard needsPlanUpdate else { return false }
        applyPlanUpdate1(now: now)
        planVersion = PlanUpdate.version
        return true
    }

    private func liftDay(_ slug: TemplateSlug, named name: String) -> Day? {
        days.first { $0.slug == slug.rawValue && !$0.isArchived }
            ?? days.first { $0.name.lowercased() == name.lowercased() && !$0.isArchived }
    }

    private mutating func applyPlanUpdate1(now: EpochMs) {
        if let day = liftDay(.lowerA, named: "Lower A") {
            setLifts(PlanUpdate.lowerA, removing: PlanUpdate.removedFromLowerA, on: day.id, now: now)
        }
        if let day = liftDay(.lowerB, named: "Lower B") {
            setLifts(PlanUpdate.lowerB, removing: PlanUpdate.removedFromLowerB, on: day.id, now: now)
        }
        // Goals are display only. `updatedAt` stays, so the coach's baseline for untouched lifts does not move.
        for i in exercises.indices {
            let name = exercises[i].name.lowercased()
            if let hit = PlanUpdate.goals.first(where: { name.contains($0.match) }) { exercises[i].goal = hit.goal }
        }
        setZone2Plan(now: now)
    }

    /// Put `lifts` on a day in that order. A lift already on the day keeps its id, name, warm-ups and settings.
    /// Anything else on the day that is not removed follows, in the order it had.
    private mutating func setLifts(_ lifts: [PlanUpdate.Lift], removing: [String], on dayId: Int, now: EpochMs) {
        var left = exercises(of: dayId)
        var ordered: [Exercise] = []
        for lift in lifts {
            var ex: Exercise
            if let i = left.firstIndex(where: { $0.name.lowercased().contains(lift.match) }) {
                ex = left.remove(at: i)
            } else {
                ex = Exercise(id: newID(), dayId: dayId, order: 0, name: lift.name, sets: lift.rows.count,
                              weight: "", reps: "", loadType: lift.type, updatedAt: now)
            }
            ex.setRows = lift.rows
            ex.sets = lift.rows.count
            ex.weight = lift.rows[0].weight
            ex.reps = lift.rows[0].reps
            if let compound = lift.compound { ex.compound = compound }
            ex.planSetAt = now
            ex.updatedAt = now
            ordered.append(ex)
        }
        let gone = left.filter { ex in removing.contains { ex.name.lowercased().contains($0) } }.map(\.id)
        ordered += left.filter { !gone.contains($0.id) }
        for i in ordered.indices { ordered[i].order = i + 1 }
        exercises.removeAll { $0.dayId == dayId }
        exercises += ordered
    }

    /// Replace the run weeks with the Zone 2 plan and remove the race. Lift days keep their weekdays.
    mutating func setZone2Plan(now: EpochMs = nowMs()) {
        var lifts: [Dow: Int] = [:]
        if let current = scheduleTemplate {
            for slot in current.slots { if let id = slot.liftDayId { lifts[slot.dow] = id } }
        }
        programWeeks = Zone2Plan.weeks(lifts: lifts, now: now)
        race = nil
    }
}
