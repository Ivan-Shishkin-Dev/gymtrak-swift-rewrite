import SwiftUI

/// The rest countdown, docked above the bottom bar: time left, −15 s / +15 s, Skip.
struct RestBar: View {
    @Environment(RestTimer.self) private var rest

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let left = rest.remaining(at: ctx.date)
            let over = left < 0
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 0) {
                    Text(over ? "+\(fmtClock(-left))" : fmtClock(left))
                        .font(.title3.bold().monospacedDigit()).foregroundStyle(over ? Theme.warning : Page.text)
                    Text(over ? "Rest over" : "Rest").font(.caption).foregroundStyle(Page.secondary)
                }
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Button { rest.add(-15) } label: { Text("−15s").frame(minWidth: 60, minHeight: 44).background(Page.raised, in: Capsule()) }
                        .disabled(rest.targetSec <= RestTimer.minSec).accessibilityLabel("15 seconds less")
                    Button { rest.add(15) } label: { Text("+15s").frame(minWidth: 60, minHeight: 44).background(Page.raised, in: Capsule()) }
                        .disabled(rest.targetSec >= RestTimer.maxSec).accessibilityLabel("15 seconds more")
                    Button { rest.stop() } label: { Text("Skip").bold().frame(minWidth: 54, minHeight: 44) }
                        .accessibilityHint("Ends rest without skipping the set.")
                }.font(.subheadline).tint(Theme.lift).frame(maxWidth: size.isAccessibilitySize ? .infinity : nil)
            }
            .padding(.horizontal, Page.gutter).padding(.vertical, 10)
            .background(Page.fill)
            .overlay(alignment: .top) { Rectangle().fill(Page.divider).frame(height: 1) }
            .onChange(of: left < -RestTimer.overtimeSec) { _, stale in if stale { rest.stop() } }
            .sensoryFeedback(.warning, trigger: over)
        }
    }
}
