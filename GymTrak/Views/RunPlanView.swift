import SwiftUI

/// The Zone 2 run plan: how to run it, the pace step, and every week's three runs.
struct RunPlanView: View {
    @Environment(Store.self) private var store
    @Environment(Connections.self) private var connections

    var body: some View {
        let db = store.db
        let today = DateKey.key(Date())
        let thisMonday = DateKey.mondayKey(Date())
        let pace = db.zone2Pace(runs: connections.runs)
        let test = db.paceTests(runs: connections.runs).first
        List {
            Section {
                LabeledContent("Easy pace", value: "About \(fmtPace(pace))")
                if let test {
                    LabeledContent("Last pace test", value: "\(fmtPace(test.pace)) · \(DateKey.label(test.date, "MMM d"))")
                }
                if let next = Zone2Plan.nextStep(after: pace) {
                    LabeledContent("Next step", value: fmtPace(next))
                }
                Text("Steps: \(Zone2Plan.stepsLabel). A pace test at the next step's pace moves you up.")
                    .font(.subheadline).foregroundStyle(Page.secondary)
            } header: { Text("Zone 2 · \(db.zone2WeekLabel(today))") }
            .listRowBackground(Page.fill)

            Section("How to run it") {
                Text(Zone2Plan.jogWalkCue)
                Text("Pace test: " + Zone2Plan.testCues.joined(separator: " "))
                Text("Pickups: 4 relaxed 20 seconds at the end of the Wednesday run, where the week lists them.")
                Text("All easy. No tempo, race pace or taper runs.")
            }
            .font(.subheadline)
            .listRowBackground(Page.fill)

            let changes = db.activeRunChanges
            if !changes.isEmpty {
                Section {
                    ForEach(changes.reversed()) { change in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(change.reason).foregroundStyle(Page.text)
                            Text(DateKey.label(change.date, "EEE, MMM d")).font(.subheadline).foregroundStyle(Page.secondary)
                        }
                    }
                    Button("Undo last change") { store.mutate { $0.undoLatestRunChange() } }
                        .buttonStyle(ControlButtonStyle(wide: true)).bareRow()
                } header: { Text("Changes") } footer: {
                    Footnote("The plan adjusts to the runs you did. Undo puts the weeks back; the same change is not made again.")
                }
                .listRowBackground(Page.fill)
            }

            Section {
                ForEach(db.weeks) { week in
                    weekRow(week, current: week.startDate == thisMonday, runDates: connections.runDates)
                }
            } header: { Text("Weeks") } footer: {
                Footnote("Monday after lifting · Wednesday · Saturday. After the last week, that week repeats.")
            }
            .listRowBackground(Page.fill)

            Section {
                NavigationLink("Half marathon") { RacePlanView() }
            } footer: { Footnote("No race is set. Setting one replaces these runs until race day.") }
            .listRowBackground(Page.fill)
        }
        .pageBackground()
        .navigationTitle("Run plan")
        .navigationBarTitleDisplayMode(.inline)
        .clearsDock()
        .safeAreaPadding(.bottom, 24)
    }

    private func weekRow(_ week: ProgramWeek, current: Bool, runDates: Set<String>) -> some View {
        let runs = week.slots.filter { $0.run != nil }
        let done = runs.filter { runDates.contains(week.date(of: $0.dow)) }.count
        var tags: [String] = []
        if runs.contains(where: { $0.run?.label == .paceTest }) { tags.append("Pace test") }
        if runs.contains(where: { $0.run?.strides == true }) { tags.append("Pickups") }
        return HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(DateKey.label(week.startDate, "MMM d")).fontWeight(current ? .bold : .regular).foregroundStyle(Page.text)
                if !tags.isEmpty {
                    Text(tags.joined(separator: " · ")).font(.subheadline).foregroundStyle(Page.secondary)
                }
            }
            Spacer()
            if done > 0 { Text("\(done)/\(runs.count)").font(.subheadline).foregroundStyle(Theme.run) }
            Text(runs.map { "\($0.run!.durationMin)" }.joined(separator: " / ") + " min")
                .monospacedDigit().foregroundStyle(Page.text)
        }
        .accessibilityElement(children: .combine)
    }
}
