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
                HStack(spacing: 12) {
                    Gauge(value: max(0, min(1, left / Double(max(1, rest.targetSec))))) { EmptyView() }
                        .gaugeStyle(.accessoryCircularCapacity)
                        .tint(over ? Theme.warning : Page.text)
                        .scaleEffect(0.55).frame(width: 32, height: 32).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(over ? "+\(fmtClock(-left))" : fmtClock(left))
                            .font(.number(22)).lineLimit(1).foregroundStyle(over ? Theme.warning : Page.text)
                        Text(over ? "Rest over" : "Rest").font(.caption).foregroundStyle(Page.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Button { rest.add(-15) } label: { pill("−15") }
                        .disabled(rest.targetSec <= RestTimer.minSec).opacity(rest.targetSec <= RestTimer.minSec ? 0.4 : 1).accessibilityLabel("15 seconds less")
                    Button { rest.add(15) } label: { pill("+15") }
                        .disabled(rest.targetSec >= RestTimer.maxSec).opacity(rest.targetSec >= RestTimer.maxSec ? 0.4 : 1).accessibilityLabel("15 seconds more")
                    Button { rest.stop() } label: { pill("Skip").fontWeight(.semibold) }
                        .accessibilityHint("Ends rest without skipping the set.")
                }.buttonStyle(PressStyle()).frame(maxWidth: size.isAccessibilitySize ? .infinity : nil).layoutPriority(1)
            }
            .padding(.horizontal, Page.gutter).padding(.vertical, 6)
            .background(Page.bg)
            .overlay(alignment: .top) { Rectangle().fill(Page.divider).frame(height: 1) }
            .onChange(of: left < -RestTimer.overtimeSec) { _, stale in if stale { rest.stop() } }
            .sensoryFeedback(.warning, trigger: over)
        }
    }

    private func pill(_ title: String) -> some View {
        Text(title).font(.subheadline).lineLimit(1)
            .padding(.horizontal, 12).frame(minWidth: 52, minHeight: 34)
            .controlSurface(Capsule())
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}
