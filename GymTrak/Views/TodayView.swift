import SwiftUI

/// Opens a finished workout from anywhere (Today's recent list, History).
struct SessionRef: Hashable { let id: String }
/// Opens a recorded run.
struct RunRef: Hashable { let id: String }

/// Home with a single start or resume action.
struct TodayView: View {
    @Environment(Store.self) private var store
    @Environment(AppNav.self) private var nav
    @Environment(Connections.self) private var connections
    @AppStorage("gt_name") private var name = "Ivan"


    var body: some View {
        let db = store.db
        let now = Date()
        let todayKey = DateKey.key(now)

        NavigationStack {
            ScrollView {
                page(db, now: now, todayKey: todayKey)
                    .padding(.top, 8).padding(.bottom, 36)
            }
            .safeAreaPadding(.bottom, 8)
            .background(Page.bg)
            .navigationTitle(name.isEmpty ? "Today" : "Hi, \(name)")
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(Page.bg, for: .navigationBar)
            .navigationDestination(for: String.self) { DayScreen(date: $0).clearsDock() }
            .navigationDestination(for: SessionRef.self) { SessionDetailView(sessionId: $0.id).clearsDock() }
        }
    }

    @ViewBuilder
    private func page(_ db: Snapshot, now: Date, todayKey: String) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(DateKey.label(todayKey, "EEEE, MMMM d"))
                .font(.subheadline.weight(.medium)).foregroundStyle(Page.secondary)
                .accessibilityAddTraits(.isHeader)

            if let week = db.scheduleWeek(now) {
                properties(week, todayKey: todayKey)
                raceCard(db, todayKey: todayKey)
                PageSection("This week") {
                    OnTrackCard(week: db.trackWeek(today: now, synced: connections.runs), goals: db.goalLines(),
                                weights: connections.weights)
                }
                let record = db.activityRecord(today: now, runDates: connections.runDates)
                PageSection("Adherence") { CalendarKey() } content: {
                    TrackRecord(days: record, isRest: db.isRestDay)
                }
            } else {
                noSchedule
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Page.gutter)
    }

    // MARK: Properties

    @ViewBuilder
    private func properties(_ week: ProgramWeek, todayKey: String) -> some View {
        let db = store.db
        let slot = week.slot(DateKey.dow(Date()))
        let liftDay = db.day(slot?.liftDayId)
        let today = connections.activity[todayKey]

        VStack(alignment: .leading, spacing: 16) {
            PageSection("Today's plan") {
                VStack(alignment: .leading, spacing: 16) {
                    NavigationLink(value: todayKey) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 12) {
                                if let liftDay {
                                    VStack(alignment: .leading, spacing: 4) {
                                        let exercises = db.exercises(of: liftDay.id)
                                        HStack {
                                            Text(liftDay.name).font(.title.bold())
                                            if db.doneDates.contains(todayKey) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.lift) }
                                        }
                                        Text("\(exercises.count) \(exercises.count == 1 ? "exercise" : "exercises") · \(exercises.reduce(0) { $0 + $1.rows.count }) sets")
                                            .font(.subheadline).foregroundStyle(Page.secondary)
                                    }
                                } else if slot?.run == nil {
                                    Text("Rest day").font(.title.bold())
                                }
                                if let run = slot?.run {
                                    Label("\(todayKey == db.race?.date ? "Half marathon" : run.label.rawValue) · \(run.durationMin) min",
                                          systemImage: connections.runDates.contains(todayKey) ? "checkmark.circle.fill" : "figure.run")
                                        .font(liftDay == nil ? .title2.bold() : .subheadline.weight(.medium))
                                }
                                if db.openLift() != nil, db.nextSet() == nil {
                                    Text("All sets done. Resume to finish.").foregroundStyle(Page.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Page.tertiary)
                        }.foregroundStyle(Page.text).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if db.openLift() == nil {
                        if let liftDay { StartButton(day: liftDay, date: todayKey) } else { noSchedule }
                    }
                }
                .padding(20).panel()
            }

            if connections.healthConnected {
                MetricStrip {
                    Metric(title: "Steps", value: today.map { $0.steps.formatted() } ?? "—")
                    Metric(title: "Calories", value: today.map { "\(Int($0.calories.rounded()))" } ?? "—")
                    Metric(title: "Sleep", value: connections.sleepMinutes[todayKey].map(fmtSleep) ?? "—")
                }
            } else if connections.healthAvailable {
                Button("Connect Apple Health", systemImage: "heart") {
                    Task { await connections.connectHealth() }
                }.buttonStyle(ControlButtonStyle(wide: true))
            }
        }
    }

    @ViewBuilder
    private func raceCard(_ db: Snapshot, todayKey: String) -> some View {
        if let race = db.race, race.isActive(on: todayKey) {
            PageSection("Race") {
                NavigationLink {
                    RacePlanView().clearsDock()
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Half · \(DateKey.label(race.date, "MMM d"))").font(.title3.bold())
                            Spacer()
                            Text("\(max(0, RacePlanner.dayCount(from: todayKey, to: race.date))) days")
                                .foregroundStyle(Page.secondary)
                        }
                        if let g = race.goalSeconds {
                            Text("Goal \(fmtRaceTime(g))").font(.subheadline).foregroundStyle(Page.secondary)
                        }
                        if let run = race.runs[todayKey] {
                            Text("\(todayKey == race.date ? "Half marathon" : run.label.rawValue) · \(run.durationMin) min").foregroundStyle(Page.text)
                        }
                        if let reason = race.lastReason {
                            Text(reason).font(.subheadline).foregroundStyle(Page.secondary)
                        } else if let note = race.fitnessNote {
                            Text(note).font(.subheadline).foregroundStyle(race.goalOutOfReach ? Theme.warning : Page.secondary)
                        }
                    }
                    .foregroundStyle(Page.text)
                    .padding(20).panel()
                }
                .buttonStyle(.plain)
            }
        } else if db.isZone2Plan {
            PageSection("Run plan") {
                NavigationLink {
                    RunPlanView().clearsDock()
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Zone 2").font(.title3.bold())
                            Spacer()
                            Text(db.zone2WeekLabel(todayKey)).foregroundStyle(Page.secondary)
                        }
                        let started = todayKey >= (db.zone2Start ?? todayKey)
                        if let week = started ? db.scheduleWeek(DateKey.date(todayKey)) : db.weeks.first {
                            Text(week.slots.compactMap { $0.run.map { "\($0.durationMin)" } }.joined(separator: " / ")
                                 + (started ? " min this week" : " min in week 1"))
                                .foregroundStyle(Page.text)
                        }
                        if let change = db.latestRunChange(today: todayKey) {
                            Text(change.reason).font(.subheadline).foregroundStyle(Page.text)
                        }
                        Text("About \(fmtPace(db.zone2Pace(runs: connections.runs))). All easy.")
                            .font(.subheadline).foregroundStyle(Page.secondary)
                    }
                    .foregroundStyle(Page.text)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20).panel()
                }
                .buttonStyle(.plain)
            }
        } else {
            NavigationLink { RaceSetupView().clearsDock() } label: {
                HStack {
                    Text("Set a half marathon").foregroundStyle(Page.text)
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Page.tertiary)
                }
                .padding(20).panel()
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var noSchedule: some View {
        if store.db.openLift() == nil {
            if store.db.activeDays.isEmpty {
                PrimaryButton(title: "Create a lift day", icon: "plus") { nav.tab = .plan }
            } else {
                Menu {
                    ForEach(store.db.activeDays) { day in
                        Button(day.name) {
                            store.mutate { $0.startSession(day: day, options: StartOptions(coach: Coach.autoApply)) }
                            nav.showWorkout = true
                        }
                    }
                } label: {
                    PrimaryLabel(title: "Start a lift", icon: "play.fill", muted: true)
                }.buttonStyle(PressStyle())
            }
        }
    }
}

/// One row of history: title, detail, date. Lifts open their sets.
struct HistoryRow: View {
    let entry: HistoryEntry

    var body: some View {
        switch entry.kind {
        case .lift(let id):
            NavigationLink(value: SessionRef(id: id)) { label }.buttonStyle(.plain)
        case .run:
            NavigationLink(value: RunRef(id: String(entry.id.dropFirst(4)))) { label }.buttonStyle(.plain)
        }
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: entry.kind == .run ? "figure.run" : "dumbbell")
                .foregroundStyle(Page.secondary).frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(entry.title).foregroundStyle(Page.text)
                    if let o = entry.outcome { Tag(text: o.label, tint: o.color) }
                }
                Text(entry.detail).font(.subheadline).foregroundStyle(Page.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(DateKey.label(entry.date, "MMM d")).font(.subheadline).foregroundStyle(Page.secondary)
            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Page.tertiary)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

/// One day as a page: properties, the start button, exercises with coach targets, and the run.
struct DayScreen: View {
    let date: String
    @Environment(Store.self) private var store
    @Environment(Connections.self) private var connections

    var body: some View {
        let db = store.db
        let d = DateKey.date(date)
        let todayKey = DateKey.key(Date())
        let week = db.scheduleWeek(d)
        let slot = week?.slot(DateKey.dow(d))
        let liftDay = db.day(slot?.liftDayId)
        let exercises = liftDay.map { db.exercises(of: $0.id) } ?? []
        let done = db.doneDates.union(connections.runDates).contains(date)
        let title = liftDay?.name ?? (date == db.race?.date ? "Half marathon" : slot?.run?.label.rawValue) ?? "Rest day"

        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 0) {
                    PropertyRow(icon: "calendar", label: "Date") { Text(DateKey.label(date, "EEEE, MMMM d")) }
                    PropertyRow(icon: "circle.dashed", label: "Status") {
                        Text(done ? "Done" : (slot?.isRest ?? true) ? "Rest" : date == todayKey ? "Today" : date < todayKey ? "Missed" : "Upcoming")
                    }
                    if !exercises.isEmpty {
                        PropertyRow(icon: "list.bullet", label: "Exercises") { Text("\(exercises.count)") }
                    }
                    if let run = slot?.run {
                        PropertyRow(icon: "figure.run", label: "Run") {
                            HStack(spacing: 8) { Text("\(run.durationMin) min"); Tag(text: run.label.effort) }
                        }
                    }
                    if let liftDay {
                        StartButton(day: liftDay, date: date).padding(.top, 14)
                    }
                }

                if !exercises.isEmpty {
                    PageSection("Exercises") {
                        VStack(spacing: 0) {
                            ForEach(exercises) { ex in
                                let a = CoachCache.shared.advice(db, for: ex, today: date)
                                // Two columns: name left, target right. Every row lines up the same way.
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(ex.name).foregroundStyle(Page.text).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 8)
                                    Text(a.target).fontWeight(.semibold).foregroundStyle(Page.text).monospacedDigit()
                                        .lineLimit(1)
                                }
                                .padding(.vertical, 10)
                                if ex.id != exercises.last?.id { Rectangle().fill(Page.divider).frame(height: 1) }
                            }
                        }
                    }
                }

                if let run = slot?.run {
                    PageSection("Run") {
                        VStack(alignment: .leading, spacing: 0) {
                            PropertyRow(icon: "gauge.with.dots.needle.33percent", label: "Effort") { Text(run.label.effort) }
                            PropertyRow(icon: "heart", label: "Heart rate") { Text("\(zoneLabel(run.hrZoneMin, run.hrZoneMax)) bpm") }
                            if run.label.isEasy {
                                let advice = week.map { runAdvice(db, run, schedule: $0) }
                                PropertyRow(icon: "location", label: "Distance") {
                                    Text("About \(milesMatchingPace(advice?.pace, minutes: run.durationMin, race: db.raceActive(on: date), runs: connections.runs, today: todayKey))")
                                }
                            }
                        }
                        if let notes = run.notes { Text(notes).font(.subheadline).foregroundStyle(Page.text) }
                        if let logged = connections.run(on: date) {
                            PropertyRow(icon: "checkmark", label: "Done") { Text(logged.summary) }
                        } else if let week {
                            RunCoachRow(advice: runAdvice(db, run, schedule: week))
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .background(Page.bg)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Page.bg, for: .navigationBar)
    }
}

extension DayScreen {
    /// The Zone 2 plan gives its own minutes, pace step and cues; otherwise the run coach reads recent runs.
    fileprivate func runAdvice(_ db: Snapshot, _ run: RunPrescription, schedule: ProgramWeek) -> RunAdvice {
        if db.followsZone2(on: date) { return db.zone2Advice(run, runs: connections.runs) }
        return RunCoach.advice(run, date: date, schedule: schedule, runs: connections.runs, followPlan: db.raceActive(on: date))
    }
}

/// Start, Resume, or Do Again for one lift day on one date.
struct StartButton: View {
    let day: Day
    let date: String
    @Environment(Store.self) private var store
    @Environment(AppNav.self) private var nav
    @Environment(RestTimer.self) private var rest
    @State private var confirmDiscard = false

    var body: some View {
        let db = store.db
        let open = db.openLift()
        let isOpen = open?.dayId == day.id && open?.slotDate == date
        let done = db.sessions.contains { $0.slotDate == date && $0.finishedAt != nil && !$0.isDeleted && !$0.isRun && $0.dayId == day.id }
        PrimaryButton(title: isOpen ? "Resume" : done ? "Do again" : "Start workout",
                      icon: isOpen ? "arrow.uturn.forward" : "play.fill",
                      muted: done && !isOpen) {
            if isOpen { nav.showWorkout = true }
            else if let open, open.dayId != day.id || open.slotDate != date { confirmDiscard = true }
            else { proceed() }
        }
        .confirmationDialog("Discard other workout?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard and start", role: .destructive) { rest.stop(); proceed(replacing: true) }
        }
    }

    private func proceed(replacing: Bool = false) {
        store.mutate { $0.startSession(day: day, options: StartOptions(scheduledDate: date, coach: Coach.autoApply), replacingOpen: replacing) }
        nav.showWorkout = true
    }
}

/// Icon hugging the first line of text.
struct CoachLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) { configuration.icon; configuration.title }
    }
}

/// "Shoot for 40 min" with the pace and a few how-to lines.
struct RunCoachRow: View {
    let advice: RunAdvice

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Shoot for \(advice.target)").font(.headline).foregroundStyle(Page.text)
            if let pace = advice.pace { Text(pace).font(.subheadline).foregroundStyle(Page.text) }
            ForEach(advice.cues, id: \.self) { cue in
                Text("• \(cue)").font(.subheadline).foregroundStyle(Page.secondary)
            }
        }
    }
}

/// A short quiet label, like "Zone 2" or "Finished". Plain text: only buttons get a filled shape.
struct Tag: View {
    let text: String
    var tint: Color? = nil

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(tint ?? Page.secondary)
    }
}

extension LiftOutcome {
    var label: String {
        switch self {
        case .finished: "Finished"
        case .almost: "Almost"
        case .skipped: "Skipped"
        }
    }

    var color: Color {
        switch self {
        case .finished: Color(light: 0x2DA44E, dark: 0x3FB950)
        case .almost: Color(light: 0xBF8700, dark: 0xE3B341)
        case .skipped: Color(light: 0xCF222E, dark: 0xF85149)
        }
    }
}

/// A month of training, one row per week (Sun–Sat). Green lift, blue run, split down the middle on days with both;
/// faded when missed. Rest days get a moon; unknown days and the future stay gray. Tap a colored day to open it.
struct TrackRecord: View {
    let days: [ActivityDay]
    var isRest: (String) -> Bool = { _ in false }
    /// History's week: shows its month, dims every other day, and hides the month arrows.
    var focus: ClosedRange<String>? = nil
    /// Called when a day is tapped, alongside opening it (History uses it to move to that week).
    var onPick: ((String) -> Void)? = nil
    @State private var monthOffset = 0

    var body: some View {
        let cal = DateKey.calendar
        let thisMonth = cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
        let month = focus.map { f in
            let d = DateKey.date(f.lowerBound)
            return cal.date(from: cal.dateComponents([.year, .month], from: d)) ?? d
        } ?? cal.date(byAdding: .month, value: monthOffset, to: thisMonth) ?? thisMonth
        let monthKey = String(DateKey.key(month).prefix(7))
        let byDate = Dictionary(days.map { ($0.date, $0) }, uniquingKeysWith: { a, _ in a })
        let weeks = Self.weeks(of: month, through: focus?.upperBound)
        let letters = ["S", "M", "T", "W", "T", "F", "S"]
        let todayKey = DateKey.key(Date())
        let earliest = days.first.map { String($0.date.prefix(7)) } ?? monthKey

        VStack(spacing: 4) {
            HStack {
                // Arrows only show when there's a month to go to.
                let canBack = focus == nil && monthKey > earliest
                let canForward = focus == nil && monthOffset < 0
                if focus == nil {
                    Button { monthOffset -= 1 } label: { IconControl(systemName: "chevron.left") }
                        .disabled(!canBack).opacity(canBack ? 1 : 0)
                        .accessibilityLabel("Previous month")
                }
                Spacer()
                Text(DateKey.label(DateKey.key(month), "MMMM yyyy")).font(.subheadline.weight(.semibold)).foregroundStyle(Page.text)
                Spacer()
                if focus == nil {
                    Button { monthOffset += 1 } label: { IconControl(systemName: "chevron.right") }
                        .disabled(!canForward).opacity(canForward ? 1 : 0)
                        .accessibilityLabel("Next month")
                }
            }
            .buttonStyle(PressStyle())
            .padding(.horizontal, -4)               // the circles line up with the grid, not their tap areas
            .padding(.bottom, focus == nil ? 4 : 8)

            Grid(horizontalSpacing: 6, verticalSpacing: 4) {
                GridRow {
                    ForEach(letters.indices, id: \.self) { i in
                        Text(letters[i])
                            .font(.caption2.weight(.medium)).foregroundStyle(Page.tertiary)
                    }
                }
                ForEach(weeks, id: \.self) { week in
                    GridRow {
                        ForEach(week, id: \.self) { key in
                            cell(key, inMonth: key.hasPrefix(monthKey) || focus?.contains(key) == true,
                                 day: byDate[key], isToday: key == todayKey)
                                .opacity(focus.map { $0.contains(key) ? 1 : 0.45 } ?? 1)
                        }
                    }
                }
            }

        }
    }

    @ViewBuilder
    private func cell(_ key: String, inMonth: Bool, day: ActivityDay?, isToday: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let resting = inMonth && day == nil && isRest(key)
        // Solid when everything planned happened, so the number reads dark on color.
        let solid = day.map { $0.lift != .missed && $0.run != .missed } ?? false
        let tile = shape
            .fill(inMonth ? (resting ? Self.restFill : Page.fill) : .clear)
            .overlay {
                if inMonth, let day {
                    HStack(spacing: 0) {
                        if let m = day.lift { Rectangle().fill(DayColor.lift.opacity(m == .done ? 1 : 0.3)) }
                        if let m = day.run { Rectangle().fill(DayColor.run.opacity(m == .done ? 1 : 0.3)) }
                    }
                    .clipShape(shape)
                }
            }
            .overlay(shape.strokeBorder(isToday ? Theme.lift : .clear, lineWidth: 1.5))
            .overlay {
                if inMonth {
                    VStack(spacing: 1) {
                        Text(DateKey.label(key, "d"))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                        if resting {
                            Image(systemName: "moon.zzz.fill").font(.system(size: 9, weight: .semibold))
                        }
                    }
                    .foregroundStyle(solid ? Color.black.opacity(0.86) : day != nil ? Page.text : resting ? Self.restInk : Page.tertiary)
                }
            }
            .frame(minHeight: 38, idealHeight: 40, maxHeight: 44)
            .frame(maxWidth: .infinity)
            .contentShape(shape)

        if inMonth {
            // Every day opens: a logged workout opens its sets, any other day opens the day.
            Group {
                if let id = day?.sessionId {
                    NavigationLink(value: SessionRef(id: id)) { tile }
                } else {
                    NavigationLink(value: key) { tile }
                }
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { onPick?(key) })
            .accessibilityLabel([DateKey.label(key, "EEEE, MMMM d"),
                                 day?.lift.map { $0 == .done ? "Lifted" : "Missed lift" },
                                 day?.run.map { $0 == .done ? "Ran" : "Missed run" },
                                 resting ? "Rest" : nil].compactMap { $0 }.joined(separator: ", "))
        } else {
            tile.accessibilityHidden(true)
        }
    }

    /// Rest days: gray with a sleeping moon, kept clear of the run blue.
    static let restFill = Page.fill
    static let restInk = Page.secondary

    /// Adds a row when `through` (the Sunday ending a Monday–Sunday week) falls past the grid's last row.
    static func weeks(of month: Date, through: String?) -> [[String]] {
        var out = weeks(of: month)
        if let through, let last = out.last?.last, through > last {
            out.append((1...7).map { DateKey.addDays(last, $0) })
        }
        return out
    }

    /// The month's days as Sunday-first weeks, padded with the neighboring months' days.
    static func weeks(of month: Date) -> [[String]] {
        let cal = DateKey.calendar
        let last = DateKey.key(cal.date(byAdding: DateComponents(month: 1, day: -1), to: month) ?? month)
        // Calendar weekday: 1 = Sunday, so step back to the Sunday on or before the 1st.
        var start = DateKey.addDays(DateKey.key(month), 1 - cal.component(.weekday, from: month))
        var out: [[String]] = []
        while start <= last {
            out.append((0..<7).map { DateKey.addDays(start, $0) })
            start = DateKey.addDays(start, 7)
        }
        return out
    }
}

/// Calendar colors for each kind of training.
enum DayColor {
    static let lift = Color(light: 0x2DA44E, dark: 0x3FB950)
    static let run = Color(light: 0x0969DA, dark: 0x58A6FF)
}

/// The calendar's key: lift, run, rest.
private struct CalendarKey: View {
    var body: some View {
        HStack(spacing: 10) {
            swatch(DayColor.lift, "Lift")
            swatch(DayColor.run, "Run")
            HStack(spacing: 4) {
                Image(systemName: "moon.zzz.fill").font(.system(size: 9, weight: .semibold)).foregroundStyle(TrackRecord.restInk)
                Text("Rest")
            }
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }

    private func swatch(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 8, height: 8)
            Text(label)
        }
    }
}

/// Distance that matches the pace on the same page. Falls back to the Zone 2 estimate.
func milesMatchingPace(_ pace: String?, minutes: Int, race: Bool, runs: [RunActivity], today: String) -> String {
    if let pace, let mid = midpointPace(pace), mid > 0 {
        return String(format: "%.1f mi", Double(minutes) / mid)
    }
    if race, let easy = RacePlanner.fitness(runs: runs, today: today).easyPace, easy > 0 {
        return String(format: "%.1f mi", Double(minutes) / easy)
    }
    return Zone2.milesLabel(minutes)
}

/// "9:17–9:32 /mi" → 9.4 minutes per mile.
func midpointPace(_ text: String) -> Double? {
    let clocks = text.split(whereSeparator: { !$0.isNumber && $0 != ":" }).compactMap { part -> Double? in
        let bits = part.split(separator: ":")
        guard bits.count == 2, let m = Double(bits[0]), let s = Double(bits[1]) else { return nil }
        return m + s / 60
    }
    guard !clocks.isEmpty else { return nil }
    return clocks.reduce(0, +) / Double(clocks.count)
}

/// 432 → "7h 12m".
func fmtSleep(_ minutes: Double) -> String {
    let m = Int(minutes.rounded())
    return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
}
