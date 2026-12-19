import SwiftUI

/// Shown after finishing a workout: what you hit, and what to aim for next time.
struct WorkoutSummaryView: View {
    let sessionId: String
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(AppNav.self) private var nav

    var body: some View {
        let db = store.db
        if let session = db.sessions.first(where: { $0.id == sessionId }) {
            let done = db.sets(of: sessionId).filter(\.isDone)
            let prs = db.prs(sessionId: sessionId)
            let exercises = db.sessionExercises(session)
                .filter { ex in done.contains { $0.exerciseId == ex.id } }
            let title = db.day(session.dayId)?.name ?? session.dayNameSnapshot ?? "Workout"
            let subtitle = [session.durationSec.map { fmtClock($0) }, "\(done.count) sets"]
                .compactMap { $0 }.joined(separator: " · ")

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.largeTitle.bold()).foregroundStyle(Page.text)
                        Text(subtitle).font(.subheadline).foregroundStyle(Page.secondary).monospacedDigit()
                    }

                    if done.isEmpty {
                        Text("Nothing logged.").foregroundStyle(Page.secondary)
                    } else {
                        PageSection("Logged") {
                            ForEach(exercises) { ex in
                                let rows = done.filter { $0.exerciseId == ex.id }.sorted { $0.setIndex < $1.setIndex }
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(ex.name).font(.headline).foregroundStyle(Page.text)
                                    ForEach(rows) { st in
                                        Text("Set \(st.setIndex + 1) · \([st.weight, st.reps].filter { !$0.isEmpty }.joined(separator: " "))")
                                            .font(.subheadline).foregroundStyle(Page.secondary).monospacedDigit()
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }

                    if !prs.isEmpty {
                        PageSection("PRs") {
                            ForEach(Array(prs.enumerated()), id: \.offset) { _, pr in
                                HStack {
                                    Text(pr.0.name).foregroundStyle(Page.text)
                                    Image(systemName: "trophy").foregroundStyle(Page.secondary)
                                    Spacer()
                                    Text([.weight, .dumbbell].contains(pr.0.effectiveLoadType)
                                         ? "\(fmtNum(pr.before)) → \(fmtNum(pr.now))"
                                         : "New best")
                                        .foregroundStyle(Page.secondary).monospacedDigit()
                                }
                            }
                        }
                    }

                    if !exercises.isEmpty {
                        PageSection("Next time") {
                            ForEach(exercises) { ex in
                                let a = db.liftAdvice(for: ex)
                                // Same two columns as the day page: name left, target right.
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(ex.name).foregroundStyle(Page.text).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 8)
                                    Text(a.target).fontWeight(.semibold).foregroundStyle(Page.text).monospacedDigit().lineLimit(1)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }
                }
                .padding(20).padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    PrimaryButton(title: "Done", icon: "checkmark") { dismiss() }
                    Button("Undo finish", systemImage: "arrow.uturn.backward") {
                        store.mutate { $0.reopenSession(sessionId) }
                        nav.reopenAfterSummary = true
                        dismiss()
                    }
                    .buttonStyle(ControlButtonStyle(wide: true))
                }
                .padding(.horizontal, 20).padding(.top, 10)
                .background(Page.bg)
                .overlay(alignment: .top) { Rectangle().fill(Page.divider).frame(height: 1) }
            }
            .background(Page.bg)
            .presentationBackground(Page.bg)
        }
    }
}
