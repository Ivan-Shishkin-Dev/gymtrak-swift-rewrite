import SwiftUI

/// The rest countdown, docked above the bottom bar: time left, −15 s / +15 s, Skip.
struct RestBar: View {
    @Environment(RestTimer.self) private var rest

    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
            let left = rest.remaining(at: ctx.date)
            let over = left < 0
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                HStack(spacing: 10) {
                    Image(systemName: over ? "bell.fill" : "timer")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(over ? Theme.warning : Theme.lift)
                        .frame(width: 28)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(over ? "+\(fmtClock(-left))" : fmtClock(left))
                            .font(.number(24)).lineLimit(1).foregroundStyle(over ? Theme.warning : Page.text)
                        Text(over ? "Rest over" : "Rest").font(.caption).foregroundStyle(Page.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Button { rest.add(-15) } label: { restChip("−15") }
                        .disabled(rest.targetSec <= RestTimer.minSec).opacity(rest.targetSec <= RestTimer.minSec ? 0.4 : 1).accessibilityLabel("15 seconds less")
                    Button { rest.add(15) } label: { restChip("+15") }
                        .disabled(rest.targetSec >= RestTimer.maxSec).opacity(rest.targetSec >= RestTimer.maxSec ? 0.4 : 1).accessibilityLabel("15 seconds more")
                    Button { rest.stop() } label: { restChip("Skip", prominent: true) }
                        .accessibilityHint("Ends rest without skipping the set.")
                }.buttonStyle(PressStyle()).frame(maxWidth: size.isAccessibilitySize ? .infinity : nil).layoutPriority(1)
            }
            .padding(.horizontal, Page.gutter).padding(.vertical, 8)
            .background(Page.fill)
            .overlay(alignment: .top) { Rectangle().fill(Page.divider).frame(height: 1) }
            .onChange(of: left < -RestTimer.overtimeSec) { _, stale in if stale { rest.stop() } }
            .sensoryFeedback(.warning, trigger: over)
        }
    }

    private func restChip(_ title: String, prominent: Bool = false) -> some View {
        Text(title).font(.subheadline.weight(prominent ? .semibold : .regular)).lineLimit(1)
            .padding(.horizontal, 12).frame(minWidth: 52, minHeight: 36)
            .controlSurface(Capsule(), on: prominent)
            .frame(minHeight: 44).contentShape(Rectangle())
    }
}
