import SwiftUI

/// Set, edit or remove a half marathon. Date defaults to the Saturday nearest two months out.
struct RaceSetupView: View {
    @Environment(Store.self) private var store
    @Environment(Connections.self) private var connections
    @Environment(\.dismiss) private var dismiss
    @State private var date = DateKey.date(RacePlanner.defaultDate())
    @State private var goalText = ""
    @State private var loaded = false
    @State private var confirmRemove = false

    var body: some View {
        let today = DateKey.key(Date())
        let fitness = RacePlanner.fitness(runs: connections.runs, today: today, recovery: connections.recovery)
        let suggestion = RacePlanner.suggestGoal(fitness)
        let daysLeft = RacePlanner.dayCount(from: today, to: DateKey.key(date))
        let typedGoal = parseGoal(goalText)
        let warning = RacePlanner.reachability(goalSeconds: typedGoal ?? suggestion?.seconds, fitness: fitness, daysLeft: daysLeft)

        Form {
            Section {
                DatePicker("Race day", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.compact)
                Text(DateKey.label(DateKey.key(date), "EEEE, MMMM d, yyyy"))
                    .font(.subheadline).foregroundStyle(Page.secondary)
            } header: { Text("Half marathon") } footer: {
                if DateKey.key(date) == RacePlanner.defaultDate() {
                    Footnote("\(DateKey.label(RacePlanner.defaultDate(), "EEEE, MMMM d, yyyy")). Change it if the race is another day.")
                }
            }
            Section {
                TextField("Goal time, optional", text: $goalText)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let suggestion {
                    if goalText.isEmpty {
                        Button("Use \(fmtRaceTime(suggestion.seconds))") { goalText = fmtRaceTime(suggestion.seconds) }
                    }
                    Text("From \(suggestion.basis)").font(.subheadline).foregroundStyle(Page.secondary)
                } else {
                    Text(fitness.enoughForGoal ? fitness.basis : "Need more runs with distance.").font(.subheadline).foregroundStyle(Page.secondary)
                }
                if let warning {
                    Text(warning).font(.subheadline).foregroundStyle(Theme.warning)
                }
            } header: { Text("Goal") } footer: {
                Footnote(fitness.enoughForGoal ? "Leave blank to train without a time." : "A time needs a few recent runs with distance.")
            }
            Section {
                Button("Save race") { save() }
                    .buttonStyle(ControlButtonStyle(wide: true, prominent: true))
                    .bareRow()
                if store.db.race != nil {
                    Button("Remove race", role: .destructive) { confirmRemove = true }
                    .buttonStyle(ControlButtonStyle(wide: true))
                    .bareRow()
                }
            }
        }
        .listRowBackground(Page.fill)
        .pageBackground()
        .navigationTitle(store.db.race == nil ? "Set race" : "Race")
        .navigationBarTitleDisplayMode(.inline)
        .clearsDock()
        .confirmationDialog("Remove this race?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove race", role: .destructive) {
                store.mutate { $0.clearRace() }
                dismiss()
            }
        } message: { Text("Your weekly runs come back.") }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let race = store.db.race {
                date = DateKey.date(race.date)
                if let g = race.goalSeconds { goalText = fmtRaceTime(g) }
            }
        }
    }

    private func save() {
        let goal = parseGoal(goalText)
        store.mutate {
            $0.saveRace(date: DateKey.key(date), goalSeconds: goal, runs: connections.runs, recovery: connections.recovery)
        }
        dismiss()
    }
}

/// Remaining planned runs through race day.
struct RacePlanView: View {
    @Environment(Store.self) private var store
    @Environment(Connections.self) private var connections

    var body: some View {
        let db = store.db
        let today = DateKey.key(Date())
        List {
            if let race = db.race, race.isActive(on: today) {
                Section {
                    LabeledContent("Race", value: DateKey.label(race.date, "EEE, MMM d"))
                    LabeledContent("Days", value: "\(max(0, RacePlanner.dayCount(from: today, to: race.date)))")
                    if let g = race.goalSeconds {
                        LabeledContent("Goal", value: fmtRaceTime(g))
                    } else if let s = race.suggestedGoalSeconds {
                        LabeledContent("Suggested", value: fmtRaceTime(s))
                    }
                    if let basis = race.suggestionBasis {
                        Text(basis).font(.subheadline).foregroundStyle(Page.secondary)
                    }
                    if let note = race.fitnessNote {
                        Text(note).font(.subheadline).foregroundStyle(race.goalOutOfReach ? Theme.warning : Page.secondary)
                    }
                    if let reason = race.lastReason {
                        Text(reason).font(.subheadline).foregroundStyle(Page.text)
                    }
                }.listRowBackground(Page.fill)
                Section("Plan") {
                    ForEach(race.runs.keys.sorted().filter { $0 >= today }, id: \.self) { key in
                        if let run = race.runs[key] {
                            NavigationLink {
                                DayScreen(date: key).clearsDock()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(DateKey.label(key, "EEE, MMM d")).foregroundStyle(Page.text)
                                        Text("\(key == race.date ? "Half marathon" : run.label.rawValue) · \(run.durationMin) min")
                                            .font(.subheadline).foregroundStyle(Page.secondary)
                                    }
                                    Spacer()
                                    if connections.runDates.contains(key) {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.run)
                                    }
                                }
                            }
                        }
                    }
                }.listRowBackground(Page.fill)
                Section {
                    NavigationLink("Edit race") { RaceSetupView() }
                }.listRowBackground(Page.fill)
            } else {
                Section {
                    NavigationLink("Set a half marathon") { RaceSetupView() }
                }.listRowBackground(Page.fill)
            }
        }
        .pageBackground()
        .navigationTitle("Race plan")
        .navigationBarTitleDisplayMode(.inline)
        .clearsDock()
        .safeAreaPadding(.bottom, 24)
    }
}

/// "1:45:00", "1:45", or "105" minutes.
func parseGoal(_ raw: String) -> Int? {
    let t = raw.trimmingCharacters(in: .whitespaces)
    guard !t.isEmpty else { return nil }
    let parts = t.split(separator: ":").compactMap { Int($0) }
    if parts.count == 3 { return parts[0] * 3600 + parts[1] * 60 + parts[2] }
    if parts.count == 2 { return parts[0] * 60 + parts[1] }
    if parts.count == 1, parts[0] > 0 { return parts[0] * 60 }
    return nil
}
