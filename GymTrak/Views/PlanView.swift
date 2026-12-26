import SwiftUI

struct PlanView: View {
    @Environment(\.dynamicTypeSize) private var size
    @Environment(Store.self) private var store
    @State private var path: [Int] = []
    @State private var removing: Day?
    @State private var adding = false
    @State private var name = ""

    var body: some View {
        let db = store.db
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(db.activeDays) { day in
                        NavigationLink(value: day.id) { card(day) }
                            .listRowBackground(Page.fill)
                            .swipeActions(allowsFullSwipe: false) {
                                Button("Delete", role: .destructive) { removing = day }
                                    .disabled(db.openLift()?.dayId == day.id)
                                Button("Archive") { store.mutate { $0.archiveDay(day.id, true) } }.tint(Theme.warning)
                            }
                    }
                    .onMove { from, to in
                        var days = db.activeDays
                        days.move(fromOffsets: from, toOffset: to)
                        store.mutate { snap in
                            for (index, day) in (days + db.sortedDays.filter(\.isArchived)).enumerated() {
                                if let i = snap.days.firstIndex(where: { $0.id == day.id }) {
                                    snap.days[i].order = index + 1
                                    snap.days[i].updatedAt = nowMs()
                                }
                            }
                        }
                    }
                } header: { Text("Lift days") }
                .listRowSeparator(.hidden)
                Section {
                    Button("Add day", systemImage: "plus") { name = ""; adding = true }
                        .buttonStyle(ControlButtonStyle(wide: true)).bareRow()
                }.listSectionSpacing(4)
                Section {
                    NavigationLink { ScheduleView().clearsDock() } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Schedule")
                                if let slots = db.scheduleTemplate?.slots {
                                    Text("\(slots.filter { $0.liftDayId != nil }.count) lifts · \(slots.filter { $0.run != nil }.count) runs")
                                        .font(.subheadline).foregroundStyle(Page.secondary)
                                }
                            }
                        } icon: { Image(systemName: "calendar").foregroundStyle(Page.secondary) }
                    }.listRowBackground(Page.fill)
                    if db.isZone2Plan {
                        NavigationLink { RunPlanView().clearsDock() } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Run plan")
                                    Text("Zone 2 · \(db.zone2WeekLabel(DateKey.key(Date())))")
                                        .font(.subheadline).foregroundStyle(Page.secondary)
                                }
                            } icon: { Image(systemName: "figure.run").foregroundStyle(Page.secondary) }
                        }.listRowBackground(Page.fill)
                    }
                    NavigationLink { RacePlanView().clearsDock() } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Half marathon")
                                if let race = db.race, race.isActive(on: DateKey.key(Date())) {
                                    Text("\(DateKey.label(race.date, "MMM d")) · \(max(0, RacePlanner.dayCount(from: DateKey.key(Date()), to: race.date))) days")
                                        .font(.subheadline).foregroundStyle(Page.secondary)
                                } else {
                                    Text("Set a race").font(.subheadline).foregroundStyle(Page.secondary)
                                }
                            }
                        } icon: { Image(systemName: "flag.checkered").foregroundStyle(Page.secondary) }
                    }.listRowBackground(Page.fill)
                }
                let archived = db.sortedDays.filter(\.isArchived)
                if !archived.isEmpty {
                    Section("Archived") {
                        ForEach(archived) { day in
                            HStack {
                                Text(day.name)
                                Spacer()
                                Button("Restore") { store.mutate { $0.archiveDay(day.id, false) } }
                                    .buttonStyle(ControlButtonStyle(compact: true))
                            }.listRowBackground(Page.fill)
                        }
                    }
                }
            }
            .listRowSpacing(10)
            .listSectionSpacing(16)
            .topLeftTitle("Plan").pageBackground()
            .clearsDock()
            .safeAreaPadding(.bottom, 8)
            .navigationDestination(for: Int.self) { DayDetailView(dayId: $0).clearsDock() }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
            .alert("Add day", isPresented: $adding) {
                TextField("Day name", text: $name)
                Button("Cancel", role: .cancel) {}
                Button("Save") {
                    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty else { return }
                    if let id = store.mutate({ snap in
                        let id = snap.addDay()
                        snap.updateDay(id, name: title)
                        return id
                    }) { path.append(id) }
                }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .confirmationDialog("Delete \(removing?.name ?? "day")?", isPresented: .presenting($removing),
                                titleVisibility: .visible, presenting: removing) { day in
                Button("Delete day", role: .destructive) { store.mutate { $0.deleteDay(day.id) } }
            } message: { _ in Text("Removes it from your plan and schedule. Past workouts stay in History.") }
        }
    }

    private func card(_ day: Day) -> some View {
        let exercises = store.db.exercises(of: day.id)
        let days = store.db.scheduleTemplate?.slots.filter { $0.liftDayId == day.id }.map { $0.dow.short } ?? []
        let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 16))
        return layout {
            if days.count == 1 {
                Text(days[0]).font(.subheadline.weight(.medium)).foregroundStyle(Page.secondary)
                    .frame(minWidth: 36, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 4) {
                if days.count != 1 {
                    Text(days.isEmpty ? "Unscheduled" : days.joined(separator: " · ")).font(.subheadline).foregroundStyle(Page.secondary)
                }
                Text(day.name).font(.title3.bold())
                Text("\(exercises.count) \(exercises.count == 1 ? "exercise" : "exercises") · \(exercises.reduce(0) { $0 + $1.rows.count }) sets")
                    .font(.subheadline).foregroundStyle(Page.secondary)
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// A list row that is only a button: no card behind it. The list rounds off the row's corners,
    /// so the row is taller than the button to keep the button's own corners whole.
    func bareRow() -> some View {
        listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0)).listRowBackground(Color.clear).listRowSeparator(.hidden)
    }
}

extension Binding where Value == Bool {
    static func presenting<T: Sendable>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}

struct DayDetailView: View {
    let dayId: Int
    @Environment(Store.self) private var store
    @State private var editing: Exercise?
    @State private var history: Exercise?
    @State private var removing: Exercise?
    @State private var undo: [Exercise]?
    @State private var expected: [Exercise]?
    @State private var renaming = false
    @State private var title = ""
    @State private var editMode = EditMode.inactive

    var body: some View {
        let items = store.db.exercises(of: dayId)
        let name = store.db.day(dayId)?.name ?? "Lift day"
        List {
            Section {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, ex in
                    HStack(spacing: 8) {
                        Button {
                            editing = ex
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(ex.name).font(.headline).foregroundStyle(Page.text)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(exerciseSummary(ex.rows)).font(.subheadline).foregroundStyle(Page.secondary)
                            }
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit \(ex.name), \(index + 1) of \(items.count), \(exerciseSummary(ex.rows))")
                        if editMode == .inactive {
                            Menu {
                                Button("History", systemImage: "chart.line.uptrend.xyaxis") { history = ex }
                                moveButtons(index: index, count: items.count) { move(IndexSet(integer: index), $0) }
                                Button("Delete exercise", systemImage: "trash", role: .destructive) { removing = ex }
                            } label: { IconControl(systemName: "ellipsis") }
                            .buttonStyle(PressStyle()).accessibilityLabel("\(ex.name) options")
                        }
                    }
                    .padding(.vertical, 4).listRowBackground(Page.fill)
                }
                .onMove(perform: move)
            } header: {
                Text("\(items.count) \(items.count == 1 ? "exercise" : "exercises") · \(items.reduce(0) { $0 + $1.rows.count }) sets")
            } footer: {
                if items.isEmpty { Footnote("Add your first exercise below.") }
            }
            // In the list, not docked: the Resume bar covers anything docked here.
            Section {
                VStack(spacing: 8) {
                    PrimaryButton(title: "Add exercise", icon: "plus") { editing = .draft(dayId) }
                    if let undo, expected == items {
                        Button("Undo last change", systemImage: "arrow.uturn.backward") {
                            store.mutate { db in
                                db.exercises.removeAll { $0.dayId == dayId }
                                db.exercises += undo
                            }
                            self.undo = nil
                        }.buttonStyle(ControlButtonStyle(wide: true))
                    }
                }.bareRow()
            }.listSectionSpacing(4)
        }
        .listSectionSpacing(16)
        .environment(\.editMode, $editMode)
        .pageBackground()
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode == .active ? "Done" : "Edit") {
                    withAnimation { editMode = editMode == .active ? .inactive : .active }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Rename day", systemImage: "pencil") { title = name; renaming = true }
            }
        }
        .alert("Rename day", isPresented: $renaming) {
            TextField("Day name", text: $title)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { store.mutate { $0.updateDay(dayId, name: text) } }
            }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .sheet(item: $editing) { ex in
            ExerciseEditorView(ex, isNew: !items.contains { $0.id == ex.id }) { saved, _ in
                undo = items
                store.mutate { $0.savePlanExercise(saved) }
                expected = store.db.exercises(of: dayId)
            }
        }
        .sheet(item: $history) { ex in NavigationStack { ExerciseHistoryView(ex: ex) } }
        .confirmationDialog("Delete \(removing?.name ?? "exercise")?", isPresented: .presenting($removing),
                            titleVisibility: .visible, presenting: removing) { ex in
            Button("Delete exercise", role: .destructive) {
                undo = items
                store.mutate { $0.deleteExercise(ex.id) }
                expected = store.db.exercises(of: dayId)
            }
        } message: { _ in Text("Past workouts stay in History.") }
    }

    private func move(_ from: IndexSet, _ to: Int) {
        let items = store.db.exercises(of: dayId)
        var ids = items.map(\.id)
        ids.move(fromOffsets: from, toOffset: to)
        guard ids != items.map(\.id) else { return }
        undo = items
        store.mutate { $0.reorderPlan(dayId, ids: ids) }
        expected = store.db.exercises(of: dayId)
    }
}

@MainActor @ViewBuilder
func moveButtons(index: Int, count: Int, move: @escaping (Int) -> Void) -> some View {
    Button("Move up", systemImage: "arrow.up") { move(index - 1) }.disabled(index == 0)
    Button("Move down", systemImage: "arrow.down") { move(index + 2) }.disabled(index + 1 >= count)
}

extension Exercise {
    static func draft(_ dayId: Int) -> Exercise {
        Exercise(id: newID(), dayId: dayId, order: 0, name: "", sets: 2, weight: "", reps: "× 8",
                 loadType: .weight, updatedAt: 0)
    }
}

/// All inputs stay local until Save, including changes to type, order and set count.
struct ExerciseEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(RestTimer.self) private var rest
    @Environment(\.dynamicTypeSize) private var size
    @State private var exercise: Exercise
    @State private var rows: [DraftRow]
    @State private var saveToPlan: Bool
    @State private var details = false
    @State private var removed: (index: Int, row: DraftRow)?
    @FocusState private var focus: String?
    let isNew: Bool
    let live: Bool
    let save: (Exercise, Bool) -> Void

    init(_ ex: Exercise, isNew: Bool, live: Bool = false, saveToPlan: Bool = false,
         save: @escaping (Exercise, Bool) -> Void) {
        var draft = ex
        draft.loadType = ex.effectiveLoadType
        _exercise = State(initialValue: draft)
        _rows = State(initialValue: ex.rows.map { DraftRow($0, type: ex.effectiveLoadType) })
        _saveToPlan = State(initialValue: saveToPlan)
        self.isNew = isNew
        self.live = live
        self.save = save
    }

    private var type: LoadType { exercise.effectiveLoadType }
    private var showRows: Bool { isNew || !live }
    private var title: String { exercise.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { !title.isEmpty && (!showRows || rows.allSatisfy { $0.result(type) != nil }) }

    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section {
                    TextField("Exercise name", text: $exercise.name, axis: .vertical)
                        .font(.title3.weight(.semibold)).lineLimit(1...4).focused($focus, equals: "name")
                        .accessibilityLabel("Exercise name").frame(minHeight: 44)
                    Picker("Type", selection: Binding(get: { type }, set: { exercise.loadType = $0 })) {
                        ForEach(LoadType.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.pickerStyle(.menu)
                } footer: { if type != .weight { Footnote(type.entryHint) } }
                if live {
                    Section {
                        Toggle("Save to plan", isOn: $saveToPlan)
                    } footer: {
                        Footnote(saveToPlan ? "Saves on finish. Discard cancels the change." : "This workout only.")
                    }
                }
                if showRows {
                    Section {
                        if size < .xxLarge {
                            HStack(spacing: 10) {
                                Text("Set").frame(width: 32)
                                Text(type == .weight || type == .dumbbell ? "Weight (lb)" : type.inputUnit)
                                    .frame(maxWidth: .infinity)
                                Text("Reps").frame(width: 72)
                                Color.clear.frame(width: 44, height: 1)
                            }
                            .font(.caption.weight(.semibold)).foregroundStyle(Page.secondary)
                            .accessibilityHidden(true).listRowSeparator(.hidden)
                            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 0, trailing: 8))
                        }
                        ForEach($rows) { $row in
                            let index = rows.firstIndex { $0.id == row.id } ?? 0
                            draftRow($row, index: index)
                                .listRowSeparator(.hidden)
                                .listRowInsets(EdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 8))
                        }
                        Button("Add set", systemImage: "plus") {
                            focus = nil
                            if var copy = rows.last { copy.id = newID(); rows.append(copy) }
                        }
                        .buttonStyle(ControlButtonStyle(wide: true)).listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 12, trailing: 12))
                        if let removed {
                            Button("Undo remove set", systemImage: "arrow.uturn.backward") {
                                rows.insert(removed.row, at: min(removed.index, rows.count))
                                self.removed = nil
                            }
                            .buttonStyle(ControlButtonStyle(wide: true))
                            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 12, trailing: 12))
                        }
                    } header: {
                        Text("Working sets")
                    } footer: {
                        if rows.contains(where: { $0.result(type) == nil }) {
                            Text("Check the weight format and enter reps for each set.").foregroundStyle(Theme.warning)
                        }
                    }
                } else {
                    Text("Edit individual sets in All. Completed sets keep their logged values.").foregroundStyle(Page.secondary)
                }
                Section {
                    Toggle("Warm-ups", isOn: Binding(get: { exercise.warmup == true }, set: { exercise.warmup = $0 }))
                    if exercise.warmup == true {
                        Text("Two optional sets · 2 min rest").font(.subheadline).foregroundStyle(Page.secondary)
                    }
                    DisclosureGroup("Notes, rest and coach", isExpanded: $details) {
                        TextField("Seat, pin, grip", text: Binding(get: { exercise.note ?? "" }, set: { exercise.note = $0 }),
                                  axis: .vertical).focused($focus, equals: "notes")
                        Toggle("Compound", isOn: Binding(get: { exercise.isCompound }, set: { exercise.compound = $0 }))
                        Text("Coach target · \(exercise.repGoal) reps").foregroundStyle(Page.secondary)
                        Stepper("Step · \(fmtNum(exercise.effectiveIncrement))",
                                value: Binding(get: { exercise.effectiveIncrement }, set: { exercise.loadIncrement = $0 }),
                                in: 0.5...50, step: exercise.effectiveIncrement >= 5 ? 2.5 : 0.5)
                        Stepper("Rest · \(fmtClock(Double(exercise.restSeconds ?? rest.defaultSec)))",
                                value: Binding(get: { exercise.restSeconds ?? rest.defaultSec }, set: { exercise.restSeconds = $0 }),
                                in: 15...600, step: 15)
                        if exercise.restSeconds != nil { Button("Use default rest") { exercise.restSeconds = nil }.buttonStyle(ControlButtonStyle(compact: true)) }
                    }
                }
                }.listRowBackground(Page.fill)
            }
            .listSectionSpacing(16).pageBackground().scrollDismissesKeyboard(.interactively)
            .navigationTitle(isNew ? "Add exercise" : "Edit exercise").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: commit).disabled(!valid) }
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focus = nil }
                }
            }
            .onAppear { if isNew { focus = "name" } }
        }
        .environment(\.editMode, .constant(.inactive))
    }

    private func draftRow(_ row: Binding<DraftRow>, index: Int) -> some View {
        let n = index + 1
        let id = row.wrappedValue.id
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if size >= .xxLarge {
                Text("Set \(n)").font(.headline)
                Text(type == .weight || type == .dumbbell ? "Weight (lb)" : type.inputUnit).foregroundStyle(Page.secondary)
            } else {
                Text("\(n)").monospacedDigit().foregroundStyle(Page.secondary).frame(width: 32).accessibilityHidden(true)
            }
            TextField(type.inputUnit, text: row.load)
                .keyboardType(type == .weight || type == .dumbbell ? .decimalPad : .default)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
                .focused($focus, equals: id + "load").fieldSurface(active: focus == id + "load")
                .accessibilityLabel("Set \(n) weight, \(type.inputUnit)")
            if size >= .xxLarge { Text("Reps").foregroundStyle(Page.secondary) }
            TextField("Reps", text: row.reps).keyboardType(.numberPad)
                .focused($focus, equals: id + "reps").fieldSurface(active: focus == id + "reps")
                .frame(width: size >= .xxLarge ? nil : 72)
                .accessibilityLabel("Set \(n) reps")
            Menu {
                Button("Duplicate set", systemImage: "plus.square.on.square") {
                    focus = nil
                    var copy = row.wrappedValue
                    copy.id = newID()
                    rows.insert(copy, at: n)
                }
                Button("Remove set", systemImage: "minus.circle", role: .destructive) {
                    focus = nil
                    removed = (index, rows.remove(at: index))
                }.disabled(rows.count == 1)
            } label: { IconControl(systemName: "ellipsis") }
            .buttonStyle(PressStyle()).accessibilityLabel("Set \(n) options")
        }
        .textFieldStyle(.plain).multilineTextAlignment(.center).font(.body.weight(.medium).monospacedDigit())
    }

    private func commit() {
        guard valid else { return }
        var result = exercise
        result.name = title
        if showRows {
            let values = rows.compactMap { $0.result(type) }
            guard let first = values.first, values.count == rows.count else { return }
            result.setRows = values
            result.sets = values.count
            result.weight = first.weight
            result.reps = first.reps
        }
        save(result, saveToPlan)
        dismiss()
    }
}

struct DraftRow: Identifiable {
    var id = newID()
    var load: String
    var reps: String
    let original: SetRow
    let originalType: LoadType
    let initialLoad: String

    init(_ row: SetRow, type: LoadType) {
        original = row
        originalType = type
        initialLoad = (type == .weight || type == .dumbbell) && row.weight.hasSuffix(" lb")
            ? String(row.weight.dropLast(3)) : row.weight
        load = initialLoad
        reps = bareReps(row.reps)
    }

    func result(_ type: LoadType) -> SetRow? {
        let input = load.trimmingCharacters(in: .whitespaces)
        let raw = input.replacingOccurrences(of: ",", with: ".")
        let weight: String
        if type == originalType && load == initialLoad { weight = original.weight }
        else if type == .free { weight = input }
        else if raw.isEmpty { weight = type == .bodyweight ? "BW" : "" }
        else {
            guard raw.range(of: type.pattern, options: [.regularExpression, .caseInsensitive]) != nil else { return nil }
            let parsed = parseLoad(raw, type: type)
            guard (parsed.n ?? 0) < 100000, abs(parsed.add ?? 0) < 100000 else { return nil }
            weight = formatLoad(parsed)
        }
        if reps == bareReps(original.reps) { return SetRow(weight: weight, reps: original.reps) }
        guard let count = Int(reps), (1...9999).contains(count) else { return nil }
        return SetRow(weight: weight, reps: repsToken(reps))
    }
}

private extension LoadType {
    var pattern: String {
        let number = #"\d+(?:\.\d+)?"#
        switch self {
        case .weight, .dumbbell: return "^\(number)(?:\\s*lbs?)?$"
        case .machine: return "^(?:\(number)(?:\\s+lbs?)?|Max(?:\\s*\\+\\s*\(number))?)$"
        case .plates: return "^\(number)(?:\\s*pl)?(?:\\s*\\+\\s*\(number))?$"
        case .bodyweight: return "^(?:BW|[+−-]\\s*\(number))$"
        case .free: return ".*"
        }
    }
    var inputUnit: String {
        switch self {
        case .weight, .dumbbell: "Weight"
        case .machine: "Pin or lb"
        case .plates: "Plates"
        case .bodyweight: "BW"
        case .free: "Load"
        }
    }
    var entryHint: String {
        switch self {
        case .weight: "Weight in pounds"
        case .dumbbell: "Pounds per hand"
        case .machine: "Pin number, 120 lb, Max or Max + 10"
        case .plates: "Plate count + extra lb, e.g. 4 pl + 25"
        case .bodyweight: "BW, +25 lb added (+25) or 15 lb assisted (−15)"
        case .free: "Describe the load in your own words."
        }
    }
}
