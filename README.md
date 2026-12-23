# GymTrak

A personal lifting and running tracker for iPhone, written in SwiftUI. It's the native rewrite of the [GymTrak web app](https://github.com/Ivan-Shishkin-Dev/GymTrak). Built for one person: no accounts, no server, and all data stays on the phone.

## What it does

| Screen | What's on it |
| --- | --- |
| **Today** | Greeting and date. Today's Lift and Run tiles, Start workout, Steps, Calories and Sleep from Apple Health. Adherence calendar. |
| **Workout** | The live workout. One set at a time with big − / + controls, or every exercise in a list. Rest timer, coach targets, PRs. |
| **History** | One Monday–Sunday week at a time, lit up on a month calendar (tap a day to jump to its week): workouts, runs, miles, average workout time, and each finished session. |
| **Plan** | Lift days and their exercises (the source of truth for weights), the weekly schedule, and an optional half-marathon plan. |
| **Settings** | Name, accent color, Apple Health, coach, notifications, rest timer, backup export/import. |

### Editing a workout

Open **Plan**, choose a day and tap an exercise name or **Add exercise**. The form keeps all changes local until **Save**. Use the menu on a set to duplicate or remove it. Drag a handle to change order, or choose **Move up** or **Move down** from the exercise menu.

During a workout, tap a number to type or use the step buttons. Changing a set also updates later unfinished sets that still match it. **Log set** records the current set from either Set or All. **Later** moves the exercise to the end. **All** lets you add and edit exercises, and hold one to drag it into a new order. Undo reverses recent changes while the workout screen is open. Finish is in the ••• menu until every set is logged. Minimize to resume later.

The workout has its own exercise list. Changes stay in this session by default. Select **Save to plan** for individual exercises or turn on **Save order to plan on finish** in the workout's ••• menu. Finish copies the selected exercises with completed loads and the remaining prescribed sets. Removing an exercise during a workout never deletes it from the plan. Discard cancels pending saves. **Undo finish** reopens your logged sets and reverses the plan changes.

### Adherence calendar

A month at a time, Sunday to Saturday. Tap a colored day to open it.

- **Green**: lifted. **Blue**: ran. **Half and half**: did both.
- **Faded**: planned but missed.
- **Gray with a moon**: rest day (no lift and no run planned).
- **Plain gray**: before the program started, or still ahead.

### Coach

Targets come from your own history, not a fixed program (`GymTrak/Model/Coach.swift`).

- Built for size, not max strength. Compound lifts aim for **6 reps**, everything else for **8** (Plan → exercise → Compound; guessed from the name).
- Log **Reps left** (0, 1, 2, 3+) on each exercise's top set. Hit every rep and it sets the pace: 3+ left adds two steps, 2 left adds one, 1 left adds one after two clean sessions, 0 left repeats. With nothing logged it adds one step after two clean sessions.
- Changing the rep goal moves the weight to match (Epley estimate).
- Miss a rep or so: same weight, get the reps. Miss twice: drop about 5%.
- After a dip, it works back up toward a weight you've already lifted.
- A top-set jump of over 30% between sessions counts as a new machine or setup, so it starts fresh.
- During a workout it nudges the next set up or down.
- With **Auto-set weights** on (Settings), new workouts start already filled with the coach's targets.

### Runs

Record runs with the Apple Watch Workout app (or Strava synced to Apple Health). GymTrak reads them from Apple Health and sets each planned run from the ones before it (`RunCoach` in `Coach.swift`). A run counts as the type planned on its weekday.

- **Easy and long runs**: +10% time (at most +10 min) when your heart rate stayed in zone last time. Same length if it ran high or this week's miles are already 20% over last week's.
- **Pace**: from your recent easy runs that stayed in zone. After a run where HR ran high, the target pace slows.
- **Tempo, intervals, time trial**: the plan's length; pace from your last run of that type (about 5 s/mi faster if HR stayed under the cap), or from your easy pace.
- **Deload weeks**: about 80% of the time.

### Half marathon

Plan → **Half marathon**, or Today → **Set a half marathon**. Default race day is the Saturday nearest two months from today; change it if needed. Goal time is optional. With enough recent runs, GymTrak suggests a stretch time and shows what it used. Thin data says so instead of inventing a number.

The weekly lift and run schedule stays saved. Until race day, planned runs overlay that week: easy, long, threshold or race-pace work, then a taper and the race. Volume grows from what you already run. Weekly miles rise at most 10% from the previous week, counting every session after rounding, except the week after a cutback, which may return to the week before the cutback plus that step. About every fourth week is a cutback: the long run and the weekly total both drop. The long run grows at most 1 mile a week and never past 12. How far it can grow past the starting longest run depends on the time left. Easy and quality runs shrink first if the week would otherwise go over, and the long run stays near half the week. If current mileage is too low to prepare safely in the time left, the cap stays and the app says so. Hard runs stay off the day after heavy legs when the week allows it. A missed or short long run keeps later long runs within about 1 mile of the longest run actually completed, and that hold lasts for the rest of the plan. After two missed long runs in a row, the next one restarts from the longest run in about the last 3 weeks. One missed week resumes at about 85% of the last completed build week, two missed weeks at about 70%, and three or more at about 50%. An empty week never becomes the base. A short long run holds the previous long-run level instead of dropping to the short distance. A run a day early or late still counts. Missed miles are not added later. A hot run or poor sleep, resting heart rate or HRV turns the next hard day easy. A quality run that was easier than planned, compared with your own hard pace, steps the next one up a little. After the race, or when you remove it, the normal week comes back.

Health data stays on the phone.

Each exercise has a **Step** (Plan → exercise): how much one tap of − / + changes the weight.

**Warm-ups** (Plan → exercise): two optional sets before the working sets, 50% of the top set × 8, then 80% × 4 the first time, then whatever you used last. They rest 2 minutes, don't count toward the sets total, and the coach never sees them (`Model/Warmups.swift`; stored in `Snapshot.warmups`, apart from `sets`). Skip them with **Skip warm-ups**, or just start a working set.

### Load types

Every exercise picks how its weight is written (`LoadType` in `Models.swift`, grammar in `Load.swift`). The stored value is always a string.

| Type | Examples |
| --- | --- |
| Weight | `225 lb` |
| Dumbbell | `70 lb` (each hand) |
| Machine | `10` (pin) · `120 lb` · `Max` · `Max + 10` |
| Plates | `6 pl` · `5 pl + 25` |
| Body | `BW` · `+70` (added) · `−25` (assisted) |
| Other | free text, kept as typed |

### Notifications

Planned 7 days ahead and rebuilt every time the data changes (`GymTrak/Store/Notifier.swift`). Each can be turned off in Settings.

| When | Title | Body |
| --- | --- | --- |
| 7:00 AM on a training day | "Lower A today" | none |
| 8:00 PM if it's not logged | "Lower A isn't logged yet" | "Still time to keep the week clean." |
| Sunday 7:00 PM | "Your week" | "4 of 5 workouts", then "9.1 mi" on the next line |
| When rest ends | "Rest's up" | "Time for the next set." |

### Beyond the app

- **Live Activity**: the rest countdown and the next set, on the lock screen and in the Dynamic Island.
- **Apple Health**: reads runs, steps, calories, sleep, resting heart rate, HRV and VO2 max. Saves lifts.
- **Strava**: not connected directly. Turn on Strava → Settings → Applications, Services and Devices → Health, and Strava runs reach GymTrak through Apple Health.

## Requirements

- macOS with **Xcode 27** or newer. The app targets iOS 26.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`
- A paid Apple Developer team, for Apple Health, the App Group, and installing on a phone

## Setup

1. Generate the Xcode project:
   ```bash
   xcodegen generate
   ```
2. Set your team in `Config.xcconfig` (`DEVELOPMENT_TEAM`).
3. Open `GymTrak.xcodeproj` and press ⌘R.

### Install on an iPhone from the terminal

Turn on Developer Mode on the phone first (Settings → Privacy & Security). Keep the phone unlocked while it installs.

```bash
xcodebuild -scheme GymTrak -destination 'generic/platform=iOS' -derivedDataPath build -allowProvisioningUpdates build
```

```bash
xcrun devicectl list devices
```

```bash
xcrun devicectl device install app --device <DEVICE_ID> build/Build/Products/Debug-iphoneos/GymTrak.app
```

Installing over the app keeps its data.

### Move data onto a phone

A fresh install starts from the built-in plan. To copy a data file over:

```bash
xcrun devicectl device copy to --device <DEVICE_ID> --domain-type appDataContainer --domain-identifier dev.ivanshishkin.gymtrak --source gymtrak.json --destination Documents/gymtrak.json
```

Or use **Settings → Export Backup / Import Backup**.

### Launch flags

| Flag | Effect |
| --- | --- |
| `-demo` | Uses a separate `gymtrak-demo.json` and synthetic demo runs, so you can try things without touching real data |
| `-holdLoading` | Keeps the launch animation on screen |

## Tests

Swift Testing, in `GymTrakTests/GymTrakTests.swift`. They cover the pure logic: loads, the coach, warm-ups, history, the adherence calendar, notifications, the half-marathon plan.

```bash
xcodebuild test -scheme GymTrak -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max'
```

## How it's built

- **One snapshot.** The whole database is one `Snapshot` value (`Model/Models.swift`): days, exercises, the schedule, sessions and sets. Its JSON shape matches the web app's `gt_state`.
- **One store.** `Store/Store.swift` holds the snapshot in memory and writes `Documents/gymtrak.json` after every change. The iPhone's iCloud Backup includes that file.
- **Pure changes.** Every edit is a plain function on `Snapshot` in `Model/Actions.swift`, run through `store.mutate { … }`. Reads work the same way: the coach, history, stats and notification plans are pure functions, which keeps them easy to test.
- **The store is in charge.** The Live Activity never touches the store; the app sends it a small summary, `RestActivityAttributes` (`Store/LiveRest.swift`). `RootView.refreshOutputs()` resends it, and replans notifications, whenever the data changes.

## Project layout

```
GymTrak/            iPhone app
  Model/            Snapshot types, actions, coach, history, loads, dates and schedule
  Store/            Store, rest timer, Live Activity, notifications, Apple Health
  Views/            Screens; Theme.swift has the colors and shared pieces
Shared/             Code used by more than one target (day summary, Live Activity)
Widgets/            The rest-timer Live Activity
GymTrakTests/       Unit tests
scripts/            make-icon.swift (draws the app icon)
docs/NEXT.md        Feature briefs
project.yml         XcodeGen spec (run `xcodegen generate` after adding or removing files)
```

## Conventions

- Matte black by default. Use the `Page` and `Theme` colors in `Views/Theme.swift`; never hardcode colors.
- Short labels, no filler text.
- Add a test for any new pure logic.
- Small commits, one change each.
