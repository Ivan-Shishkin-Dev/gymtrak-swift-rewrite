import SwiftUI

/// This week at a glance on Today: sessions done against the plan, the easy-pace step, each main lift against its goal.
struct OnTrackCard: View {
    let week: TrackWeek
    let goals: [GoalLine]
    let weights: [WeekWeight]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 0) {
                count("Lifts", week.liftsDone, week.liftsPlanned)
                count("Runs", week.runsDone, week.runsPlanned)
                count("Run min", week.minutesDone, week.minutesPlanned)
            }
            VStack(alignment: .leading, spacing: 6) {
                line("Easy runs at HR \(Zone2Plan.jogCap) or under",
                     week.runsWithHR == 0 ? "No runs yet" : "\(week.runsInZone) of \(week.runsWithHR)")
                line("Pace test", paceText)
                if let now = weights.last {
                    line("Weight, week average", weightText(now))
                }
            }
            if !goals.isEmpty {
                Rectangle().fill(Page.divider).frame(height: 1)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(goals) { goal in
                        VStack(alignment: .leading, spacing: 4) {
                            line(goal.name, "\(goal.current ?? "Not logged") → \(goal.goal)")
                            ProgressView(value: goal.fraction ?? 0).tint(Theme.lift)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var paceText: String {
        guard let pace = week.testPace else { return "None yet. Easy pace \(fmtPace(week.paceStep))" }
        guard let next = week.nextStep else { return "\(fmtPace(pace)), last step reached" }
        return "\(fmtPace(pace)), next step \(fmtPace(next))"
    }

    private func weightText(_ now: WeekWeight) -> String {
        let value = String(format: "%.1f lb", now.pounds)
        let goal = "goal \(Int(BodyGoal.pounds))"
        guard weights.count > 1 else { return "\(value), \(goal)" }
        let change = now.pounds - weights[weights.count - 2].pounds
        let trend = abs(change) < 0.05 ? "same as last week" : String(format: "%+.1f on last week", change)
        return "\(value), \(trend), \(goal)"
    }

    private func count(_ title: String, _ done: Int, _ planned: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text("\(done)").font(.title2.bold()) + Text(" of \(planned)").font(.subheadline).foregroundStyle(Page.secondary))
                .monospacedDigit()
            Text(title).font(.subheadline).foregroundStyle(Page.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func line(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Page.text)
            Spacer(minLength: 12)
            Text(value).foregroundStyle(Page.secondary).multilineTextAlignment(.trailing).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}
