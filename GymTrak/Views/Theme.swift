import SwiftUI
import Observation

/// The user's look: matte black by default, with any accent color they like.
@MainActor
@Observable
final class Appearance {
    static let shared = Appearance()

    struct Preset: Identifiable, Hashable {
        let id: String
        let name: String
        let hex: UInt32
    }

    /// Existing color choices are preserved.
    static let presets: [Preset] = [
        .init(id: "matte", name: "Matte", hex: 0xE8E8EA),
        .init(id: "green", name: "Green", hex: 0x34C759),
        .init(id: "blue", name: "Blue", hex: 0x0A84FF),
        .init(id: "purple", name: "Purple", hex: 0xBF5AF2),
        .init(id: "pink", name: "Pink", hex: 0xFF375F),
        .init(id: "mint", name: "Mint", hex: 0x7BE4C5),
        .init(id: "orange", name: "Orange", hex: 0xFF9F0A),
        .init(id: "gold", name: "Gold", hex: 0xD4AF37),
    ]

    /// Preset id, or "custom".
    var accentID: String { didSet { UserDefaults.standard.set(accentID, forKey: "gt_accent") } }
    var customHex: UInt32 { didSet { UserDefaults.standard.set(Int(customHex), forKey: "gt_accent_custom") } }
    /// Always dark (matte black) vs follow the phone's light/dark setting.
    var matteBackground: Bool { didSet { UserDefaults.standard.set(matteBackground, forKey: "gt_matte") } }

    private init() {
        let d = UserDefaults.standard
        let previous = d.string(forKey: "gt_accent")
        accentID = previous == "red" ? "mint" : previous ?? "mint"
        customHex = UInt32(d.integer(forKey: "gt_accent_custom") == 0 ? 0x34C759 : d.integer(forKey: "gt_accent_custom"))
        matteBackground = d.object(forKey: "gt_matte") as? Bool ?? true
    }

    var accent: Color {
        if accentID == "custom" { return Color(hex: customHex) }
        return Color(hex: (Self.presets.first { $0.id == accentID } ?? Self.presets[0]).hex)
    }

    /// Set from the system color picker.
    func setCustom(_ color: Color) {
        customHex = color.hexValue
        accentID = "custom"
    }
}

/// Color roles. Read through `Appearance`, so every screen updates when the accent changes.
@MainActor
enum Theme {
    /// Accent for buttons, icons and highlights.
    static var lift: Color {
        let color = Appearance.shared.accent
        let light = color.contrasting(withDark: false)
        let dark = color.contrasting(withDark: true)
        return Color(light: light.hexValue, dark: dark.hexValue)
    }
    /// Text/icons drawn on top of an accent fill.
    static var onLift: Color { Color(light: 0xFFFFFF, dark: 0x101113) }
    /// Runs have a separate calendar color.
    static var run: Color { Appearance.shared.accentID == "blue" ? .cyan : .blue }
    static let warning = Color.orange
    /// Dark launch background.
    static var backdrop: LinearGradient {
        LinearGradient(colors: [Page.fill, Page.bg],
                       startPoint: .top, endPoint: .bottom)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }

    /// RGB as 0xRRGGBB.
    var hexValue: UInt32 {
        let c = UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        func byte(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return byte(r) << 16 | byte(g) << 8 | byte(b)
    }

    /// WCAG relative luminance. Keep accent text readable against both page and card surfaces.
    var luminance: Double {
        let hex = hexValue
        func channel(_ shift: Int) -> Double {
            let c = Double((hex >> shift) & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    func contrasting(withDark: Bool) -> Color {
        let level = luminance
        if withDark ? level >= 0.34 : level <= 0.14 { return self }
        var result = self
        for _ in 0..<10 {
            result = result.mix(with: withDark ? .white : .black, by: 0.2)
            if withDark ? result.luminance >= 0.34 : result.luminance <= 0.14 { break }
        }
        return result
    }

    /// True when black text reads better on this color than white.
    var isLight: Bool {
        let h = hexValue
        let r = Double((h >> 16) & 0xFF) / 255, g = Double((h >> 8) & 0xFF) / 255, b = Double(h & 0xFF) / 255
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.62
    }
}

struct IconBadge: View {
    let systemName: String
    let color: Color
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.55, weight: .regular))
            .foregroundStyle(Page.secondary)
            .frame(width: size, height: size)
    }
}

// MARK: - Page

enum Page {
    static let bg = Color(light: 0xFFFFFF, dark: 0x101113)
    static let text = Color(light: 0x37352F, dark: 0xF5F5F7)
    static let secondary = Color(light: 0x595A61, dark: 0xC3C4CA)
    static let tertiary = Color(light: 0x62636A, dark: 0xAAABB3)
    static let divider = Color(light: 0xE9E9E7, dark: 0x393A40)
    static let fill = Color(light: 0xF1F1F4, dark: 0x1D1F23)
    static let raised = Color(light: 0xE5E7EB, dark: 0x2C2F35)
    static let gutter: CGFloat = 20
    static let radius: CGFloat = 20
}

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(UIColor { $0.userInterfaceStyle == .dark ? UIColor(Color(hex: dark)) : UIColor(Color(hex: light)) })
    }
}

struct PropertyRow<Value: View>: View {
    let icon: String
    let label: String
    @ViewBuilder var value: Value

    /// Top-aligned with a one-line-tall icon box, so label and value always start on the same line
    /// (baseline alignment drifted when a value held a progress bar or a chevron).
    @ScaledMetric(relativeTo: .body) private var line: CGFloat = 22

    @Environment(\.dynamicTypeSize) private var size
    var body: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Page.secondary)
                    .frame(width: 20, height: line)
                Text(label).foregroundStyle(Page.secondary)
                    .frame(width: size >= .xxLarge ? nil : 110, alignment: .leading)
            }
            value.foregroundStyle(Page.text)
                .frame(maxWidth: .infinity, minHeight: line, alignment: .leading)
        }
        .font(.body)
        .padding(.vertical, 7)
    }
}

struct PageSection<Content: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.title3.weight(.bold)).foregroundStyle(Page.text)
                Spacer()
                trailing.font(.subheadline).foregroundStyle(Page.secondary)
            }
            content
        }
    }
}

/// Small dashboard metrics use the same grid on Today and History.
struct Metric: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: icon).font(.body.weight(.medium)).foregroundStyle(Theme.lift)
                .frame(height: 20).accessibilityHidden(true)
            Text(value).font(.title3.bold().monospacedDigit()).foregroundStyle(Page.text)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption.weight(.medium)).foregroundStyle(Page.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(value)
    }
}

struct MetricStrip<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder var content: Content
    var body: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 12))
        layout { content }.padding(16).panel()
    }
}

extension View {
    func panel() -> some View {
        background(Page.fill, in: RoundedRectangle(cornerRadius: Page.radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Page.radius, style: .continuous)
                .strokeBorder(Page.text.opacity(0.055), lineWidth: 1).allowsHitTesting(false) }
    }

    func eyebrow() -> some View {
        font(.caption.weight(.semibold)).tracking(1.1).textCase(.uppercase).foregroundStyle(Page.secondary)
    }

    func fieldSurface(active: Bool) -> some View {
        padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
            .background(Page.bg, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12)
                .strokeBorder(active ? Theme.lift : Page.divider, lineWidth: active ? 1.5 : 1)
                .allowsHitTesting(false) }
    }
}

/// The one strong button on a page: text-colored fill.
struct PrimaryButton: View {
    let title: String
    let icon: String
    var muted = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50).padding(.horizontal, 8).padding(.vertical, 2)
                .foregroundStyle(muted ? Page.text : Theme.onLift)
                .background(muted ? Page.fill : Theme.lift, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PrimaryPressStyle())
        .opacity(enabled ? 1 : 0.45)
    }
}

private struct PrimaryPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension View {
    /// Flat page background for lists and forms.
    func pageBackground() -> some View {
        scrollContentBackground(.hidden).background(Page.bg)
    }
}

extension Font {
    /// Big rounded numbers for loads, reps and timers.
    static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

/// Top-left arrow that closes a sheet, matching the back arrow on pushed screens.
struct BackButton: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { dismiss() } label: { Image(systemName: "chevron.left") }
            .accessibilityLabel("Back")
    }
}
