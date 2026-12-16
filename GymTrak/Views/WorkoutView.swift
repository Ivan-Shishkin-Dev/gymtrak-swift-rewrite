import SwiftUI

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
    @ScaledMetric(relativeTo: .largeTitle) private var numeral: CGFloat = 44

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
                    header(session, done: done, total: working.count)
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
                            Button("Done") { input = nil }.font(.headline).frame(minWidth: 54, minHeight: 44)
                        }.padding(.horizontal, Page.gutter).background(.regularMaterial)
                    }
                }
                .background(Page.bg)
                .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar(session) }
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

    @ToolbarContentBuilder private func toolbar(_ session: Session) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Minimize workout", systemImage: "chevron.down") { dismiss() }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button("Start rest timer", systemImage: "timer") { rest.start() }
                Button("Discard workout", systemImage: "trash", role: .destructive) { confirmDiscard = true }
            } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Workout options")
        }
    }

    private func header(_ session: Session, done: Int, total: Int) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Picker("Workout view", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented).frame(maxWidth: 160)
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    VStack(alignment: .trailing) {
                        Text("\(done)/\(total) sets").font(.subheadline.bold())
                        Text(fmtClock(ctx.date.timeIntervalSince1970 - session.startedAt / 1000))
                            .font(.caption).foregroundStyle(Page.secondary)
                    }.monospacedDigit()
                }
                Button {
                    input = nil
                    if let previous = undo.popLast() {
                        store.mutate { previous.restore(in: &$0) }
                        if previous.startedTimer { rest.stop() }
                    }
                } label: { Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44) }
                .accessibilityLabel("Undo \(undo.last?.label ?? "change")").disabled(undo.isEmpty)
            }
            ProgressView(value: Double(done), total: Double(max(1, total))).tint(Theme.lift)
                .accessibilityLabel("Working sets").accessibilityValue("\(done) of \(total)")
        }
        .padding(.horizontal, Page.gutter).padding(.bottom, 8).background(Page.bg)
    }

    private func actions(_ session: Session, active: WorkoutItem?, finished: Bool) -> some View {
        HStack(spacing: 10) {
            if let active {
                PrimaryButton(title: "Done", icon: "checkmark") { toggle(active.set, ex: active.ex) }
            } else if !finished {
                PrimaryButton(title: "Add exercise", icon: "plus") { editing = .draft(session.dayId) }
            }
            PrimaryButton(title: "Finish", icon: "flag.checkered", muted: !finished) {
                if finished && (session.saveExerciseIDs ?? []).isEmpty && session.saveOrder != true { finish(session) }
                else { confirmFinish = true }
            }.frame(maxWidth: finished ? .infinity : 128)
        }.padding(.horizontal, Page.gutter).padding(.vertical, 10)
    }

    @ViewBuilder private func current(_ session: Session, pending: [WorkoutItem]) -> some View {
        if let active = pending.first {
            let ex = active.ex, row = active.set
            let source = active.warmup ? store.db.warmups(of: session.id) : store.db.sets(of: session.id)
            let list = source.filter { $0.exerciseId == ex.id }.sorted { $0.setIndex < $1.setIndex }
            let index = list.firstIndex { $0.id == row.id } ?? 0
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(active.warmup ? "Warm-up" : "Set") \(index + 1) of \(list.count)")
                                .font(.caption.bold()).tracking(0.8).textCase(.uppercase).foregroundStyle(Theme.lift)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Theme.lift.opacity(0.11), in: Capsule())
                            Spacer(minLength: 8)
                            if pending.contains(where: { $0.ex.id != active.ex.id }) {
                                Button("Later", systemImage: "arrow.down.to.line") {
                                    change("move to end") { $0.deferExercise(session.id, exerciseId: ex.id) }
                                }
                                .font(.subheadline.weight(.medium)).foregroundStyle(Page.secondary)
                                .frame(minHeight: 44).accessibilityLabel("Later · move to end")
                                .accessibilityHint("Moves this exercise to the end of this workout.")
                            }
                        }
                        Text(ex.name).font(.title.bold()).foregroundStyle(Page.text)
                            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        if let note = ex.note, !note.isEmpty { Text(note).foregroundStyle(Page.secondary) }
                    }
                    VStack(spacing: 0) {
                        values(row, ex: ex, reps: false)
                        if let line = plateLine(row.weight, type: ex.effectiveLoadType) {
                            Text("\(line) lb").font(.caption).foregroundStyle(Page.secondary).padding(.bottom, 6)
                        }
                        Divider()
                        values(row, ex: ex, reps: true)
                        if !active.warmup && index == 0 { Divider(); rirRow(row) }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4).panel()

                    VStack(alignment: .leading, spacing: 0) {
                        if let next = pending.dropFirst().first {
                            HStack(spacing: 12) {
                                Image(systemName: "arrow.turn.down.right").foregroundStyle(Theme.lift)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(next.ex.id == ex.id
                                         ? "Next · \(next.warmup ? "Warm-up" : "Set") \(next.set.setIndex + 1)"
                                         : "Next · \(next.ex.name)")
                                        .font(.subheadline).foregroundStyle(Page.secondary)
                                    Text("\(next.set.weight) \(next.set.reps)").font(.headline.monospacedDigit())
                                }
                                Spacer(minLength: 0)
                                if active.warmup {
                                    Button("Skip warm-ups") {
                                        change("skip warm-ups") { $0.skipWarmups(session.id, exerciseId: ex.id) }
                                    }
                                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                                    .accessibilityHint("Skips remaining warm-ups for this exercise only.")
                                }
                            }.padding(.vertical, 12)
                        } else { Text("Last set").foregroundStyle(Page.secondary).padding(.vertical, 12) }
                        if !active.warmup {
                            Divider()
                            coachRows(ex, setIndex: index)
                        }
                    }.padding(.horizontal, 16).padding(.vertical, 4).panel()
                    HStack(spacing: 12) {
                        Button { addSet(session, ex) } label: {
                            Label("Add set", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .background(Page.fill, in: RoundedRectangle(cornerRadius: 14))
                        Button { editing = .draft(session.dayId) } label: {
                            Label("Add exercise", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 46)
                        }
                        .background(Page.fill, in: RoundedRectangle(cornerRadius: 14))
                    }.font(.subheadline.weight(.semibold)).tint(Page.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Page.gutter).padding(.top, 6).padding(.bottom, 18)
            }
            .id(row.id).scrollDismissesKeyboard(.interactively)
        } else {
            ContentUnavailableView {
                Label(store.db.sets(of: session.id).isEmpty ? "No exercises yet" : "All sets done", systemImage: "checkmark.circle")
            } description: {
                Text("Review your sets in All or finish this workout.")
            } actions: {
                if !store.db.sets(of: session.id).isEmpty {
                    Button("Add exercise") { editing = .draft(session.dayId) }
                }
            }
        }
    }

    private func values(_ row: WorkoutSet, ex: Exercise, reps: Bool) -> some View {
        let type = ex.effectiveLoadType
        let label = reps ? "Reps" : type.valueLabel(for: row.weight)
        let canStep = reps ? (bareReps(row.reps).isEmpty || Int(bareReps(row.reps)) != nil) : type != .free
        let simple = reps || type == .weight || type == .dumbbell
        let key = row.id + label
        let value = reps ? bareReps(row.reps) : (simple ? DraftRow(.init(weight: row.weight, reps: row.reps), type: type).load : row.weight)
        return HStack(spacing: 8) {
            stepButton(-1, label, enabled: canStep) { step(row, ex: ex, reps: reps, direction: -1) }
            VStack(spacing: 0) {
                if simple {
                    TextField(value.isEmpty ? "0" : value, text: Binding(get: { input == key ? typed : value }, set: { text in
                        typed = text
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
                    .accessibilityLabel(reps ? "Reps" : "Weight, \(label)").accessibilityValue(value)
                } else {
                    Button { loadTarget = .init(row: row, ex: ex) } label: {
                        Text(value.isEmpty ? "Enter" : value).frame(maxWidth: .infinity, minHeight: 44)
                    }.buttonStyle(.plain).accessibilityLabel("Edit \(label), \(value)")
                }
                Text(label).font(.subheadline.weight(.medium)).foregroundStyle(Page.secondary)
            }
            .font(.number(numeral, weight: .bold)).minimumScaleFactor(0.55)
            .frame(maxWidth: .infinity)
            stepButton(1, label, enabled: canStep) { step(row, ex: ex, reps: reps, direction: 1) }
        }.padding(.vertical, 10)
    }

    @State private var typed = ""

    private func stepButton(_ direction: Int, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: direction < 0 ? "minus" : "plus").font(.title3.bold())
                .frame(width: 52, height: 52).background(Page.raised, in: Circle())
        }.buttonRepeatBehavior(.enabled).disabled(!enabled)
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
            PropertyRow(icon: a.icon.replacingOccurrences(of: ".fill", with: ""), label: "Target") {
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
            Text("Reps left").font(.subheadline).foregroundStyle(Page.secondary).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(0..<4, id: \.self) { n in
                    let on = st.rir == n
                    Button {
                        change("reps left") { $0.setRIR(st.id, on ? nil : n) }
                        stepTick += 1
                    } label: {
                        Text(n == 3 ? "3+" : "\(n)")
                            .font(.subheadline.weight(on ? .semibold : .regular)).monospacedDigit()
                            .foregroundStyle(on ? Theme.onLift : Page.text)
                            .frame(minWidth: 44, minHeight: 36)
                            .background(on ? Theme.lift : Page.raised, in: Capsule())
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
            Section {
                ForEach(Array(list.enumerated()), id: \.element.id) { index, ex in
                    let rows = items.filter { $0.ex.id == ex.id }
                    let count = rows.filter { !$0.warmup }.count
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(String(format: "%02d", index + 1)).font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(Theme.lift).accessibilityHidden(true)
                            Text(ex.name).font(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            options(ex, session: session, index: index, count: list.count,
                                    logged: rows.contains { $0.set.isDone })
                        }
                        if session.saveExerciseIDs?.contains(ex.id) == true {
                            Label("Saves to plan on finish", systemImage: "bookmark.fill")
                                .font(.caption).foregroundStyle(Page.secondary)
                        }
                        let advice = CoachCache.shared.advice(store.db, for: ex, deload: session.deload ?? false, today: session.slotDate)
                        Text("Target  ·  \(advice.target)").font(.subheadline).foregroundStyle(Page.secondary).padding(.bottom, 6)
                        ForEach(rows, id: \.set.id) { item in
                            setRow(item, active: item.set.id == active, count: count)
                        }
                        Button("Add set", systemImage: "plus") { addSet(session, ex) }
                            .frame(minHeight: 44).accessibilityLabel("Add set to \(ex.name)")
                    }
                    .buttonStyle(.borderless)
                    .listRowBackground(Page.fill)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 4))
                }
                .onMove { move(session, from: $0, to: $1) }
            } header: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("This workout").eyebrow()
                    Toggle("Save order to plan on finish", isOn: Binding(get: { session.saveOrder == true }, set: { value in
                        change("save order") { db in
                            if let i = db.sessions.firstIndex(where: { $0.id == session.id }) {
                                db.sessions[i].saveOrder = value
                                db.sessions[i].updatedAt = nowMs()
                            }
                        }
                    })).textCase(nil).font(.subheadline).foregroundStyle(Page.text)
                }
            }
            if !items.isEmpty && active == nil {
                Button("Add exercise", systemImage: "plus") { editing = .draft(session.dayId) }
            }
        }
        .listRowSpacing(12)
        .environment(\.editMode, .constant(.active))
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
        } label: { Image(systemName: "ellipsis").foregroundStyle(Page.secondary).frame(width: 44, height: 44) }
        .accessibilityLabel("\(ex.name) options")
    }

    private func setRow(_ item: WorkoutItem, active: Bool, count: Int) -> some View {
        let st = item.set, ex = item.ex
        let number = st.setIndex + 1
        let label = "\(item.warmup ? "Warm-up" : "Set") \(number)"
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            Button { toggle(st, ex: ex) } label: {
                HStack(spacing: 5) {
                    Image(systemName: st.isDone ? "checkmark.circle.fill" : "circle")
                    Text(item.warmup ? "W\(number)" : "\(number)").font(.subheadline.weight(.medium))
                }.frame(minWidth: 54, minHeight: 44)
            }.tint(st.isDone || active ? Theme.lift : Page.secondary).accessibilityLabel(st.isDone ? "Undo \(label)" : "Complete \(label)")
            Button { loadTarget = .init(row: st, ex: ex) } label: {
                Text(st.weight.isEmpty ? "Load" : st.weight).frame(maxWidth: .infinity, minHeight: 44)
            }.accessibilityLabel("\(label) weight, \(st.weight)")
            Button { repsTarget = .init(row: st, ex: ex) } label: {
                Text(st.reps.isEmpty ? "Reps" : "\(bareReps(st.reps)) reps").font(.subheadline).frame(minWidth: 58, minHeight: 44)
            }.accessibilityLabel("\(label) reps, \(bareReps(st.reps))")
            if !item.warmup {
                Menu {
                    if st.setIndex == 0 {
                        Picker("Reps left", selection: Binding(get: { st.rir ?? -1 }, set: { n in
                            change("reps left") { $0.setRIR(st.id, n < 0 ? nil : n) }
                        })) {
                            Text("Not set").tag(-1)
                            ForEach(0..<4, id: \.self) { Text($0 == 3 ? "3+ left" : "\($0) left").tag($0) }
                        }
                    }
                    Button(st.isDone ? "Undo completion to remove" : "Remove set", systemImage: "minus.circle", role: .destructive) {
                        removal = .set(st)
                    }.disabled(st.isDone || count == 1)
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }
                .accessibilityLabel("\(ex.name) set \(number) options")
            } else if !size.isAccessibilitySize {
                Color.clear.frame(width: 44, height: 1).accessibilityHidden(true)
            }
        }
        .font(.body.monospacedDigit()).tint(st.isDone ? Page.secondary : Page.text)
        .background(active ? Theme.lift.opacity(0.11) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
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
