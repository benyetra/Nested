# Nested — Newborn Tracker

A private, two-parent iOS app that logs every feed, diaper, nap and pump in under 3 seconds, syncs between both parents' phones through iCloud, and turns the history into predictions and trends. It's built from the *Newborn Tracker PRD*. (Repository: Nested; the app is called Nested.)

## Layout

| Path | What |
| --- | --- |
| `NestedKit/Sources/NestedCore` | Pure logic with no Apple-only frameworks: units, predictions, gentle flags, alarm rules, daily stats, CSV |
| `NestedKit/Sources/NestedData` | SQLiteData schema, migrations, `EventStore` (all writes), snapshot (all reads), CloudKit sync setup |
| `App/` | SwiftUI app: Now, Timeline, Trends, Settings, log sheets, and services (AlarmKit, ActivityKit, notifications, Worker push, Foundation Models summary, PDF report) |
| `Shared/` | Compiled into the app, widgets and watch: App Intents catalog, Live Activity attributes, process-wide store, widget timeline provider |
| `Widgets/` | Lock Screen and Home Screen widgets, Control Center controls, Live Activity / Dynamic Island |
| `Watch/`, `WatchWidgets/` | Apple Watch app and complications |
| `Tests/` | Swift Testing tests for every App Intent (hosted in the app) |
| `worker/` | Cloudflare Worker that sends APNs Live Activity and background pushes to the partner's phone |
| `mcp/` | MCP server that turns Huckleberry exports, or text and screenshots from other trackers (Nanit…), into a file Nested imports |
| `project.yml` | XcodeGen spec (source of truth for targets, entitlements and capabilities) |

## Build

```sh
open Nested.xcodeproj
```

`Nested.xcodeproj` is committed, so you can just open it and keep your Xcode signing changes. You only need XcodeGen when you add or remove files or targets, or change `project.yml`: `brew install xcodegen && xcodegen generate`. Entitlements and capabilities live in `project.yml`, so regenerating keeps them; edit them there, not in Xcode's Signing & Capabilities tab, or a later regenerate will overwrite your change. (New Swift files inside existing folders need no regenerate if you add them from Xcode.)

To run the logic tests without Xcode: `cd NestedKit && swift test`. They also run on Linux; install `libsqlite3-dev` first.

## One-time Apple setup

Use the Apple Developer account for team `87A6J7UY87`.

1. **Identifiers.**
   - Register these App IDs:
     - `com.yetra.nest`
     - `com.yetra.nest.widgets`
     - `com.yetra.nest.watchkitapp`
     - `com.yetra.nest.watchkitapp.widgets`
   - Create the App Group `group.com.yetra.nest` and the iCloud container `iCloud.com.yetra.nest`.
   - Enable these for the targets that use them (see the `*.entitlements` files): App Groups, iCloud (CloudKit), Push Notifications, and Time Sensitive Notifications.
2. **CloudKit schema.** Run a development build once on a device so that SQLiteData creates the record types. Then use **Deploy Schema Changes to Production** in the CloudKit Console before TestFlight. Do both again after a schema change: the `feedingGuides` table is new in schema v8, and won't sync in TestFlight until it's deployed.
3. **Sharing.** Bennett creates the baby, then goes to Settings → Share with your partner and sends the invite in Messages. Yvette opens the link once.
4. **Worker** (optional, Phase 2). This lets a timer started on one phone appear on the other phone's Lock Screen even when Nested isn't running there. It also stops the partner's alarm within seconds. Setup is in `worker/README.md`. Then set `NEST_WORKER_URL` and `NEST_WORKER_KEY` in `project.yml`, or in Xcode Cloud environment variables.

## How the PRD maps to code

- **Weaning plan.** Engine in `NestedCore/Weaning.swift` and `WeaningGuidance.swift`; screens in `App/Weaning/`.
- **Feed size guide.** Suggests the next bottle's size from weight, age, contents and feeds per day, or says why there's no number.
  - Engine, settings model and copy are `NestedCore/FeedSizeGuide.swift`, `FeedingGuide.swift` and `FeedSizeText.swift`.
  - Screens are in `App/FeedSize/`: the line and "Why?" sheet on the bottle sheet, the nursing reference (cues and, unless something is flagged, an average feed and today's counts, never an estimate of this one), and Settings → Feed size guide. The sleep plan and weaning screens show the size too.
  - The settings, including the shared due date, are one synced `feedingGuides` row per baby. Its id is the baby's id, so two phones setting up offline make one row. Nothing writes it in the background, because a blank write could replace the other phone's setup; `DueDateSync` only copies the due date to the phone. Setup can't be saved until a parent says whether the baby was born before the due date, so a "no" on both phones is always someone's answer. The due date picker starts on the birth date and saves only a later day, so a date nobody picked is never shared.
  - The bottle sheet still opens on the usual amount. One-tap logging (widget, watch, Siri, notification) uses the setup's contents and the suggestion only when no bottle has been logged. With no suggestion it logs 90 ml, or the most for the age if that's less.
  - A pediatrician's amount always shows the date it was set. After 4 weeks the bottle sheet and "Why?" ask for a check that it's still right.
- **Log in one gesture.** Every action is an App Intent in `Shared/Intents/NestedIntents.swift`. The same intents are used by:
  - Home Screen widget buttons
  - Control Center / Lock Screen controls
  - Siri phrases (`App/Intents/NestedShortcuts.swift`)
  - Live Activity buttons
  - AlarmKit buttons
  - the Shortcuts app

  Write intents are `LiveActivityIntent`s compiled into both the app and the widget extension, so they run in the app process where the sync engine lives. If one runs in the extension anyway, the extension writes through a deferred sync engine and posts a Darwin notification, and the app uploads the change.
- **Shared instantly.**
  - Writes land in the local SQLite file first (App Group), then SQLiteData's `SyncEngine` syncs them to CloudKit and shares them with the partner through `CKShare`.
  - `SideEffects` watches the database, so remote and local changes alike reload widgets and controls, reschedule the alarm and reconcile Live Activities.
- **Timers survive everything.**
  - A running timer is a row with a nil `endedAt`, and all elapsed time is computed from stored times.
  - Nursing sides are `NursingSegment` rows, so pause and switch work from either phone.
- **Undo, not confirm.** Every write shows a 5-second undo toast (`AppModel.perform`). Delete-all is the only confirmation dialog.
- **Conflict rule.** Every edit writes the previous version to `entryRevisions`. The entry editor shows them under "Earlier versions".
- **Night feed alarm.**
  - Feeds auto-arm the single `feedAlarms` row, which is keyed by baby, so there's only ever one alarm (`EventStore.autoArm`).
  - Each phone schedules its own AlarmKit alarm from that row (`FeedAlarmService`) and reports its armed state for the bedtime confirmation.
  - Stop, Feeding now and Snooze update the shared row, and the partner's phone follows.
- **Predictions and flags.** `NestedCore/Predictions.swift` and `HealthFlags.swift` are covered by fixture tests: regular pattern, cluster feeding, growth spurt, missing data.

## CI and TestFlight

- **CI** (`ci.yml`) runs for every pull request and push to `main`. Pull requests use only GitHub's machines. For pushes to `main` and manual runs, the app build and intent tests run on a self-hosted Mac (`[self-hosted, macOS]`, Bennett's MacBook Air), in a simulator called "Nested CI" that the job creates.
- **TestFlight** (`testflight.yml`) archives and uploads after CI passes on `main`, on the same Mac. It must be awake and online; a job waits up to 24 hours for it. Register or check the runner under **Settings → Actions → Runners**. Don't commit registration tokens.
- **This repo is public**, so a pull request must never run on that Mac. Keep pull requests in `ci.yml` on GitHub's machines, and keep **Settings → Actions → General → Approval for running fork pull request workflows** set to **Require approval for all external contributors**.

## Deviations and known limits

- **Weaning plan** has no App Intents, widgets or watch surface, no pump-taper schedule for exclusive pumpers, and no solids.
- **Feed size guide** is Phase 1:
  - No Now card, widget or Siri answer shows the suggestion yet (Phase 2).
  - The weight reference is WHO girls only.
  - It works out amounts for the first 6 months only. It also doesn't work one out for a baby born 3 or more weeks early, after slow gain, or for fortified or specialized milk. A pediatrician's amount entered in its settings is shown in all of these cases.
  - It ignores weigh-ins before day 5 when judging rate of gain, because of early weight loss. It counts a baby as under birth weight only from a weigh-in on day 10 or later. The growth insights in Trends follow both rules.
  - "Gaining well" needs a weigh-in from the last 21 days. Slow gain has no such limit.
- **Deployment target is iOS 26 / watchOS 26, not iOS 27.** Every framework the PRD relies on (AlarmKit, Foundation Models, Liquid Glass, controls) shipped in 26, and the app runs on iOS 27. Change `deploymentTarget` in `project.yml` to require 27.
- **Alarm sound.** AlarmKit doesn't expose a volume ramp, so the alarm uses the system alarm sound.
- **Snooze** is implemented as "move the shared alarm 10 minutes later", so both phones snooze together.
- **Only one phone** / **shift mode.**
  - With "Who rings: only one phone", the phone that rings is chosen by owner name.
  - Shift mode rings the parent who did *not* log the feed. It needs both phones set up.
- **LocalPrefs.** The PRD's private `LocalPrefs` table is App Group `UserDefaults` (`DevicePrefs`) instead, because it's per-device and never synced.
- **Design skills.** The `emilkowalski/skills` install from the PRD (`npx skills@latest add emilkowalski/skills`) is left for you to run in this repo.
