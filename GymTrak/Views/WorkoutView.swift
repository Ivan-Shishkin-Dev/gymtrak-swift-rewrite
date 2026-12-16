import SwiftUI

/// The live workout. "Set" shows one set at a time with big +/− controls; "All" lists every exercise
/// as a checklist. Hold an exercise to drag it.
struct WorkoutView: View {
    @Environment(Store.self) private var store
    @Environment(RestTimer.self) private var rest
    @Environment(AppNav.self) private var nav
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    @State private var mode = Mode.current
    @State private var confirmFinish = false
    @State private var confirmDiscard = false
    @State private var loadTarget: SetEdit?
    @State private var repsTarget: SetEdit?
    @State private var editing: Exercise?
    @State private var historyTarget: Exercise?
    @State private var removal: Removal?
    @State private var tick = 0
    @State private var stepTick = 0
    @State private var undo: [WorkoutCheckpoint] = []
    @FocusState private var input: String?
    @ScaledMetric(relativeTo: .largeTitle) private var numeral: CGFloat = 52
    @ScaledMetric(relativeTo: .title) private var nameSize: CGFloat = 30
    /// One point at body size, so the checklist's numbers and columns grow with the text.
    @ScaledMetric(relativeTo: .body) private var pt: CGFloat = 1

    enum Mode: String, CaseIterable { case current = "Set", all = "All" }
    enum Removal: Sendable { case exercise(Exercise), set(WorkoutSet) }
    struct SetEdit: Identifiable { let row: WorkoutSet; let ex: Exercise; var id: String { row.id } }

    var body: some View {
        if let session = store.db.openLift() {
            let db = store.db
            let working = db.sets(of: session.id)
            let pending = db.pendingItems(session)
            let done = working.filter(\.isDone).count
            let finished = !working.isEmpty && done == working.count
            let name = session.dayNameSnapshot ?? db.day(session.dayId)?.name ?? "Workout"
            NavigationStack {
                Group {
                    if mode == .current {
                        current(session, pending: pending)
                    } else {
                        all(session, active: pending.first?.set.id)
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    header(done: done, total: working.count)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if input == nil {
                        VStack(spacing: 0) {
                            if rest.isActive { RestBar() }
                            actions(session, active: mode == .current ? pending.first : nil, finished: finished)
                        }
                        .background(Page.bg)
                    } else {
                        HStack {
                            if rest.isActive {
                                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                    Label(fmtClock(rest.remaining(at: ctx.date)), systemImage: "timer").monospacedDigit()
                                }
                            }
                            Spacer()
                            Button("Done") { input = nil }.buttonStyle(ControlButtonStyle(prominent: true))
                        }.padding(.horizontal, Page.gutter).padding(.vertical, 8).background(Page.bg)
                    }
                }
                .background(Page.bg).foregroundStyle(Page.text, Page.secondary)
                .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(Page.bg, for: .navigationBar)
                .toolbarBackgroundVisibility(.visible, for: .navigationBar)
                .toolbar { toolbar(session, name: name, active: pending.first?.ex, done: done, total: working.count) }
            }
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true; RestTimer.requestPermission() }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .sheet(item: $editing) { ex in
                ExerciseEditorView(ex, isNew: !db.sessionExercises(session).contains { $0.id == ex.id },
                                   live: true, saveToPlan: session.saveExerciseIDs?.contains(ex.id) == true) { draft, save in
                    change("exercise") { $0.saveSessionExercise(draft, in: session.id, saveToPlan: save) }
                    mode = .all
                }
            }
            .sheet(item: $historyTarget) { ex in NavigationStack { ExerciseHistoryView(ex: ex) } }
            .sheet(item: $loadTarget) { t in
                LoadEditorSheet(title: t.ex.name, loadType: t.ex.effectiveLoadType, initial: t.row.weight) { w in
                    change("weight") { $0.updateSetLoad(t.id, weight: w, reps: t.row.reps) }
                }
            }
            .sheet(item: $repsTarget) { t in
                RepsEditorSheet(title: t.ex.name, initial: t.row.reps) { r in
                    change("reps") { $0.updateSetLoad(t.id, weight: t.row.weight, reps: r) }
                }
            }
            .confirmationDialog("Finish \(name)?", isPresented: $confirmFinish, titleVisibility: .visible) {
                if db.conflictingPlanEdits(session) {
                    Button("Finish without plan changes") { finish(session) }
                    Button("Overwrite newer plan edits", role: .destructive) { finish(session, allowOverwrite: true) }
                } else {
                    Button("Finish workout") { finish(session) }
                }
                Button("Keep going", role: .cancel) {}
            } message: {
                Text("\(done) of \(working.count) sets done. \(saveSummary(session))")
            }
            .confirmationDialog("Discard this workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard workout", role: .destructive) {
                    rest.stop()
                    store.mutate { $0.discardSession(session.id) }
                    dismiss()
                }
            } message: { Text("All logged sets and pending changes will be lost. Your plan stays unchanged.") }
            .confirmationDialog("Remove from this workout?", isPresented: .presenting($removal),
                                titleVisibility: .visible, presenting: removal) { item in
                Button("Remove", role: .destructive) {
                    switch item {
                    case .exercise(let ex): change("remove exercise") { $0.removeExerciseFromSession(session.id, exerciseId: ex.id) }
                    case .set(let row): change("remove set") { $0.removeSet(row.id) }
                    }
                }
            } message: { _ in Text("Your saved plan stays unchanged unless you save this exercise on finish.") }
            .sensoryFeedback(.success, trigger: tick)
            .sensoryFeedback(.impact(weight: .light), trigger: stepTick)
        } else { Page.bg.ignoresSafeArea().onAppear { dismiss() } }
    }

    private func saveSummary(_ session: Session) -> String {
        var names = store.db.sessionExercises(session).filter { session.saveExerciseIDs?.contains($0.id) == true }.map(\.name)
        if session.saveOrder == true { names.append("exercise order") }
        if store.db.conflictingPlanEdits(session) { return "Your plan changed during this workout. Review before replacing " + names.joined(separator: ", ") + "." }
        return names.isEmpty ? "Your plan stays unchanged." : "Save to plan on finish: " + names.joined(separator: ", ") + "."
    }

    @ToolbarContentBuilder
    private func toolbar(_ session: Session, name: String, active: Exercise?, done: Int, total: Int) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Minimize workout", systemImage: "chevron.down") { dismiss() }
        }
        ToolbarItem(placement: .principal) {
            VStack(spacing: 0) {
                Text(name).font(.headline).foregroundStyle(Page.text)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("\(fmtClock(ctx.date.timeIntervalSince1970 - session.startedAt / 1000)) · \(done) of \(total) sets")
                        .font(.caption).foregroundStyle(Page.secondary).monospacedDigit()
                }
            }.lineLimit(1)
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if let active { Button("Add set to \(active.name)", systemImage: "plus") { addSet(session, active) } }
                Button("Add exercise", systemImage: "plus") { editing = .draft(session.dayId) }
                Button("Start rest timer", systemImage: "timer") { rest.start() }
                Toggle("Save order to plan on finish", systemImage: "bookmark", isOn: Binding(get: { session.saveOrder == true }, set: { value in
                    change("save order") { db in
                        if let i = db.sessions.firstIndex(where: { $0.id == session.id }) {
                            db.sessions[i].saveOrder = value
                            db.sessions[i].updatedAt = nowMs()
                        }
                    }
                }))
                Divider()
                Button("Discard workout", systemImage: "trash", role: .destructive) { confirmDiscard = true }
            } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Workout options")
        }
    }

    private func header(done: Int, total: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Page.divider)
                    Capsule().fill(Theme.lift).frame(width: geo.size.width * Double(done) / Double(max(total, 1)))
                }
            }
            .frame(height: 3).animation(.snappy, value: done)
            .accessibilityElement().accessibilityLabel("Working sets").accessibilityValue("\(done) of \(total)")
            HStack(spacing: 8) {
                ForEach(Mode.allCases, id: \.self) { m in
                    Button { input = nil; mode = m } label: { pill(m.rawValue, on: mode == m) }
                        .buttonStyle(PressStyle()).accessibilityAddTraits(mode == m ? .isSelected : [])
                }
                Spacer(minLength: 0)
                if !undo.isEmpty {
                    Button {
                        input = nil
                        if let previous = undo.popLast() {
                            store.mutate { previous.restore(in: &$0) }
                            if previous.startedTimer { rest.stop() }
                        }
                    } label: { pill("Undo", icon: "arrow.uturn.backward") }
                    .buttonStyle(PressStyle()).accessibilityLabel("Undo \(undo.last?.label ?? "change")")
                }
            }
        }
        .padding(.horizontal, Page.gutter).padding(.bottom, 4).background(Page.bg)
    }

    /// A small pill button's face. A little room around it takes the tap too.
    private func pill(_ title: String, icon: String? = nil, on: Bool = false) -> some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.footnote.weight(.semibold)) }
            Text(title).lineLimit(1)
        }
        .font(.subheadline.weight(on ? .semibold : .regular))
        .padding(.horizontal, 12).padding(.vertical, 6)
        .controlSurface(Capsule(), on: on)
        .frame(minHeight: 44).contentShape(Rectangle())
    }

    private var line: some View { Rectangle().fill(Page.divider).frame(height: 1) }

    private func actions(_ session: Session, active: WorkoutItem?, finished: Bool) -> some View {
        HStack(spacing: 10) {
            if let active {
                PrimaryButton(title: "Done", icon: "checkmark") { toggle(active.set, ex: active.ex) }
            } else if !finished && mode == .current {
                PrimaryButton(title: "Add exercise", icon: "plus") { editing = .draft(session.dayId) }
            }
            PrimaryButton(title: "Finish", icon: "flag.checkered", muted: !finished) {
                if finished && (session.saveExerciseIDs ?? []).isEmpty && session.saveOrder != true { finish(session) }
                else { confirmFinish = true }
            }.frame(maxWidth: finished || (active == nil && mode == .all) ? .infinity : 130)
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .padding(.horizontal, Page.gutter).padding(.vertical, 10)
        .overlay(alignment: .top) { line }
    }

    @ViewBuilder private func current(_ session: Session, pending: [WorkoutItem]) -> some View {
        if let active = pending.first {
            let ex = active.ex, row = active.set
            let source = active.warmup ? store.db.warmups(of: session.id) : store.db.sets(of: session.id)
            let list = source.filter { $0.exerciseId == ex.id }.sorted { $0.setIndex < $1.setIndex }
            let index = list.firstIndex { $0.id == row.id } ?? 0
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(ex.name).font(.system(size: nameSize, weight: .bold)).foregroundStyle(Page.text)
                                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                            Spacer(minLength: 0)
                            // Machine taken: push this exercise to the end of today's workout.
                            if pending.contains(where: { $0.ex.id != ex.id }) {
                                Button { change("move to end") { $0.deferExercise(session.id, exerciseId: ex.id) } } label: { pill("Later") }
                                    .buttonStyle(PressStyle()).accessibilityLabel("Later · move to end")
                                    .accessibilityHint("Moves this exercise to the end of this workout.")
                            }
                        }
                        if let note = ex.note, !note.isEmpty { Text(note).font(.subheadline).foregroundStyle(Page.secondary) }
                        HStack(spacing: 10) {
                            Text("\(active.warmup ? "Warm-up" : "Set") \(index + 1) of \(list.count)").foregroundStyle(Page.secondary)
                                .lineLimit(1).layoutPriority(1)
                            setDots(list, current: row.id, ex: ex)
                            if active.warmup {
                                Spacer(minLength: 0)
                                Button { change("skip warm-ups") { $0.skipWarmups(session.id, exerciseId: ex.id) } } label: { pill("Skip warm-ups") }
                                    .buttonStyle(PressStyle()).layoutPriority(1)
                                    .accessibilityHint("Skips remaining warm-ups for this exercise only.")
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        if !active.warmup { coachRows(ex, setIndex: index) }
                        PropertyRow(icon: "arrow.turn.down.right", label: "Next") {
                            if let next = pending.dropFirst().first {
                                let load = "\(next.set.weight.isEmpty ? "—" : next.set.weight) × \(bareReps(next.set.reps))"
                                Text(next.ex.id == ex.id ? load : "\(next.ex.name) · \(load)")
                            } else { Text("Last set") }
                        }
                    }
                    VStack(spacing: 0) {
                        line
                        values(row, ex: ex, reps: false)
                        if let plates = plateLine(row.weight, type: ex.effectiveLoadType) {
                            Text("\(plates) lb").font(.caption).foregroundStyle(Page.secondary).padding(.bottom, 8)
                        }
                        line
                        values(row, ex: ex, reps: true)
                        line
                        if !active.warmup && index == 0 { rirRow(row); line }
                    }
                }
                .padding(.horizontal, Page.gutter).padding(.vertical, 16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(row.id)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                        removal: .move(edge: .leading).combined(with: .opacity)))
            }
            .animation(.snappy(duration: 0.28), value: row.id)
            .scrollDismissesKeyboard(.interactively)
        } else {
            let empty = store.db.sets(of: session.id).isEmpty
            VStack(alignment: .leading, spacing: 6) {
                Text(empty ? "No exercises yet." : "All done.").font(.system(size: nameSize, weight: .bold)).foregroundStyle(Page.text)
                Text(empty ? "Add one to start." : "Review your sets in All, or tap Finish.").foregroundStyle(Page.secondary)
                if !empty {
                    Button { editing = .draft(session.dayId) } label: { pill("Add exercise", icon: "plus") }
                        .buttonStyle(PressStyle()).padding(.top, 8)
                }
            }
            .padding(Page.gutter)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// One dot per set: filled when done, ringed for the current one. Tap a done dot to undo it.
    private func setDots(_ sets: [WorkoutSet], current: String, ex: Exercise) -> some View {
        HStack(spacing: 0) {
            ForEach(sets) { s in
                Button { toggle(s, ex: ex) } label: {
                    Circle().fill(s.isDone ? Page.text : Page.divider).frame(width: 8, height: 8)
                        .overlay(Circle().stroke(Page.text, lineWidth: 1.5).frame(width: 13, height: 13).opacity(s.id == current ? 1 : 0))
                        .frame(minWidth: 14, maxWidth: 24, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(!s.isDone)
                .accessibilityLabel(s.isDone ? "Undo set \(s.setIndex + 1)" : s.id == current ? "Current set" : "Set \(s.setIndex + 1)")
            }
        }
    }

    private func values(_ row: WorkoutSet, ex: Exercise, reps: Bool) -> some View {
        let type = ex.effectiveLoadType
        // "105 lb" shows as a big "105" with "lb" underneath.
        let pounds = !reps && row.weight.hasSuffix(" lb")
        let label = reps ? "Reps" : pounds ? "lb" : type.valueLabel(for: row.weight)
        let canStep = reps ? (bareReps(row.reps).isEmpty || Int(bareReps(row.reps)) != nil) : type != .free
        let simple = reps || type == .weight || type == .dumbbell
        let key = row.id + label
        let value = reps ? bareReps(row.reps) : (simple ? DraftRow(.init(weight: row.weight, reps: row.reps), type: type).load : pounds ? String(row.weight.dropLast(3)) : row.weight)
        return HStack(spacing: 8) {
            stepButton(-1, label, enabled: canStep) { step(row, ex: ex, reps: reps, direction: -1) }
            VStack(spacing: 0) {
                if simple {
                    TextField(value.isEmpty ? "0" : value, text: Binding(get: { input == key ? typed : value }, set: { text in
                        // Closing the keypad sends the text once more, which would put back what Undo just reversed.
                        guard text != typed else { return }
                        let unchanged = typed.isEmpty && text == value // opening the keypad sends the old number
                        typed = text
                        if unchanged { return }
                        guard let amount = Double(text.replacingOccurrences(of: ",", with: ".")),
                              amount >= 0, amount < 100000, !reps || Int(text) != nil else { return }
                        change(reps ? "reps" : "weight", merge: key) {
                            $0.updateSetLoad(row.id, weight: reps ? row.weight : "\(fmtNum(amount)) lb",
                                             reps: reps ? repsToken(text) : row.reps)
                        }
                    }))
                    .focused($input, equals: key)
                    .onChange(of: input) { _, new in if new == key { typed = "" } }
                    .keyboardType(reps ? .numberPad : .decimalPad).multilineTextAlignment(.center)
                    .background(Page.fill.opacity(input == key ? 1 : 0), in: RoundedRectangle(cornerRadius: Page.controlRadius, style: .continuous))
                    .accessibilityLabel(reps ? "Reps" : "Weight, \(label)").accessibilityValue(value)
                } else {
                    Button { loadTarget = .init(row: row, ex: ex) } label: {
                        Text(value.isEmpty ? "—" : value).lineLimit(1).foregroundStyle(Page.text)
                            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(PressStyle()).accessibilityLabel("Edit \(label), \(value)")
                }
                Text(label).font(.footnote).foregroundStyle(Page.secondary)
            }
            .font(.number(numeral, weight: .bold)).minimumScaleFactor(0.55)
            .frame(maxWidth: .infinity)
            stepButton(1, label, enabled: canStep) { step(row, ex: ex, reps: reps, direction: 1) }
        }.padding(.vertical, 14)
    }

    @State private var typed = ""

    private func stepButton(_ direction: Int, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            IconControl(systemName: direction < 0 ? "minus" : "plus", size: 52)
        }.buttonStyle(PressStyle()).buttonRepeatBehavior(.enabled).disabled(!enabled)
        .accessibilityLabel("\(direction < 0 ? "Decrease" : "Increase") \(label)")
    }

    @ViewBuilder private func coachRows(_ ex: Exercise, setIndex: Int) -> some View {
        let db = store.db
        if let session = db.openLift() {
            let a = CoachCache.shared.advice(db, for: ex, deload: session.deload ?? false, today: session.slotDate)
            let tip = db.liveTip(sessionId: session.id, ex: ex)
            if let last = db.lastTime(for: ex, setIndex: setIndex, before: session.slotDate) {
                PropertyRow(icon: "clock.arrow.circlepath", label: "Last time") { Text(last) }
            }
            PropertyRow(icon: a.icon.replacingOccurrences(of: ".fill", with: ""), label: "Shoot for") {
                Text(a.target(forSet: setIndex)).fontWeight(.semibold)
            }
            if let tip {
                PrimaryButton(title: tip.text, icon: tip.steps > 0 ? "arrow.up" : "arrow.down", muted: true) {
                    change("coach adjustment") { $0.shiftSets(tip.setIds, ex: ex, steps: tip.steps) }
                }
                .padding(.top, 8)
                .transition(.opacity)
            }
        }
    }

    /// How many more reps the top set had in it. The coach uses it to pace weight jumps.
    private func rirRow(_ st: WorkoutSet) -> some View {
        let layout = size >= .xLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        return layout {
            Text("Reps left").foregroundStyle(Page.secondary).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { n in
                    let on = st.rir == n
                    Button {
                        change("reps left") { $0.setRIR(st.id, on ? nil : n) }
                        stepTick += 1
                    } label: {
                        Text(n == 3 ? "3+" : "\(n)")
                            .font(.subheadline.weight(on ? .semibold : .regular)).monospacedDigit()
                            .frame(minWidth: 44, minHeight: 32)
                            .controlSurface(Capsule(), on: on)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(n == 3 ? "3 or more reps left" : "\(n) reps left")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 8)
    }

    private func all(_ session: Session, active: String?) -> some View {
        let list = store.db.sessionExercises(session)
        let items = store.db.workoutItems(session)
        return List {
            ForEach(Array(list.enumerated()), id: \.element.id) { index, ex in
                let rows = items.filter { $0.ex.id == ex.id }
                let count = rows.filter { !$0.warmup }.count
                let advice = CoachCache.shared.advice(store.db, for: ex, deload: session.deload ?? false, today: session.slotDate)
                VStack(alignment: .leading, spacing: 0) {
                    line.padding(.bottom, 12)
                    HStack(alignment: .firstTextBaseline) {
                        Text(ex.name).font(.title3.bold()).foregroundStyle(Page.text)
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        options(ex, session: session, index: index, count: list.count,
                                logged: rows.contains { $0.set.isDone })
                            .padding(.trailing, -6) // line the circle up with the page edge
                    }
                    Text("Shoot for \(advice.target)").font(.subheadline).foregroundStyle(Page.secondary)
                    if session.saveExerciseIDs?.contains(ex.id) == true {
                        Label("Saves to plan on finish", systemImage: "bookmark.fill")
                            .font(.caption).foregroundStyle(Page.secondary).padding(.top, 4)
                    }
                    VStack(spacing: 0) {
                        ForEach(rows, id: \.set.id) { item in
                            setRow(item, active: item.set.id == active, count: count)
                        }
                    }.padding(.vertical, 6)
                    Button { addSet(session, ex) } label: { pill("Add set", icon: "plus") }
                        .buttonStyle(PressStyle()).accessibilityLabel("Add set to \(ex.name)")
                }
                .padding(.bottom, 16)
                .workoutRow()
            }
            .onMove { move(session, from: $0, to: $1) }
            VStack(alignment: .leading, spacing: 12) {
                line
                Button { editing = .draft(session.dayId) } label: { pill("Add exercise", icon: "plus") }
                    .buttonStyle(PressStyle())
            }
            .padding(.bottom, 16)
            .workoutRow()
        }
        .listStyle(.plain)
        .pageBackground()
    }

    private func options(_ ex: Exercise, session: Session, index: Int, count: Int, logged: Bool) -> some View {
        let selected = session.saveExerciseIDs?.contains(ex.id) == true
        return Menu {
            Button("Edit exercise", systemImage: "pencil") { editing = ex }
            Button("History", systemImage: "chart.line.uptrend.xyaxis") { historyTarget = ex }
            moveButtons(index: index, count: count) { move(session, from: IndexSet(integer: index), to: $0) }
            Divider()
            Button(selected ? "Keep in this workout only" : "Save to plan on finish",
                   systemImage: selected ? "bookmark.slash" : "bookmark") {
                change("save to plan") { $0.queuePlanSave(session.id, exerciseId: ex.id, enabled: !selected) }
            }
            Button(logged ? "Undo logged sets to remove" : "Remove from workout", systemImage: "trash", role: .destructive) {
                removal = .exercise(ex)
            }.disabled(logged)
        } label: { IconControl(systemName: "ellipsis", size: 32) }
        .buttonStyle(PressStyle()).accessibilityLabel("\(ex.name) options")
    }

    /// A to-do line: checkbox, set number, load and reps. Done sets are struck through.
    private func setRow(_ item: WorkoutItem, active: Bool, count: Int) -> some View {
        let st = item.set, ex = item.ex
        let number = st.setIndex + 1
        let label = "\(item.warmup ? "Warm-up" : "Set") \(number)"
        let check = Group {
            Button { toggle(st, ex: ex) } label: {
                HStack(spacing: 0) {
                    Image(systemName: st.isDone ? "checkmark.square.fill" : "square").font(.title3)
                        .foregroundStyle(st.isDone || active ? Page.text : Page.tertiary)
                        .frame(minWidth: 36 * pt, alignment: .leading)
                    Text(item.warmup ? "W\(number)" : "Set \(number)").lineLimit(1)
                        .foregroundStyle(item.warmup ? Page.tertiary : Page.secondary)
                        .frame(minWidth: 60 * pt, alignment: .leading)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel(st.isDone ? "Undo \(label)" : "Complete \(label)")
        }
        // Load takes the middle of the row and reps the right end, so both are easy to hit.
        let values = Group {
            Button { loadTarget = .init(row: st, ex: ex) } label: {
                Text(st.weight.isEmpty ? "—" : st.weight).font(.number(19 * pt)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(st.weight.isEmpty ? Page.secondary : Page.text)
                    .strikethrough(st.isDone, color: Page.secondary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.accessibilityLabel("\(label) weight, \(st.weight)")
            Button { repsTarget = .init(row: st, ex: ex) } label: {
                Text(st.reps.isEmpty ? "Reps" : st.reps).font(.number(17 * pt)).lineLimit(1)
                    .foregroundStyle(Page.secondary)
                    .strikethrough(st.isDone, color: Page.secondary)
                    .frame(minWidth: 64, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
            }.accessibilityLabel("\(label) reps, \(bareReps(st.reps))")
        }
        let menu = Group {
            if !item.warmup {
                Menu {
                    if st.setIndex == 0 {
                        Section("Reps left") {
                            Picker("Reps left", selection: Binding(get: { st.rir ?? -1 }, set: { n in
                                change("reps left") { $0.setRIR(st.id, n < 0 ? nil : n) }
                            })) {
                                Text("Not set").tag(-1)
                                ForEach(0..<4, id: \.self) { Text($0 == 3 ? "3+ left" : "\($0) left").tag($0) }
                            }
                        }
                    }
                    Button(st.isDone ? "Undo completion to remove" : "Remove set", systemImage: "minus.circle", role: .destructive) {
                        removal = .set(st)
                    }.disabled(st.isDone || count == 1)
                } label: {
                    Image(systemName: "ellipsis").font(.footnote.weight(.semibold)).foregroundStyle(Page.secondary)
                        .frame(width: 32, height: 44).padding(.leading, 12).contentShape(Rectangle())
                }
                .accessibilityLabel("\(ex.name) set \(number) options")
            } else {
                Color.clear.frame(width: 44, height: 1).accessibilityHidden(true)
            }
        }
        return Group {
            if size.isAccessibilitySize {
                VStack(spacing: 0) {
                    HStack(spacing: 0) { check; Spacer(minLength: 0); menu }
                    HStack(spacing: 0) { values }
                }
            } else {
                HStack(spacing: 0) { check; values; menu }
            }
        }
        .buttonStyle(PressStyle())
        .opacity(st.isDone ? 0.6 : 1)
        .background {
            if active { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Page.fill).padding(.horizontal, -8) }
        }
    }

    private func move(_ session: Session, from: IndexSet, to: Int) {
        var ids = store.db.sessionExercises(session).map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        change("reorder") { $0.reorderSession(session.id, ids: ids) }
    }

    private func addSet(_ session: Session, _ ex: Exercise) {
        change("add set") { $0.addSetToSession(session.id, exerciseId: ex.id) }
    }

    private func toggle(_ st: WorkoutSet, ex: Exercise) {
        let start = !st.isDone && RestTimer.autoStart
        change(st.isDone ? "uncheck" : "completed set", startedTimer: start) { $0.toggleSet(st.id) }
        if !st.isDone { tick += 1 }
        if start { rest.start(store.db.isWarmup(st.id) ? warmupRestSec : ex.restSeconds) }
        else if st.isDone { rest.stop() }
    }

    private func step(_ row: WorkoutSet, ex: Exercise, reps: Bool, direction: Int) {
        input = nil
        let load = GymTrak.stepLoad(row.weight, type: ex.effectiveLoadType, increment: ex.effectiveIncrement, direction: direction)
        let count = Int(bareReps(row.reps)) ?? 0
        change(reps ? "reps" : "weight") {
            $0.updateSetLoad(row.id, weight: reps ? row.weight : load ?? row.weight,
                              reps: reps ? "× \(max(0, min(count, 9999) + direction))" : row.reps)
        }
        stepTick += 1
    }

    private func change(_ label: String, merge: String? = nil, startedTimer: Bool = false, _ action: (inout Snapshot) -> Void) {
        guard let session = store.db.openLift() else { return }
        if merge == nil || undo.last?.merge != merge {
            undo.append(WorkoutCheckpoint(session, db: store.db, label: label, merge: merge, startedTimer: startedTimer))
            if undo.count > 20 { undo.removeFirst() }
        }
        store.mutate(action)
    }

    private func finish(_ session: Session, allowOverwrite: Bool = false) {
        rest.stop()
        store.mutate { $0.finishSession(session.id, allowOverwrite: allowOverwrite) }
        store.flush()
        nav.completed = (session.id, session.dayNameSnapshot ?? "Workout")
        dismiss()
    }
}

private extension View {
    /// A bare, page-colored list row lined up with the rest of the workout screen.
    func workoutRow() -> some View {
        listRowBackground(Page.bg).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: Page.gutter, bottom: 0, trailing: Page.gutter))
    }
}

/// Undo only this workout, never a change made in another tab.
struct WorkoutCheckpoint {
    let session: Session
    let sets: [WorkoutSet]
    let warmups: [WorkoutSet]
    let label: String
    let merge: String?
    let startedTimer: Bool

    init(_ session: Session, db: Snapshot, label: String, merge: String? = nil, startedTimer: Bool = false) {
        self.session = session
        sets = db.sets(of: session.id)
        warmups = db.warmups(of: session.id)
        self.label = label
        self.merge = merge
        self.startedTimer = startedTimer
    }

    func restore(in db: inout Snapshot) {
        guard let i = db.sessions.firstIndex(where: { $0.id == session.id && $0.isOpen }) else { return }
        db.sessions[i] = session
        db.sessions[i].updatedAt = nowMs()
        db.sets.removeAll { $0.sessionId == session.id }
        db.sets += sets
        db.warmups = (db.warmups ?? []).filter { $0.sessionId != session.id } + warmups
    }
}
