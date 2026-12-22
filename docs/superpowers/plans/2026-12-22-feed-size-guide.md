# Feed Size Guide (Phase 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Suggest a size for the next bottle from weight, age, contents and feeds per day, and show reassurance (never an estimate) for nursing feeds.

**Architecture:** A pure engine in `NestedCore` returns an amount with reasons, or the reason there is none. Settings live in one synced JSON row per baby and reach every screen through `NestedSnapshot`. Views only format what the engine returns.

**Tech Stack:** Swift 6, Swift Testing, SQLiteData/GRDB, SwiftUI (iOS 26 / watchOS 26). No new dependencies.

**Spec:** [Nested: Feed Size Guide — PRD](https://claude.ai/artifact/Mj5uKgqnXYizBQDP47GviN) (private Claude Doc). The sections this plan needs are copied under "Spec extract".

## Global Constraints

- Every write goes through `EventStore`. No view or intent touches the database.
- `NestedCore` stays free of Apple-only frameworks, so `swift test` runs on Linux.
- Shipped table SQL is frozen: add migration `v8`, edit nothing earlier. UUID primary key, no `UNIQUE`, `NOT NULL ON CONFLICT REPLACE DEFAULT`, one foreign key to `babies`.
- Don't add cases to `FeedingMode`: older partner versions couldn't decode the synced value.
- Don't add a dependency. Don't rename any identifier that keeps `nest`.
- Colours come from `EventKind.color`; animation from `Motion` through `withNestedAnimation`.
- User-facing words: "suggested" or "about", with a range. Never "should", "target", "goal" or "behind". No red, no progress ring.
- Every surface that explains the number shows "General guidance, not medical advice."
- After adding Swift files under `App/`, run `xcodegen generate` and commit `Nested.xcodeproj`.

## Spec extract

Daily need is divided by feeds per day, then capped per feed. The range is ±15%, or ±25% with no weigh-in; its top never passes the per-feed cap.

| Contents | Daily need | Daily limit |
| --- | --- | --- |
| Formula | 165 ml/kg | 960 ml |
| Breast milk | 150 ml/kg | 800 ml |
| Mixed (both in one bottle) | mean of the two limited values | – |

| Age in days | Feeds/day if unknown | Allowed | Most per feed |
| --- | --- | --- | --- |
| 0–6 | 8 | 8–12 | 2 oz |
| 7–27 | 8 | 8–12 | 4 oz |
| 28–60 | 8 | 7–12 | 5 oz |
| 61–121 | 7 | 6–12 | 6 oz |
| 122 to 6 months | 6 | 5–10 | 8 oz |

First week uses age alone: days 0–1 are 0.5 oz with no range; days 2–6 are 1.5 oz, range 1–2.

Rows below are the displayed amount (low–high), in oz then ml. They are the engine's golden tests.

| Weight, age, feeds | Formula | Mixed | Breast milk |
| --- | --- | --- | --- |
| 3.4 kg, 14 d, 8 | 2.25 (2–2.75) · 70 (60–80) | 2.25 (2–2.5) · 65 (55–75) | 2.25 (1.75–2.5) · 65 (55–75) |
| 4.6 kg, 32 d, 8 | 3.25 (2.75–3.75) · 95 (80–110) | 3 (2.5–3.5) · 90 (75–105) | 3 (2.5–3.25) · 85 (75–100) |
| 5.9 kg, 76 d, 7 | 4.75 (4–5.25) · 135 (115–160) | 4.25 (3.5–5) · 125 (105–145) | 3.75 (3.25–4.5) · 115 (95–130) |
| 6.9 kg, 137 d, 6 | 5.5 (4.5–6.25) · 160 (135–185) | 5 (4.25–5.75) · 145 (125–170) | 4.5 (3.75–5.25) · 135 (115–155) |

The bottle sheet opens on the **usual** amount. The suggestion is one tap away. One-tap logging (widget, watch, Siri, notification) keeps the usual amount whenever a bottle has been logged.

## Calls made in this plan

These fill gaps in the PRD. Task 8 copies them back into it.

1. **No number until setup is saved.** Being born early and fortified milk aren't knowable otherwise.
2. **A top-up hides the pediatrician's amount too.** That amount is for a full bottle, not one straight after nursing.
3. **One pediatrician's amount covers all contents.**
4. **A formula restriction applies only to bottles containing formula.** Breast milk is restricted by its own "fortified" switch.
5. **Slow gain is judged as of the latest weigh-in**, so the restriction doesn't lapse because nobody has weighed the baby lately.
6. **Half of a mixed bottle counts as formula** in the 32 oz check.
7. **Settings use the baby's ID as the row ID**, so two phones setting up offline make one row. The existing plan tables use random IDs and can duplicate; this plan doesn't change them.

## Review Focus

- A day with missed logging must not produce an oversized bottle (Task 2: 3 feeds/day at 5.9 kg gives 160 ml, not 320).
- Setup on both phones while offline must converge on one settings row (Task 4).
- A partner on a newer version may sync an unknown formula type; it must read as "other" and show no number, not lose the whole settings row (Task 1).
- Switching Contents after typing an amount must leave the typed amount alone (Task 6, manual check).
- Mistyped or future-dated weigh-ins must not drive the number (Task 2: ignores weights dated after now or not above zero).

## File Structure

| File | Responsibility |
| --- | --- |
| `NestedKit/Sources/NestedCore/FeedingGuide.swift` (new) | The saved settings and their enums |
| `NestedKit/Sources/NestedCore/FeedSizeGuide.swift` (new) | Constants, calculation, reasons for no number |
| `NestedKit/Sources/NestedCore/FeedSizeText.swift` (new) | All fixed copy and formatting, including VoiceOver text |
| `NestedKit/Sources/NestedCore/Growth.swift` | Inverse growth-curve lookup; intake insight uses the guide's constants |
| `NestedKit/Sources/NestedCore/HealthFlags.swift` | High-formula flag |
| `NestedKit/Sources/NestedData/{Schema,NestedDatabase,EventStore,Snapshot}.swift` | Table, sync registration, read/write, snapshot helpers |
| `NestedKit/Sources/NestedData/DueDateSync.swift` (new) | Moves the per-phone due date into the synced row |
| `App/FeedSize/FeedSizeViews.swift` (new) | Suggestion line, nursing reference, Why sheet |
| `App/FeedSize/FeedSizeSettings.swift` (new) | Setup and settings page |

---

### Task 1: Settings model

**Files:**
- Create: `NestedKit/Sources/NestedCore/FeedingGuide.swift`
- Test: `NestedKit/Tests/NestedCoreTests/FeedingGuideTests.swift`

**Interfaces — Produces:**

```swift
public enum FeedingPattern: String, Codable, Sendable, CaseIterable, Hashable {
  case breastMilk, formula, mixedBottles, alternating
  public var title: String { get }  // "Breast milk", "Formula", "Mixed bottles", "Breast and bottle"
  public var defaultContents: BottleContents? { get }  // nil for alternating
  public init(mode: FeedingMode)  // nursing→breastMilk, bottle→formula, mixed→alternating
}
public enum FormulaType: String, Codable, Sendable, CaseIterable, Hashable {
  case standard, gentle, soy, lactoseFree, hypoallergenic, aminoAcid, antiReflux, enriched, other
  public var title: String { get }
  public var isCalculated: Bool { get }  // true for the first four only
}
public struct FeedingGuide: Codable, Hashable, Sendable {
  public var isSetUp = false
  public var pattern: FeedingPattern = .alternating
  public var formulaType: FormulaType?
  public var breastMilkFortified = false
  public var pediatricianMl: Double?
  public var pediatricianSetBy = ""
  public var pediatricianSetAt: Date?
  public var dueDateRecorded = false  // tells "born on time" from "never asked"
  public var dueDate: Date?
  public init()
}
```

- [ ] **Step 1: Write failing tests**

```swift
@Test func patternFromMode() {
  #expect(FeedingPattern(mode: .nursing) == .breastMilk)
  #expect(FeedingPattern(mode: .bottle) == .formula)
  #expect(FeedingPattern(mode: .mixed) == .alternating)
  #expect(FeedingPattern.mixedBottles.defaultContents == .mixed)
  #expect(FeedingPattern.alternating.defaultContents == nil)
}
@Test func onlyOrdinaryFormulasAreCalculated() {
  #expect(FormulaType.allCases.filter(\.isCalculated) == [.standard, .gentle, .soy, .lactoseFree])
}
@Test("Missing keys get defaults; unknown values never lose the row")
func lenientDecoding() throws {
  let json = #"{"isSetUp":true,"pattern":"future","formulaType":"future","pediatricianMl":120}"#
  let g = try JSONDecoder().decode(FeedingGuide.self, from: Data(json.utf8))
  #expect(g.isSetUp && g.pattern == .alternating && g.formulaType == .other && g.pediatricianMl == 120)
}
```

- [ ] **Step 2:** Run `cd NestedKit && swift test --filter FeedingGuideTests`. Expected: fails to compile, `FeedingPattern` not found.
- [ ] **Step 3:** Implement the types. Write `init(from:)` by hand with `decodeIfPresent`, reading both enums as raw strings with the fallbacks above. A missing or null `formulaType` stays nil.
- [ ] **Step 4:** Run the same command. Expected: PASS.
- [ ] **Step 5:** Commit: `Feed size guide: settings model`.

### Task 2: Calculation engine

**Files:**
- Create: `NestedKit/Sources/NestedCore/FeedSizeGuide.swift`
- Modify: `NestedKit/Sources/NestedCore/Growth.swift` (`WeightReference`; `weight.intake` detail near line 320)
- Test: `NestedKit/Tests/NestedCoreTests/FeedSizeGuideTests.swift`, `GrowthTests.swift`

**Interfaces**
- Consumes: Task 1 types; `FeedPredictor.mergeClusters`, `Stats.median`, `DevelopmentGuide.ageDays`, `GrowthEngine.insights`.
- Produces:

```swift
extension WeightReference { public static func grams(zScore: Double, ageDays: Double) -> Double }

public struct FeedSizeAmount: Hashable, Sendable {
  public enum Basis: Hashable, Sendable {
    case pediatrician(setBy: String, at: Date?)
    case firstWeek
    case weighed(on: Date)
    case typicalWeight
  }
  public var ml: Double
  public var range: ClosedRange<Double>?  // nil for the pediatrician's amount and days 0–1
  public var basis: Basis
  public var ageDays: Int?       // the next four are nil when not used
  public var weightGrams: Double?
  public var feedsPerDay: Int?
  public var dailyMl: Double?
}
public enum FeedSizeResult: Hashable, Sendable {
  public enum Reason: Hashable, Sendable, CaseIterable {
    case needsSetup, topUp, needsBirthDate, overSixMonths, bornEarly, slowGain,
      specializedMilk, needsFormulaType
  }
  case amount(FeedSizeAmount)
  case none(Reason)
}
public enum FeedSizeGuide {
  public static let formulaMlPerKg = 165.0, formulaDailyLimitMl = 960.0
  public static let breastMilkMlPerKg = 150.0, breastMilkDailyLimitMl = 800.0
  public static let topUpWindow: TimeInterval = 30 * 60
  public static func suggest(
    contents: BottleContents, guide: FeedingGuide, birthDate: Date?, weights: [WeightRecord],
    history: History, isNursing: Bool, now: Date, calendar: Calendar = .current) -> FeedSizeResult
  /// Breast milk amount for the nursing reference: skips the top-up check and the pediatrician's amount.
  public static func averageNursingFeed(
    guide: FeedingGuide, birthDate: Date?, weights: [WeightRecord], history: History, now: Date,
    calendar: Calendar = .current) -> FeedSizeAmount?
  static func feedsPerDay(history: History, ageDays: Int, now: Date, calendar: Calendar) -> Int
}
```

**Check order** (first match wins): `needsSetup` → `topUp` → pediatrician's amount → `needsBirthDate` → `overSixMonths` → `bornEarly` → `slowGain` → `needsFormulaType` / `specializedMilk` → first week → calculation.

- `topUp`: `isNursing`, or a nursing feed ended 0–30 minutes before `now`.
- `bornEarly`: due date 21 or more days after birth. `overSixMonths`: `calendar` months ≥ 6.
- `slowGain`: `GrowthEngine.insights` with an empty `History()` returns `weight.gain` at `.attention` when evaluated at the latest weigh-in, or `weight.regain` at `.attention` when evaluated at `now`.
- Weight: drop records dated after `now` or with grams ≤ 0; carry the latest forward at constant z-score using `DevelopmentGuide.ageDays`, clamped to ≥ 0.
- Feeds per day: last three calendar days before today, leaving out the birth day and the day of the earliest feed. Count `mergeClusters` starts per day that has feeds, take the median rounded half up, then clamp to the age's allowed range. No such days: use the default.

- [ ] **Step 1: Write failing tests**
  - `goldenTable`: parameterized over all 12 cells of the spec table, comparing `Volume.displayValue` of amount, low and high in both units. One weigh-in dated `now`, empty history.
  - `growthCurveInverse`: `WeightReference.grams(zScore: WeightReference.zScore(grams: 4600, ageDays: 32), ageDays: 32)` is 4600 ± 0.01; also 3500 (below the median).
  - `carriesWeightForward`: weigh-in of `WeightReference.median(ageDays: 30)` on day 30, `now` day 61, formula → ml 120, range 100–140, basis `.weighed(on:)`.
  - `noWeight`: day 61, formula → ml 120, range 90–150, basis `.typicalWeight`.
  - `ignoresBadWeights`: a future 9 kg record and a 0 g record give the same result as `noWeight`.
  - `missedLogging`: 5.9 kg, day 76, formula, 3 feeds on each of the last 3 days → 160 ml. With 20 feeds a day 60+ minutes apart → 80 ml.
  - `clusterCountsOnce`: nursing and a bottle starting 20 minutes apart, 7 times a day for 3 days → `feedsPerDay == 7`.
  - `firstWeek`: day 1 → 0.5 oz, nil range; day 4 → 1.5 oz, range 1–2.
  - `topUpWindowEdges`: nursing ended 29 minutes ago → `.topUp`; 31 minutes ago → an amount; `isNursing` → `.topUp`; a pediatrician's amount doesn't override it.
  - `pediatricianWins`: 100 ml set, baby born 5 weeks early on enriched formula → 100 ml, nil range.
  - `withheld`: one case per remaining reason. Include due date +20 days → an amount and +21 days → `.bornEarly`; the day before six months → an amount and six months exactly → `.overSixMonths`; slow gain with the last weigh-in 30 days old → `.slowGain`.
  - `restrictionsFollowContents`: `.enriched` blocks formula and mixed, not breast milk; `breastMilkFortified` blocks breast milk and mixed, not formula.
  - `averageIgnoresTopUpAndPediatrician`: nursing now with 100 ml set, 5.9 kg, day 76 → 3.75 oz.
- [ ] **Step 2:** Run `swift test --filter FeedSizeGuideTests`. Expected: fails to compile.
- [ ] **Step 3:** Implement. Keep the age table as one private array of rows (`throughDay`, `defaultFeeds`, `allowed`, `maxOz`). Results stay unrounded; only display rounds.
- [ ] **Step 4:** Replace "typically take around 120–180 ml per kg." in `weight.intake` with text built from the constants: `"As a guide, formula-fed babies take about \(Int(formulaMlPerKg)) ml per kg, up to about \(Volume.format(ml: formulaDailyLimitMl, unit: unit)) a day."` Add a `GrowthTests` assertion that the detail contains "165 ml per kg".
- [ ] **Step 5:** Run `swift test`. Expected: all PASS.
- [ ] **Step 6:** Commit: `Feed size guide: calculation engine`.

### Task 3: Copy and the high-formula flag

**Files:**
- Create: `NestedKit/Sources/NestedCore/FeedSizeText.swift`
- Modify: `NestedKit/Sources/NestedCore/HealthFlags.swift`
- Test: `NestedKit/Tests/NestedCoreTests/FeedSizeTextTests.swift`, `CoreTests.swift` (flags suite)

**Interfaces — Produces:**

```swift
public enum FeedSizeText {
  public static let disclaimer = "General guidance, not medical advice."
  public static let cues: [String]
  public static func amount(_ a: FeedSizeAmount, unit: VolumeUnit) -> String   // "4.75 oz"
  public static func range(_ a: FeedSizeAmount, unit: VolumeUnit) -> String?   // "range 4–5.25"
  public static func spoken(_ a: FeedSizeAmount, unit: VolumeUnit) -> String
  public static func reasons(_ a: FeedSizeAmount, contents: BottleContents, unit: VolumeUnit) -> [String]
  public static func none(_ reason: FeedSizeResult.Reason) -> String
}
// HealthFlag.Kind gains: case highFormula
```

Fixed copy for `none(_:)`:

| Reason | Text |
| --- | --- |
| `needsSetup` | Set up the feed size guide to see a suggested amount. |
| `topUp` | Top-up after nursing. Start small and follow the baby's cues. |
| `needsBirthDate` | Add a birth date in Settings to see a suggested amount. |
| `overSixMonths` | The guide covers the first 6 months. Ask your pediatrician about amounts with solids. |
| `bornEarly` | For a baby born early, add the amount your pediatrician gave you. |
| `slowGain` | Weigh-ins show slow gain. Ask your pediatrician how much to offer, then add that amount. |
| `specializedMilk` | For this milk, add the amount your pediatrician gave you. |
| `needsFormulaType` | Choose a formula type to see a suggested amount. |

`cues`: "Hungry: rooting, hands to mouth, licking lips. Crying comes late." · "Full: turning away, slowing down, easily distracted. It's fine to leave some." · "Smacking lips after an empty bottle? Offer a little more."

- [ ] **Step 1: Write failing tests**
  - `spoken`: for 5.9 kg formula, oz → `"Suggested 4 and three quarter ounces, range 4 to 5 and a quarter"`; ml → `"Suggested 135 ml, range 115 to 160"`. For 0.5 oz with no range → `"Suggested half an ounce"`.
  - `reasonsListInputs`: weighed formula reasons contain the weight, its date, "7 feeds a day", "Formula" and the daily total; `.typicalWeight` reasons contain "Add a weigh-in for a better number"; `.pediatrician` reasons name who set it and when.
  - `wordingRules`: for every `Reason`, every cue and the `reasons` output, no text contains "should", "target", "goal" or "behind" (case-insensitive).
  - `highFormula`: three full days of 1000 ml formula → one flag, title `"About 1000 ml of formula a day"`, detail `"More than most babies take. \(HealthFlag.callPediatrician)"`; exactly 960 → none; 1000 on only two days → none; 1000 a day of breast milk → none; 1000 a day of mixed → none (counts as 500); thresholds disabled → none.
- [ ] **Step 2:** Run `swift test --filter "FeedSizeText|Flag"`. Expected: FAIL.
- [ ] **Step 3:** Implement. The flag averages formula over the three calendar days before today, each needing at least one feed and none being the day of the earliest feed. `HealthFlagEvaluator.evaluate` gains `unit: VolumeUnit = .ml`; `NestedSnapshot.flags` passes the baby's unit.
- [ ] **Step 4:** Run `swift test`. Expected: all PASS.
- [ ] **Step 5:** Commit: `Feed size guide: wording and high-formula flag`.

### Task 4: Storage and sync

**Files:**
- Modify: `NestedKit/Sources/NestedData/Schema.swift`, `NestedDatabase.swift` (sync table list, after `WeaningPlanRow.self`), `EventStore.swift`
- Test: `NestedKit/Tests/NestedDataTests/FeedingGuideStoreTests.swift`

**Interfaces — Produces:**

```swift
@Table("feedingGuides") public struct FeedingGuideRow  // id, babyID, guide (JSON), updatedBy, editedAt; `decoded`, `encode` like WeaningPlanRow
// EventStore:
func feedingGuide() throws -> FeedingGuide?
func updateFeedingGuide(_ change: (inout FeedingGuide) -> Void) throws
```

- [ ] **Step 1: Write failing tests**, in a suite marked `.serialized, .ownsDevicePrefs`:
  - `roundTrip`: nil before the first save; a second update keeps the first one's fields; `FeedingGuideRow.fetchCount == 1`.
  - `rowUsesBabyID`: the row's `id` equals the baby's `id`.
  - `newGuideStartsFromFeedingMode`: baby created with `.bottle` → the first update sees `pattern == .formula`.
  - `pediatricianStamp`: changing `pediatricianMl` sets `pediatricianSetBy` to the owner and `pediatricianSetAt` to the clock; a later unrelated update leaves both; setting nil clears both.
  - `deletedWithBaby`: `deleteAllData()` leaves no rows.
- [ ] **Step 2:** Run `swift test --filter FeedingGuideStoreTests`. Expected: fails to compile.
- [ ] **Step 3:** Add migration `"v8: feeding guides"`: the `v7: weaning plans` SQL with table `feedingGuides`, JSON column `guide`, and index `idx_feedingGuides_babyID`. Implement read, modify and upsert inside one `database.write`, with row id = `baby.id`. The store stamps the pediatrician fields, not the caller.
- [ ] **Step 4:** Run `swift test`. Expected: all PASS.
- [ ] **Step 5:** Commit: `Feed size guide: synced settings table`.

### Task 5: Snapshot, starting amount and due date

**Files:**
- Create: `NestedKit/Sources/NestedData/DueDateSync.swift`
- Modify: `NestedKit/Sources/NestedData/Snapshot.swift`, `Shared/Intents/NestedIntents.swift:67`, `Watch/NestedWatchApp.swift:77`, `App/Services/NotificationService.swift:144`, `App/Services/SideEffects.swift` (`apply`), `App/Settings/SettingsView.swift:61-71`
- Test: `FeedingGuideStoreTests.swift`, `Tests/IntentTests.swift`

**Interfaces — Produces:**

```swift
// NestedSnapshot
public var feedingGuide: FeedingGuide?
public var weights: [WeightRecord] = []   // every weigh-in, oldest first
public func feedSuggestion(contents: BottleContents, now: Date, calendar: Calendar = .current) -> FeedSizeResult
public func averageNursingFeed(now: Date, calendar: Calendar = .current) -> FeedSizeAmount?
/// Usual amount; with no bottles logged, the suggestion; otherwise 90 ml, on the unit's step.
public func startingBottleMl(contents: BottleContents, now: Date, calendar: Calendar = .current) -> Double
public enum DueDateSync { public static func reconcile(_ snapshot: NestedSnapshot, store: any EventStore) throws }
```

- [ ] **Step 1: Write failing tests**
  - `snapshotCarriesGuideAndWeights`: the saved guide and two weigh-ins come back; `feedSuggestion` for 5.9 kg on day 76 displays 135 ml.
  - `startingAmount`: no bottles and no setup → 90; no bottles, set up, 5.9 kg on day 76 → 135; after a 120 ml bottle → 120.
  - `dueDateMovesToSharedRow`: a local date with no recorded one → the row has it and `dueDateRecorded` is true; running again writes nothing (`editedAt` unchanged).
  - `sharedDueDateWins`: a recorded date replaces a different local one; recorded nil ("born on time") clears the local one.
  - `noLocalDateWritesNothing`: neither side has one → no row is created.
  - `IntentTests.logBottleWithoutHistoryUsesSuggestion`: guide set up with standard formula, no weigh-in, baby aged 20 days → the logged amount equals `snapshot.startingBottleMl(contents: .formula, now:)` and isn't 90. Leave `logBottleRepeat` unchanged; it proves the usual amount still wins.
- [ ] **Step 2:** Run `swift test --filter FeedingGuideStoreTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. Replace the three `defaultBottleMl ?? 90` fallbacks with `startingBottleMl`. Call `DueDateSync.reconcile` from `SideEffects.apply` once a baby exists; other screens keep reading `DevicePrefs.dueDate` as a local copy.
- [ ] **Step 4:** Make the Settings due-date controls write `dueDate` and `dueDateRecorded = true` through `updateFeedingGuide`, and set `DevicePrefs.dueDate` at the same time. Update the comment on `DevicePrefs.dueDate`.
- [ ] **Step 5:** Run `swift test`. Expected: all PASS. The intent test runs in CI on macOS.
- [ ] **Step 6:** Commit: `Feed size guide: snapshot, starting amount, shared due date`.

### Task 6: Setup page and bottle sheet

**Files:**
- Create: `App/FeedSize/FeedSizeSettings.swift`, `App/FeedSize/FeedSizeViews.swift`
- Modify: `App/Settings/SettingsView.swift` (link after Weaning plan, `waterbottle.fill`), `App/Log/LogSheet.swift` (`BottleSheet`), `NestedKit/Sources/NestedData/DevicePrefs.swift` (`feedGuideOfferDismissed: Bool`)

**Interfaces — Produces:** `struct FeedSizeSettings: View`, `struct FeedSuggestionLine: View` (`result`, `contents`, `usualMl`, `unit`, `onUse: (Double) -> Void`), `struct FeedSizeWhySheet: View` (`amount`, `contents`, `unit`).

- [ ] **Step 1: Settings page.** A form with:
  - feeding type
  - formula type, with "Not sure" for nil (hidden for Breast milk until a type is set)
  - "Breast milk is fortified"
  - an optional pediatrician's amount using `AmountControl`, with who set it and when, and a remove button
  - born early and the due date
  - the disclaimer

  Save sets `isSetUp = true`, then reads back and shows an error if it differs, as `WeaningPlanEditor.persist` does.
- [ ] **Step 2: Suggestion line**, directly under `AmountControl`. Recompute it from `contents` and the "Fed at" date.
  - Amount: `Suggested 4.75 oz · range 4–5.25` plus a "Why?" button. Tapping the amount calls `onUse` with the value rounded by `Volume.roundedMl`. Second line: `Usually takes 4 oz` when `defaultBottleMl` exists.
  - Pediatrician's amount: `From your pediatrician: 4 oz`.
  - No number: the `FeedSizeText.none` line. `needsSetup` shows "Set up" and "Not now"; Not now stores `feedGuideOfferDismissed` and the line stays hidden. `bornEarly`, `slowGain`, `specializedMilk` and `needsFormulaType` link to the settings page.
  - VoiceOver uses `FeedSizeText.spoken`. Targets are at least 44 pt.
- [ ] **Step 3: Bottle sheet start.** Contents starts at `feedingGuide.pattern.defaultContents` when set up, else `defaultBottleContents`. The amount starts at `startingBottleMl(contents:now:)`. Changing Contents must not change `ml`.
- [ ] **Step 4: Why sheet.** `FeedSizeText.reasons`, the cues, a link to AAP's [amount and schedule page](https://www.healthychildren.org/English/ages-stages/baby/formula-feeding/Pages/amount-and-schedule-of-formula-feedings.aspx), and the disclaimer.
- [ ] **Step 5: Build.** Run `xcodegen generate`, then on a Mac:

```bash
xcodebuild -project Nested.xcodeproj -scheme Nested -destination 'generic/platform=iOS Simulator' -skipMacroValidation -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO build
```

  Expected: BUILD SUCCEEDED. Without a Mac, the draft PR's CI job "Build app, widgets, watch; run tests" is this check.
- [ ] **Step 6: Check in the simulator:** opens on the usual amount; type 3 oz, switch Contents, still 3 oz; tapping the suggestion fills it; airplane mode works; largest Dynamic Type doesn't clip; "Not now" survives a relaunch.
- [ ] **Step 7:** Commit with the regenerated project: `Feed size guide: setup and bottle sheet`.

### Task 7: Nursing, weaning plan and sleep plan

**Files:**
- Modify: `App/FeedSize/FeedSizeViews.swift` (add `NursingReference`), `App/Log/LogSheet.swift` (`NursingSheet.startView`), `App/Weaning/WeaningViews.swift` (`feedsCard`, line 384), `App/SleepPlan/SleepPlanViews.swift` (`PlanDaySheet`, line 151; pass the snapshot values from `NowView`)
- Test: `FeedSizeTextTests.swift`

**Interfaces — Produces:** `FeedSizeText.nursing(average: FeedSizeAmount?, feeds: Int, wet: Int, gainingWell: Bool, hasFlags: Bool, unit: VolumeUnit) -> [String]`

- [ ] **Step 1: Write failing tests** for `nursing`:
  - 5.9 kg, day 76, 7 feeds, 6 wet, gaining well, no flags → `["Follow the baby's cues; offer the second side.", "An average feed at this age is about 3.75 oz.", "Today: 7 feeds · 6 wet · gaining well"]`.
  - Not gaining well → the last line ends at "6 wet".
  - `hasFlags` → only the first line. No average → no ounces line. One feed → "1 feed".
- [ ] **Step 2:** Run `swift test --filter FeedSizeTextTests`. Expected: FAIL. Implement, rerun. Expected: PASS.
- [ ] **Step 3: Nursing sheet.** Show the lines under the side suggestion once the guide is set up. `gainingWell` means the `weight.gain` insight is `.good`. `hasFlags` means `snapshot.flags(now:)` contains `fewFeeds` or `fewWetDiapers`, or `averageNursingFeed` is nil because of slow gain. Show nothing on the running timer, so ounces never sit next to minutes.
- [ ] **Step 4: Weaning plan.** Under each feed in `.bottle` mode, show `About 4.75 oz` for the pattern's default contents, or the last bottle's when alternating. Call `FeedSizeGuide.suggest` with an empty top-up context (`isNursing: false`, history limited to feeds before today) so a recent nursing feed doesn't hide it. If any size shows, replace `replacementMilk` with "Under 12 months: infant formula (or stored breast milk). Check amounts with your pediatrician."; otherwise leave today's text.
- [ ] **Step 5: Sleep plan.** Under the stage note, add "Bottle sizes in this note are general." When there's an amount, follow it with "Suggested for \(name): about 4.75 oz."
- [ ] **Step 6:** Build as in Task 6 Step 5. Check a weaning plan with one dropped feed, with and without setup.
- [ ] **Step 7:** Commit: `Feed size guide: nursing, weaning and sleep plan`.

### Task 8: Docs and release checks

**Files:** Modify `README.md` ("How the PRD maps to code", "Deviations and known limits")

- [ ] **Step 1:** README: list the engine, settings and screens. Known limits: girls-only weight reference, no Now card, widget or Siri answer yet (Phase 2), first 6 months only.
- [ ] **Step 2:** Copy "Calls made in this plan" into the PRD.
- [ ] **Step 3:** Run `cd NestedKit && swift test`. Expected: all PASS. Confirm the PR's four CI jobs pass.
- [ ] **Step 4:** Commit: `Feed size guide: docs`.
- [ ] **Step 5: Before merging (Bennett).** Merging to `main` uploads to TestFlight once CI passes, so do these first:
  - Get the pediatrician's answers on the age table, the 27 oz breast milk limit and top-ups. Changed values touch only the constants and the golden table.
  - Run a development build once on a phone, then use **Deploy Schema Changes to Production** in the CloudKit Console. Without it, `feedingGuides` won't sync in TestFlight.
  - Try setup on both phones and confirm they show the same number.
