import SwiftUI
import Charts

/// One exercise's last sessions: a top-set trend line, then each session's sets, newest first.
struct ExerciseHistoryView: View {
    let ex: Exercise
    var inBrowser = false
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss

    /// Oldest first, so the chart reads left to right.
    private var history: [LiftPerformance] {
        Array(store.db.liftHistory(for: ex, before: "9999-12-31", limit: 12).reversed())
    }

    var body: some View {
        let history = self.history
        let points = ExerciseHistory.points(history)
        Group {
            if history.isEmpty {
                ContentUnavailableView("No history yet", systemImage: "chart.line.uptrend.xyaxis", description: Text("Finish a workout with a logged set to see it here."))
            } else {
                List {
                    Group {
                    if let goal = ex.goal {
                        Section { LabeledContent("Goal", value: coachTarget(weight: goal.weight, reps: bareReps(goal.reps))) }
                    }
                    if points.count >= 2 {
                        Section {
                            Chart(points) { p in
                                LineMark(x: .value("Date", p.date), y: .value("Load", p.load))
                                    .foregroundStyle(Theme.lift)
                                PointMark(x: .value("Date", p.date), y: .value("Load", p.load))
                                    .foregroundStyle(Theme.lift)
                            }
                            .chartYScale(domain: .automatic(includesZero: false))
                            .frame(height: 180)
                            .padding(.vertical, 8)
                        }
                    } else if let point = points.first {
                        Section("Top set") {
                            Text("\(DateKey.label(DateKey.key(point.date), "MMM d")) · \(history.first { DateKey.date($0.date) == point.date }?.sets.first?.weight ?? "")")
                            Text("Log another numeric top set to see a trend.").foregroundStyle(Page.secondary)
                        }
                    } else {
                        Text("These sets have no numeric load to chart.").foregroundStyle(Page.secondary)
                    }
                    Section {
                        ForEach(Array(history.reversed().enumerated()), id: \.offset) { _, p in
                            row(p)
                        }
                    }
                    }.listRowBackground(Page.fill)
                }
            }
        }
        .pageBackground()
        .background(Page.bg)
        .navigationTitle(ex.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !inBrowser { ToolbarItem(placement: .topBarLeading) { BackButton() } }
        }
    }

    private func row(_ p: LiftPerformance) -> some View {
        HStack {
            Text(DateKey.date(p.date).formatted(.dateTime.month(.abbreviated).day()))
            if p.deload { Text("Deload").font(.caption).foregroundStyle(.secondary) }
            Spacer()
            Text(summary(p)).font(.number(17)).foregroundStyle(.secondary)
        }
    }

    /// "135 lb × 8, 8, 7"
    private func summary(_ p: LiftPerformance) -> String {
        let weight = p.sets.first?.weight ?? ""
        let reps = p.sets.map { String($0.reps) }.joined(separator: ", ")
        return weight.isEmpty ? "× \(reps)" : "\(weight) × \(reps)"
    }
}

/// One session's top set, plotted by date.
struct HistoryPoint: Identifiable, Equatable {
    let id: String
    let date: Date
    let load: Double
}

enum ExerciseHistory {
    /// Top-set loads for the chart. Input is oldest first. Pin-machine maxes (no number) are skipped.
    static func points(_ history: [LiftPerformance]) -> [HistoryPoint] {
        history.enumerated().compactMap { i, p in
            guard let top = p.sets.first, let s = top.score, s < 10_000 else { return nil }
            return HistoryPoint(id: "\(i)", date: DateKey.date(p.date), load: s)
        }
    }
}

struct TrendBrowser: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var options: [Exercise] {
        let db = store.db
        var choices = db.exercises
        var seen = Set(choices.map(\.id))
        let ids = Set(db.finishedLifts.map(\.id))
        for st in db.sets.reversed() where ids.contains(st.sessionId) && st.isDone && seen.insert(st.exerciseId).inserted {
            if let session = db.sessions.first(where: { $0.id == st.sessionId }),
               let ex = db.sessionExercises(session).first(where: { $0.id == st.exerciseId }) {
                choices.append(ex)
            }
        }
        return choices.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            let results = options
            List(results) { ex in
                NavigationLink {
                    ExerciseHistoryView(ex: ex, inBrowser: true)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ex.name)
                        Text(store.db.day(ex.dayId)?.name ?? "Past workout").font(.caption).foregroundStyle(Page.secondary)
                    }
                }
                .listRowBackground(Page.fill)
            }
            .overlay { if results.isEmpty { ContentUnavailableView.search(text: query) } }
            .pageBackground()
            .navigationTitle("Exercise trends").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Find an exercise")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
