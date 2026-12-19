import Foundation

// Every change to the database, as pure mutations on a Snapshot. The Store calls
// these, then saves and syncs. Keeping them pure makes them easy to test.

struct StartOptions {
    var deload = false
    var weekNumber: Int? = nil
    var scheduledDate: String? = nil
    /// Set loads/reps from the coach instead of copying last time.
    var coach = false
}

extension Snapshot {
    // MARK: Lookups

    var activeDays: [Day] { days.filter { !$0.isArchived }.sorted { $0.rank < $1.rank } }
    var sortedDays: [Day] { days.sorted { $0.rank < $1.rank } }
    var weeks: [ProgramWeek] { (programWeeks ?? []).sorted { $0.id < $1.id } }

    func day(_ id: Int?) -> Day? { id.flatMap { id in days.first { $0.id == id } } }

    func exercises(of dayId: Int) -> [Exercise] {
        exercises.filter { $0.dayId == dayId }.sorted { $0.order < $1.order }
    }

    func sets(of sessionId: String) -> [WorkoutSet] {
        sets.filter { $0.sessionId == sessionId }
    }

    /// The most recent still-open lift session, if any.
    func openLift() -> Session? {
        sessions.filter { $0.isOpen && !$0.isRun }.max { $0.startedAt < $1.startedAt }
    }

    /// Dates that have a finished lift.
    var doneDates: Set<String> {
        Set(sessions.filter { $0.finishedAt != nil && !$0.isDeleted && !$0.isRun }.map(\.slotDate))
    }

    private func newSets(for ex: Exercise, rows: [SetRow], sessionId: String, now: EpochMs) -> [WorkoutSet] {
        rows.enumerated().map { i, row in
            WorkoutSet(id: newID(), sessionId: sessionId, exerciseId: ex.id, exerciseName: ex.name, setIndex: i,
                       weight: row.weight, reps: row.reps, targetWeight: row.weight, targetReps: row.reps,
                       weightNum: numericLoad(row.weight), repsNum: numericReps(row.reps),
                       completedAt: nil, updatedAt: now)
        }
    }

    // MARK: Sessions

    /// Start (or resume) a lift session for `day`. Replacing a workout requires explicit confirmation.
    @discardableResult
    mutating func startSession(day: Day, options: StartOptions = .init(), replacingOpen: Bool = false, now: EpochMs = nowMs()) -> String {
        let scheduled = options.scheduledDate ?? DateKey.key(Date(timeIntervalSince1970: now / 1000))
        if let open = openLift() {
            if !replacingOpen || (open.dayId == day.id && open.slotDate == scheduled) { return open.id }
            discardSession(open.id)
        }

        let sessionId = newID()
        let advice = options.coach
            ? Dictionary(uniqueKeysWithValues: exercises(of: day.id).map { ($0.id, liftAdvice(for: $0, deload: options.deload, today: scheduled)) })
            : [:]
        for ex in exercises(of: day.id) {
            let all = ex.rows
            // Deload drops the last set, but only where there are 3+ to drop from.
            let rows = options.deload && all.count >= 3 ? Array(all.dropLast()) : all
            sets += newSets(for: ex, rows: rows, sessionId: sessionId, now: now)
        }
        sessions.append(Session(
            id: sessionId, dayId: day.id, date: DateKey.key(Date(timeIntervalSince1970: now / 1000)),
            scheduledDate: options.scheduledDate, dayNameSnapshot: day.name, focusSnapshot: day.focus,
            startedAt: now, finishedAt: nil, durationSec: nil, updatedAt: now, type: .lift,
            weekNumber: options.weekNumber, deload: options.deload ? true : nil, routine: exercises(of: day.id)))
        for ex in exercises(of: day.id) {
            if let a = advice[ex.id] { applyCoach(sessionId: sessionId, ex: ex, advice: a, now: now) }
        }
        for ex in exercises(of: day.id) where ex.warmup == true {
            var rows = ex.warmupPlan
            let finished = Set(sessions.filter { !$0.isDeleted && ($0.finishedAt ?? 0) > ex.updatedAt }.map(\.id))
            let used = (warmups ?? []).filter { $0.exerciseId == ex.id && $0.isDone && finished.contains($0.sessionId) }
            for index in rows.indices {
                if let last = used.filter({ $0.setIndex == index }).max(by: { $0.updatedAt < $1.updatedAt }) {
                    rows[index] = SetRow(weight: last.weight, reps: last.reps)
                }
            }
            warmups = (warmups ?? []) + newSets(for: ex, rows: rows, sessionId: sessionId, now: now)
        }
        return sessionId
    }

    /// Toggle a set done/undone. Returns true if it is now done.
    @discardableResult
    mutating func toggleSet(_ id: String, now: EpochMs = nowMs()) -> Bool {
        var nowDone = false
        editSet(id) {
            nowDone = $0.completedAt == nil
            $0.completedAt = nowDone ? now : nil
            $0.updatedAt = now
        }
        return nowDone
    }

    /// Reps left on a set; nil clears it.
    mutating func setRIR(_ id: String, _ rir: Int?, now: EpochMs = nowMs()) {
        editSet(id) {
            $0.rir = rir.map { min(3, max(0, $0)) }
            $0.updatedAt = now
        }
    }

    mutating func updateSetLoad(_ id: String, weight: String, reps: String, now: EpochMs = nowMs()) {
        guard let current = anySet(id) else { return }
        let oldW = current.weight
        let oldR = current.reps
        let w = weight.trimmingCharacters(in: .whitespaces)
        let r = reps.trimmingCharacters(in: .whitespaces)
        editSet(id) {
            $0.weight = w
            $0.reps = r
            $0.weightNum = numericLoad(w)
            $0.repsNum = numericReps(r)
            $0.updatedAt = now
        }
        // Later unfinished sets of this exercise follow, unless they were already different.
        guard !isWarmup(id) else { return }
        for i in sets.indices where sets[i].sessionId == current.sessionId
            && sets[i].exerciseId == current.exerciseId
            && sets[i].setIndex > current.setIndex
            && !sets[i].isDone {
            var changed = false
            if sets[i].weight == oldW || sets[i].weight.isEmpty {
                sets[i].weight = w
                sets[i].weightNum = numericLoad(w)
                changed = true
            }
            if sets[i].reps == oldR || sets[i].reps.isEmpty || bareReps(sets[i].reps).isEmpty {
                sets[i].reps = r
                sets[i].repsNum = numericReps(r)
                changed = true
            }
            if changed { sets[i].updatedAt = now }
        }
    }

    /// A working set or a warm-up, by id.
    func anySet(_ id: String) -> WorkoutSet? {
        sets.first { $0.id == id } ?? warmups?.first { $0.id == id }
    }

    func isWarmup(_ id: String) -> Bool { warmups?.contains { $0.id == id } ?? false }

    func warmups(of sessionId: String) -> [WorkoutSet] {
        (warmups ?? []).filter { $0.sessionId == sessionId }
    }

    private mutating func editSet(_ id: String, _ change: (inout WorkoutSet) -> Void) {
        if let i = sets.firstIndex(where: { $0.id == id }) {
            change(&sets[i])
        } else if var w = warmups, let i = w.firstIndex(where: { $0.id == id }) {
            change(&w[i])
            warmups = w
        }
    }

    /// Drop this exercise's warm-ups that aren't done yet, for this workout only.
    mutating func skipWarmups(_ sessionId: String, exerciseId: String) {
        warmups?.removeAll { $0.sessionId == sessionId && $0.exerciseId == exerciseId && !$0.isDone }
    }

    mutating func addSetToSession(_ sessionId: String, exerciseId: String, now: EpochMs = nowMs()) {
        let last = sets.filter { $0.sessionId == sessionId && $0.exerciseId == exerciseId }
            .max { $0.setIndex < $1.setIndex }
        guard let last, sessions.contains(where: { $0.id == sessionId && $0.isOpen }) else { return }
        let w = last.weight
        let r = last.reps
        sets.append(WorkoutSet(id: newID(), sessionId: sessionId, exerciseId: exerciseId,
                               exerciseName: last.exerciseName, setIndex: last.setIndex + 1,
                               weight: w, reps: r, targetWeight: w, targetReps: r,
                               weightNum: numericLoad(w),
                               repsNum: numericReps(r),
                               completedAt: nil, updatedAt: now))
    }

    /// Remove one set; every exercise keeps at least one.
    mutating func removeSet(_ id: String) {
        guard let set = sets.first(where: { $0.id == id }) else { return }
        let siblings = sets.filter { $0.sessionId == set.sessionId && $0.exerciseId == set.exerciseId }
        guard !set.isDone, siblings.count > 1, sessions.contains(where: { $0.id == set.sessionId && $0.isOpen }) else { return }
        sets.removeAll { $0.id == id }
        for i in sets.indices where sets[i].sessionId == set.sessionId && sets[i].exerciseId == set.exerciseId && sets[i].setIndex > set.setIndex {
            sets[i].setIndex -= 1
            sets[i].updatedAt = nowMs()
        }
    }

    /// Replace the session copy only. Existing set identities, targets and completion survive edits.
    @discardableResult
    mutating func saveSessionExercise(_ draft: Exercise, in id: String, saveToPlan: Bool,
                                      now: EpochMs = nowMs()) -> Bool {
        guard let i = sessions.firstIndex(where: { $0.id == id && $0.isOpen && $0.dayId == draft.dayId }),
              !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        var list = sessionExercises(sessions[i])
        var ex = draft
        ex.updatedAt = now
        if let j = list.firstIndex(where: { $0.id == ex.id }) {
            let old = list[j]
            list[j] = ex
            for k in sets.indices where sets[k].sessionId == id && sets[k].exerciseId == ex.id {
                sets[k].exerciseName = ex.name
            }
            if old.warmup != ex.warmup {
                if ex.warmup != true { skipWarmups(id, exerciseId: ex.id) }
                else { seedWarmups(ex, sessionId: id, now: now) }
            }
        } else {
            list.append(ex)
            sets += newSets(for: ex, rows: ex.rows, sessionId: id, now: now)
            seedWarmups(ex, sessionId: id, now: now)
        }
        sessions[i].routine = list
        sessions[i].deferred = nil
        queuePlanSave(id, exerciseId: ex.id, enabled: saveToPlan, now: now)
        return true
    }

    private mutating func seedWarmups(_ ex: Exercise, sessionId: String, now: EpochMs) {
        guard ex.warmup == true else { return }
        let existing = warmups(of: sessionId).filter { $0.exerciseId == ex.id }.map(\.setIndex)
        let added = newSets(for: ex, rows: ex.warmupPlan, sessionId: sessionId, now: now)
            .filter { !existing.contains($0.setIndex) }
        warmups = (warmups ?? []) + added
    }

    mutating func queuePlanSave(_ id: String, exerciseId: String, enabled: Bool, now: EpochMs = nowMs()) {
        guard let i = sessions.firstIndex(where: { $0.id == id && $0.isOpen }) else { return }
        var selected = (sessions[i].saveExerciseIDs ?? []).filter { $0 != exerciseId }
        if enabled { selected.append(exerciseId) }
        sessions[i].saveExerciseIDs = selected
        sessions[i].updatedAt = now
    }

    mutating func removeExerciseFromSession(_ sessionId: String, exerciseId: String) {
        guard let i = sessions.firstIndex(where: { $0.id == sessionId && $0.isOpen }),
              !(sets(of: sessionId) + warmups(of: sessionId)).contains(where: { $0.exerciseId == exerciseId && $0.isDone }) else { return }
        let remaining = sessionExercises(sessions[i]).filter { $0.id != exerciseId }
        sessions[i].routine = remaining
        sessions[i].deferred = nil
        queuePlanSave(sessionId, exerciseId: exerciseId, enabled: false)
        sets.removeAll { $0.sessionId == sessionId && $0.exerciseId == exerciseId }
        warmups?.removeAll { $0.sessionId == sessionId && $0.exerciseId == exerciseId }
    }

    mutating func reorderSession(_ id: String, ids: [String], now: EpochMs = nowMs()) {
        guard let i = sessions.firstIndex(where: { $0.id == id && $0.isOpen }) else { return }
        let list = sessionExercises(sessions[i])
        guard ids.count == list.count, Set(ids) == Set(list.map(\.id)) else { return }
        sessions[i].routine = ids.compactMap { key in list.first { $0.id == key } }
        sessions[i].deferred = nil
        sessions[i].updatedAt = now
    }

    mutating func discardSession(_ id: String) {
        guard sessions.contains(where: { $0.id == id && $0.isOpen }) else { return }
        sets.removeAll { $0.sessionId == id }
        warmups?.removeAll { $0.sessionId == id }
        sessions.removeAll { $0.id == id }
    }

    /// Remove a finished workout from History and the coach. The Plan's loads stay as they are.
    mutating func deleteSession(_ id: String, now: EpochMs = nowMs()) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[i].deleted = true
        sessions[i].updatedAt = now
    }

    /// "Do later": push an exercise to the end of this workout only. The Plan's order doesn't change.
    mutating func deferExercise(_ sessionId: String, exerciseId: String, now: EpochMs = nowMs()) {
        guard let i = sessions.firstIndex(where: { $0.id == sessionId }) else { return }
        sessions[i].deferred = (sessions[i].deferred ?? []).filter { $0 != exerciseId } + [exerciseId]
        sessions[i].updatedAt = now
    }

    /// For old backups, recover removed exercises from their logged sets.
    func sessionExercises(_ session: Session) -> [Exercise] {
        var all = session.routine ?? []
        if session.routine == nil {
            let logged = sets(of: session.id)
            let ids = Set(logged.map(\.exerciseId))
            all = exercises(of: session.dayId).filter { ids.contains($0.id) }
            for st in logged where !all.contains(where: { $0.id == st.exerciseId }) {
                all.append(Exercise(id: st.exerciseId, dayId: session.dayId, order: all.count + 1,
                                    name: st.exerciseName, sets: 1, weight: st.weight, reps: st.reps, updatedAt: st.updatedAt))
            }
        }
        guard let later = session.deferred, !later.isEmpty else { return all }
        return all.filter { !later.contains($0.id) }
            + later.compactMap { id in all.first { $0.id == id } }
    }

    /// Editing a template while a session is minimized should not silently overwrite it on finish.
    func conflictingPlanEdits(_ session: Session) -> Bool {
        let requested = session.saveExerciseIDs ?? []
        return exercises(of: session.dayId).contains {
            $0.updatedAt > session.startedAt && (requested.contains($0.id) || session.saveOrder == true)
        }
    }

    /// Only explicitly selected exercises are copied. Removing an exercise never deletes its template.
    mutating func finishSession(_ id: String, allowOverwrite: Bool = false, now: EpochMs = nowMs()) {
        guard let si = sessions.firstIndex(where: { $0.id == id && $0.isOpen }) else { return }
        let session = sessions[si]
        let list = sessionExercises(session)
        let before = exercises.filter { $0.dayId == session.dayId }
        if day(session.dayId) != nil && (allowOverwrite || !conflictingPlanEdits(session)) {
            for var ex in list where session.saveExerciseIDs?.contains(ex.id) == true {
                let working = sets(of: id).filter { $0.exerciseId == ex.id }.sorted { $0.setIndex < $1.setIndex }
                var rows = working.map { st in
                    if !st.isDone, ex.rows.indices.contains(st.setIndex) { return ex.rows[st.setIndex] }
                    return SetRow(weight: st.weight, reps: st.reps)
                }
                if session.deload == true, ex.rows.count >= 3 { rows.append(contentsOf: ex.rows.suffix(1)) }
                guard let first = rows.first else { continue }
                ex.setRows = rows
                ex.sets = rows.count
                ex.weight = first.weight
                ex.reps = first.reps
                var warm = ex.warmupPlan
                for st in warmups(of: id) where st.exerciseId == ex.id && st.isDone && warm.indices.contains(st.setIndex) {
                    warm[st.setIndex] = SetRow(weight: st.weight, reps: st.reps)
                    ex.warmupRows = warm
                }
                savePlanExercise(ex, now: now)
            }
            if session.saveOrder == true {
                let present = exercises(of: session.dayId).map(\.id)
                var ordered = list.map(\.id).filter { present.contains($0) }.makeIterator()
                let ids = present.map { key in list.contains { $0.id == key } ? (ordered.next() ?? key) : key }
                reorderPlan(session.dayId, ids: ids, now: now)
            }
        }
        let after = exercises.filter { $0.dayId == session.dayId }
        if before != after {
            sessions[si].planChange = .init(before: before.filter { !after.contains($0) },
                                            after: after.filter { !before.contains($0) })
        }
        sessions[si].finishedAt = now
        sessions[si].durationSec = ((now - session.startedAt) / 1000).rounded()
        sessions[si].updatedAt = now
    }

    /// Undo a finish (the post-finish "Undo" action).
    mutating func reopenSession(_ id: String, now: EpochMs = nowMs()) {
        guard let i = sessions.firstIndex(where: { $0.id == id }), !sessions[i].isDeleted else { return }
        // Never roll back a newer manual edit when reopening a saved session.
        if let change = sessions[i].planChange {
            for saved in change.after where exercises.first(where: { $0.id == saved.id }) == saved {
                if let original = change.before.first(where: { $0.id == saved.id }) {
                    if let j = exercises.firstIndex(where: { $0.id == saved.id }) { exercises[j] = original }
                } else { exercises.removeAll { $0.id == saved.id } }
            }
            sessions[i].planChange = nil
        }
        sessions[i].finishedAt = nil
        sessions[i].durationSec = nil
        sessions[i].updatedAt = now
    }

    // MARK: Days

    mutating func updateDay(_ id: Int, name: String? = nil, focus: String? = nil, now: EpochMs = nowMs()) {
        guard let i = days.firstIndex(where: { $0.id == id }) else { return }
        if let name { days[i].name = name }
        if let focus { days[i].focus = focus }
        days[i].updatedAt = now
    }

    mutating func archiveDay(_ id: Int, _ archived: Bool, now: EpochMs = nowMs()) {
        guard let i = days.firstIndex(where: { $0.id == id }) else { return }
        days[i].archived = archived
        days[i].updatedAt = now
    }

    @discardableResult
    mutating func addDay(now: EpochMs = nowMs()) -> Int {
        let id = max(days.map(\.id).max() ?? 0, sessions.map(\.dayId).max() ?? 0) + 1
        let order = (days.map(\.rank).max() ?? 0) + 1
        days.append(Day(id: id, order: order, name: "New day", focus: "", updatedAt: now))
        return id
    }

    /// Move a day one slot earlier (-1) or later (+1), renumbering every order to 1…n.
    mutating func moveDay(_ id: Int, _ dir: Int, now: EpochMs = nowMs()) {
        var ordered = sortedDays
        guard let idx = ordered.firstIndex(where: { $0.id == id }), ordered.indices.contains(idx + dir) else { return }
        ordered.swapAt(idx, idx + dir)
        for (i, d) in ordered.enumerated() where d.order != i + 1 {
            if let j = days.firstIndex(where: { $0.id == d.id }) {
                days[j].order = i + 1
                days[j].updatedAt = now
            }
        }
    }

    /// Delete a day and its exercises. Past sessions keep their snapshots.
    mutating func deleteDay(_ id: Int) {
        exercises.removeAll { $0.dayId == id }
        days.removeAll { $0.id == id }
        programWeeks = programWeeks?.map { week in
            var copy = week
            for index in copy.slots.indices where copy.slots[index].liftDayId == id {
                copy.slots[index].liftDayId = nil
                copy.updatedAt = nowMs()
            }
            return copy
        }
    }

    // MARK: Exercises

    mutating func savePlanExercise(_ draft: Exercise, now: EpochMs = nowMs()) {
        guard day(draft.dayId) != nil, !draft.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var ex = draft
        ex.updatedAt = now
        if let i = exercises.firstIndex(where: { $0.id == ex.id }) {
            ex.order = exercises[i].order
            exercises[i] = ex
        } else {
            ex.order = (exercises(of: ex.dayId).map(\.order).max() ?? 0) + 1
            exercises.append(ex)
        }
    }

    mutating func reorderPlan(_ dayId: Int, ids: [String], now: EpochMs = nowMs()) {
        let list = exercises(of: dayId)
        guard ids.count == list.count, Set(ids) == Set(list.map(\.id)) else { return }
        for (index, key) in ids.enumerated() {
            updateExercise(key, now: now) { $0.order = index + 1 }
        }
    }


    mutating func updateExercise(_ id: String, now: EpochMs = nowMs(), _ change: (inout Exercise) -> Void) {
        guard let i = exercises.firstIndex(where: { $0.id == id }) else { return }
        change(&exercises[i])
        exercises[i].updatedAt = now
    }

    /// Replace an exercise's per-set rows, keeping the first-set fallback fields in step.
    mutating func setRows(_ id: String, _ rows: [SetRow], now: EpochMs = nowMs()) {
        guard !rows.isEmpty else { return }
        updateExercise(id, now: now) {
            $0.setRows = rows
            $0.sets = rows.count
            $0.weight = rows[0].weight
            $0.reps = rows[0].reps
        }
    }

    mutating func deleteExercise(_ id: String) {
        exercises.removeAll { $0.id == id }
    }

    mutating func moveExercise(_ id: String, _ dir: Int, now: EpochMs = nowMs()) {
        guard let ex = exercises.first(where: { $0.id == id }) else { return }
        var siblings = exercises(of: ex.dayId)
        guard let idx = siblings.firstIndex(where: { $0.id == id }), siblings.indices.contains(idx + dir) else { return }
        siblings.swapAt(idx, idx + dir)
        for (i, e) in siblings.enumerated() where e.order != i + 1 {
            updateExercise(e.id, now: now) { $0.order = i + 1 }
        }
    }

    // MARK: Program

    mutating func updateProgramWeek(_ week: ProgramWeek, now: EpochMs = nowMs()) {
        var w = week
        w.updatedAt = now
        var list = programWeeks ?? []
        if let i = list.firstIndex(where: { $0.id == w.id }) { list[i] = w } else { list.append(w) }
        programWeeks = list
    }

    /// Append a copy of a week after the last one. Returns the new week's id.
    @discardableResult
    mutating func duplicateProgramWeek(_ sourceId: Int, now: EpochMs = nowMs()) -> Int? {
        let list = weeks
        guard let source = list.first(where: { $0.id == sourceId }), let last = list.last else { return nil }
        var copy = source
        copy.id = last.id + 1
        copy.startDate = DateKey.addDays(last.startDate, 7)
        copy.updatedAt = now
        programWeeks = (programWeeks ?? []) + [copy]
        return copy.id
    }

    /// Re-anchor the whole program so week 1 starts on `startMonday`.
    mutating func setProgramStart(_ startMonday: String, now: EpochMs = nowMs()) {
        guard let first = weeks.first?.id else { return }
        programWeeks = (programWeeks ?? []).map { w in
            var w = w
            w.startDate = DateKey.addDays(startMonday, (w.id - first) * 7)
            w.updatedAt = now
            return w
        }
    }
}
