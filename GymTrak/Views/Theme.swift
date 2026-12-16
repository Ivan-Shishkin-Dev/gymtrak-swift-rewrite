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

    static let presets: [Preset] = [
        .init(id: "matte", name: "Matte", hex: 0xE8E8EA),
        .init(id: "green", name: "Green", hex: 0x34C759),
        .init(id: "blue", name: "Blue", hex: 0x0A84FF),
        .init(id: "purple", name: "Purple", hex: 0xBF5AF2),
        .init(id: "pink", name: "Pink", hex: 0xFF375F),
        .init(id: "red", name: "Red", hex: 0xFF453A),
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
        let saved = d.string(forKey: "gt_accent") ?? "matte"
        // An id that no longer exists (like the short-lived "mint") falls back to matte.
        accentID = saved == "custom" || Self.presets.contains { $0.id == saved } ? saved : "matte"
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
    static var onLift: Color { Color(light: 0xFFFFFF, dark: 0x191919) }
    /// Runs stay blue so they never look like lifts, unless blue is the accent.
    static var run: Color { Appearance.shared.accentID == "blue" ? .cyan : .blue }
    /// Switches: matte's off-white would hide the white knob, so it uses the original green.
    static var toggle: Color { Appearance.shared.accentID == "matte" ? .green : lift }
    static let warning = Color.orange
    /// Launch background, always dark.
    static let backdrop = Color(hex: 0x191919)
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
        if withDark ? level >= 0.26 : level <= 0.14 { return self }
        var result = self
        // Small steps, so a color moves only as far as it has to.
        for _ in 0..<60 {
            result = result.mix(with: withDark ? .white : .black, by: 0.05)
            if withDark ? result.luminance >= 0.26 : result.luminance <= 0.14 { break }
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

/// Flat page, warm gray text, hairline dividers. Light and dark.
enum Page {
    static let bg = Color(light: 0xFFFFFF, dark: 0x191919)
    static let text = Color(light: 0x37352F, dark: 0xD3D3D3)
    static let secondary = Color(light: 0x787774, dark: 0x9B9A97)
    static let tertiary = Color(light: 0x9A9A96, dark: 0x757575)
    static let divider = Color(light: 0xE9E9E7, dark: 0x2F2F2F)
    /// Cards and list rows.
    static let fill = Color(light: 0xF1F1EF, dark: 0x252525)
    /// Buttons. Nothing else uses it, so anything this color can be tapped.
    static let control = Color(light: 0xE1E0DC, dark: 0x3A3A39)
    static let gutter: CGFloat = 20
    /// Matches the corners iOS gives grouped lists.
    static let radius: CGFloat = 26
    static let controlRadius: CGFloat = 12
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

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(Page.secondary)
            Text(value).font(.title3.weight(.semibold).monospacedDigit()).foregroundStyle(Page.text)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore).accessibilityLabel(title).accessibilityValue(value)
    }
}

struct MetricStrip<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var size
    @ViewBuilder var content: Content
    var body: some View {
        let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16)) : AnyLayout(HStackLayout(spacing: 12))
        layout { content }.padding(.horizontal, 20).padding(.vertical, 16).panel()
    }
}

extension View {
    func panel() -> some View {
        background(Page.fill, in: RoundedRectangle(cornerRadius: Page.radius, style: .continuous))
    }

    func fieldSurface(active: Bool) -> some View {
        padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
            .background(Page.bg, in: RoundedRectangle(cornerRadius: Page.controlRadius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Page.controlRadius, style: .continuous)
                .strokeBorder(active ? Theme.lift : Page.divider, lineWidth: active ? 1.5 : 1)
                .allowsHitTesting(false) }
    }
}

// MARK: - Buttons

extension View {
    /// The look every button shares: a lighter fill with a hairline edge. `on` fills it with the accent.
    /// Use it directly on a Menu's label; plain buttons get it from `ControlButtonStyle`.
    func controlSurface(_ shape: some InsettableShape = RoundedRectangle(cornerRadius: Page.controlRadius, style: .continuous),
                        on: Bool = false) -> some View {
        foregroundStyle(on ? Theme.onLift : Page.text)
            .background(on ? Theme.lift : Page.control, in: shape)
            .overlay { shape.strokeBorder(Page.text.opacity(on ? 0 : 0.12), lineWidth: 1).allowsHitTesting(false) }
    }
}

/// A button with words on it.
struct ControlButtonStyle: ButtonStyle {
    /// Stretch to the full width.
    var wide = false
    /// Accent fill, for the main action.
    var prominent = false
    /// Shorter, for the end of a list row. The tap area stays 44 pt.
    var compact = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(ControlLabelStyle())
            .font(.subheadline.weight(.semibold))
            .lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 14)
            .frame(maxWidth: wide ? .infinity : nil, minHeight: compact ? 36 : 44)
            .controlSurface(on: prominent)
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

/// Icon and title side by side at one gap. Lists otherwise push the two far apart.
private struct ControlLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { configuration.icon; configuration.title }
    }
}

/// A round icon button's face, for Buttons (with `.plain`) and Menu labels alike.
struct IconControl: View {
    let systemName: String
    var size: CGFloat = 36
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.42, weight: .semibold))
            .frame(width: size, height: size)
            .controlSurface(Circle())
            .opacity(enabled ? 1 : 0.4)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
    }
}

/// Small print under a list section.
struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).foregroundStyle(Page.secondary) }
}

/// The main button on a page. `muted` is its quieter partner.
struct PrimaryButton: View {
    let title: String
    let icon: String
    var muted = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { PrimaryLabel(title: title, icon: icon, muted: muted) }
            .buttonStyle(PressStyle())
    }
}

/// PrimaryButton's face, shared with menus.
struct PrimaryLabel: View {
    let title: String
    let icon: String
    var muted = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Label(title, systemImage: icon)
            .labelStyle(ControlLabelStyle())
            .font(.headline)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 52)
            .controlSurface(RoundedRectangle(cornerRadius: 14, style: .continuous), on: !muted)
            .opacity(enabled ? 1 : 0.4)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

extension View {
    /// Flat page background for lists and forms.
    func pageBackground() -> some View {
        scrollContentBackground(.hidden).background(Page.bg).foregroundStyle(Page.text, Page.secondary)
    }
}

extension Font {
    /// Big rounded numbers for loads, reps and timers.
    static func number(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

extension View {
    /// Puts a tab's title in the top-left of the bar, level with its buttons, so every tab starts at the same height.
    func topLeftTitle(_ title: String) -> some View {
        navigationTitle(title)                      // still used for the back button
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: .title)
            .toolbarBackground(Page.bg, for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Text(title).font(.system(size: 34, weight: .bold)).foregroundStyle(Page.text)
                        .lineLimit(1).fixedSize().padding(.leading, -4).accessibilityAddTraits(.isHeader)
                }
                .sharedBackgroundVisibility(.hidden)
            }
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
