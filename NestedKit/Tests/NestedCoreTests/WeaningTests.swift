import Foundation
import Testing

@testable import NestedCore

@Suite("Weaning")
struct WeaningTests {
  typealias P = WeaningPlanner
  typealias Day = WeaningPlan.Day
  typealias Feed = WeaningPlan.Feed

  /// September 2026 day.
  func d(_ day: Int) -> Day { Day(year: 2026, month: 9, day: day) }

  func nursing(_ date: Date) -> FeedRecord {
    FeedRecord(startedAt: date, kind: .nursing(leftSeconds: 600, rightSeconds: 0, endedOnSide: .left))
  }

  func feeds(_ minutes: [Int]) -> [Feed] { minutes.map { Feed(minute: $0, label: "f\($0)") } }

  func plan(
    _ minutes: [Int] = [12 * 60, 9 * 60, 16 * 60, 20 * 60], start: Int = 1, target: Int = 29, keep: Int = 0,
    higherRisk: Bool = false, drops: [WeaningPlan.Drop] = [], checkIns: [WeaningPlan.CheckIn] = []
  ) -> WeaningPlan {
    WeaningPlan(
      startDate: d(start), targetDate: d(target), feeds: feeds(minutes), higherRisk: higherRisk, keepFeeds: keep,
      drops: drops, checkIns: checkIns)
  }

  func status(_ p: WeaningPlan, _ now: Date, history: History = History(), birth: Date? = nil) -> WeaningStatus {
    P.status(plan: p, history: history, birthDate: birth, now: now, calendar: utc)
  }

  func clear(_ at: Date) -> WeaningPlan.CheckIn { .init(at: at) }

  func drop(_ f: Feed, _ day: Int) -> WeaningPlan.Drop { .init(feedID: f.id, day: d(day), confirmedAt: t(day: day, 12)) }

  // MARK: suggestion + order

  @Test("Feeds are suggested from a week of nursing, in default order")
  func suggest() {
    let now = t(day: 28, 5)
    var recs: [FeedRecord] = []
    for day in 21...27 {
      let jitter = (day % 3 - 1) * 15
      for m in [6 * 60 + 30, 10 * 60, 13 * 60, 16 * 60, 19 * 60] { recs.append(nursing(t(day: day, 0, m + jitter))) }
    }
    for day in 22...28 where day != 25 { recs.append(nursing(t(day: day, 3))) }
    recs.append(nursing(t(day: 24, 15, 0)))  // stray one-off
    recs.append(nursing(t(day: 15, 22, 0)))  // too old
    recs.append(nursing(t(day: 16, 22, 5)))
    let out = P.suggestFeeds(history: History(feeds: recs), now: now, calendar: utc)
    #expect(out.map(\.minute) == [13 * 60, 10 * 60, 16 * 60, 3 * 60, 6 * 60 + 30, 19 * 60])
    #expect(out.allSatisfy { !$0.label.isEmpty })
  }

  @Test("23:50 and 00:10 form one feed")
  func midnightCluster() {
    let now = t(day: 28, 5)
    var recs: [FeedRecord] = []
    for day in 21...27 { recs.append(nursing(day % 2 == 0 ? t(day: day, 23, 50) : t(day: day, 0, 10))) }
    let out = P.suggestFeeds(history: History(feeds: recs), now: now, calendar: utc)
    #expect(out.count == 1)
    #expect(out[0].minute < 15 || out[0].minute > 1425)
  }

  @Test("Default drop order")
  func order() {
    let f = feeds([3 * 60, 6 * 60 + 30, 9 * 60, 12 * 60 + 30, 16 * 60, 20 * 60])
    #expect(
      P.defaultOrder(f.shuffled()).map(\.minute) == [12 * 60 + 30, 9 * 60, 16 * 60, 3 * 60, 6 * 60 + 30, 20 * 60])
  }

  // MARK: target assessment + schedule

  @Test("Target assessment at the boundaries")
  func assessment() {
    let s = d(1)
    func assess(_ days: Int, _ n: Int) -> TargetAssessment {
      P.assess(start: s, target: s.adding(days, calendar: utc), feedsToDrop: n, calendar: utc)
    }
    // 7 feeds = 6 intervals.
    let tooFast = assess(17, 7)
    #expect(tooFast.pace == .tooFast)
    #expect(tooFast.projectedFinish == s.adding(18, calendar: utc))
    #expect(assess(18, 7).pace == .fasterThanGentle)
    #expect(assess(41, 7).pace == .fasterThanGentle)
    #expect(assess(42, 7).pace == .gentle)
    // 5 feeds = 4 intervals.
    #expect(assess(11, 5).pace == .tooFast)
    #expect(assess(11, 5).projectedFinish == s.adding(12, calendar: utc))
    #expect(assess(12, 5).pace == .fasterThanGentle)
    #expect(assess(27, 5).pace == .fasterThanGentle)
    #expect(assess(28, 5).pace == .gentle)
    // No feeds to drop.
    #expect(assess(0, 0).pace == .gentle)
    // One feed: only the start-day drop.
    #expect(assess(0, 1).pace == .gentle)
    #expect(assess(10, 1).pace == .gentle)
    let before = assess(-1, 1)
    #expect(before.pace == .tooFast)
    #expect(before.projectedFinish == s)
  }

  @Test("Floor holds against an impossible target")
  func floor() {
    let p = plan([1, 2, 3, 4, 5].map { $0 * 100 }, start: 1, target: 7)
    let days = P.plannedDrops(plan: p, calendar: utc).map(\.day)
    #expect(days.count == 5)
    #expect(days.first == p.startDate)
    for (a, b) in zip(days, days.dropFirst()) { #expect(Day.days(from: a, to: b, calendar: utc) >= 3) }
  }

  @Test("Drops are spread evenly, the first on the start date")
  func spacing() {
    let even = P.plannedDrops(plan: plan(target: 28), calendar: utc).map(\.day)
    #expect(even == [d(1), d(10), d(19), d(28)])
    let uneven = plan([100, 200, 300], start: 1, target: 11)
    let u = P.plannedDrops(plan: uneven, calendar: utc).map(\.day)
    #expect(u.first == d(1) && u.last == d(11))
    for (a, b) in zip(u, u.dropFirst()) { #expect(Day.days(from: a, to: b, calendar: utc) >= 3) }
  }

  @Test("One feed to drop is dropped on the start date")
  func singleFeed() {
    let p = plan([720], start: 5, target: 20)
    #expect(P.plannedDrops(plan: p, calendar: utc).map(\.day) == [d(5)])
    #expect(P.suggestedTarget(start: d(5), feedsToDrop: 1, higherRisk: false, calendar: utc) == d(5))
  }

  @Test("Keeping every feed leaves nothing to drop")
  func noneToDrop() {
    let p = plan([720, 900], keep: 2)
    #expect(P.plannedDrops(plan: p, calendar: utc).isEmpty)
    #expect(P.assess(start: d(1), target: d(10), feedsToDrop: p.feedsToDrop, calendar: utc).pace == .gentle)
  }

  @Test("Suggested target and step")
  func suggestedTarget() {
    #expect(P.stepDays(higherRisk: false) == 7)
    #expect(P.stepDays(higherRisk: true) == 10)
    #expect(P.suggestedTarget(start: d(1), feedsToDrop: 4, higherRisk: true, calendar: utc) == d(1).adding(30, calendar: utc))
  }

  // MARK: confirmation + holds

  @Test("Drop confirmation gates")
  func confirm() {
    let p = plan(start: 8, target: 29)  // first drop due Sep 8
    let due = t(day: 8, 12)
    func confirm(_ p: WeaningPlan, _ now: Date) -> WeaningPlan? {
      P.confirmDrop(p, history: History(), birthDate: nil, now: now, calendar: utc)
    }
    // No check-in today.
    #expect(confirm(p, due) == nil)
    #expect(status(p, due).needsCheckIn)
    // Not clear.
    var full = p
    full.checkIns = [.init(at: t(day: 8, 9), fullness: .full)]
    #expect(confirm(full, due) == nil)
    #expect(status(full, due).nextDrop?.blockers == [.checkInNotClear])
    // Hold.
    var held = p
    held.checkIns = [.init(at: t(day: 7, 9), fullness: .painful), clear(t(day: 8, 9))]
    #expect(confirm(held, due) == nil)
    #expect(status(held, due).nextDrop?.blockers == [.checkInNotClear, .hold])
    // Rule 3: clear today, but full 1 or 2 days ago refuses; 3 days ago is fine; painful counts too.
    func gate(_ fullDay: Int, _ f: WeaningPlan.Fullness = .full) -> WeaningStatus.NextDrop? {
      var g = p
      g.checkIns = [.init(at: t(day: fullDay, 9), fullness: f), clear(t(day: 8, 9))]
      return status(g, due).nextDrop
    }
    #expect(gate(7)?.blockers == [.checkInNotClear])
    #expect(gate(7)?.canConfirm == false)
    #expect(gate(6)?.blockers == [.checkInNotClear])
    #expect(gate(5)?.canConfirm == true)
    #expect(gate(7, .painful)?.blockers.contains(.checkInNotClear) == true)
    // Before due.
    var early = p
    early.checkIns = [clear(t(day: 7, 9))]
    #expect(confirm(early, t(day: 7, 12)) == nil)
    #expect(status(early, t(day: 7, 12)).nextDrop?.blockers.contains(.notDueYet) == true)
    // Accepted.
    var ok = p
    ok.checkIns = [clear(t(day: 8, 9))]
    let done = confirm(ok, due)
    #expect(done?.drops.count == 1)
    #expect(done?.drops.first?.day == d(8))
    #expect(done?.drops.first?.feedID == p.feeds[0].id)
    // Also accepted late.
    #expect(confirm(ok, t(day: 8, 20)) != nil)
  }

  @Test("Every hold trigger starts a hold; the release needs 48 h")
  func holds() {
    let base = t(day: 5, 9)
    let triggers: [WeaningPlan.CheckIn] = [
      .init(at: base, fullness: .painful), .init(at: base, lump: true), .init(at: base, redArea: true),
      .init(at: base, fever: true), .init(at: base, mood: .low), .init(at: base, mood: .veryLow),
      .init(at: base, babyUnwell: true), .init(at: base, selfHarm: true),
    ]
    for c in triggers {
      #expect(c.startsHold)
      #expect(status(plan(checkIns: [c]), t(day: 5, 12)).hold != nil)
    }
    #expect(!WeaningPlan.CheckIn(at: base, fullness: .full).startsHold)
    #expect(status(plan(checkIns: [.init(at: base, fullness: .full)]), t(day: 5, 12)).hold == nil)

    let sick = WeaningPlan.CheckIn(at: base, fullness: .painful)
    let at47 = plan(checkIns: [sick, clear(base.addingTimeInterval(47 * 3600))])
    #expect(status(at47, t(day: 7, 12)).hold != nil)
    let at48 = plan(checkIns: [sick, clear(base.addingTimeInterval(48 * 3600))])
    #expect(status(at48, t(day: 7, 12)).hold == nil)
    // While held with no check-in today, a check-in is requested even before the due date.
    #expect(status(plan(checkIns: [sick]), t(day: 6, 12)).needsCheckIn)
    #expect(!status(plan(start: 8, target: 29), t(day: 6, 12)).needsCheckIn)
  }

  // MARK: slips

  @Test("Slip classification and the 2-of-3 rule")
  func slips() {
    // Four feeds, start Sep 1, now Sep 6: completed days Sep 1–5.
    let p = plan(target: 29)
    func day(_ n: Int, nursed: Int) -> [FeedRecord] { (0..<nursed).map { nursing(t(day: n, 8 + $0 * 3)) } }
    let h = History(
      feeds: day(1, nursed: 4) + day(2, nursed: 5) + [bottle(t(day: 3, 9))] + day(5, nursed: 2) + day(6, nursed: 9))
    let s = status(p, t(day: 6, 12), history: h).slips
    #expect(s.days.map(\.day) == [1, 2, 3, 4, 5].map(d))
    #expect(s.days.map(\.result) == [.onPlan, .slip, .onPlan, .unknown, .onPlan])
    #expect(s.slipCount == 1 && s.onPlanCount == 3 && s.unknownCount == 1)
    #expect(!s.notHolding)

    // Drop on Sep 2 counts from Sep 3: allowed 4,4,3.
    var dropped = p
    dropped.drops = [drop(p.feeds[0], 2)]
    let h2 = History(feeds: day(2, nursed: 4) + day(3, nursed: 4))
    let s2 = status(dropped, t(day: 6, 12), history: h2).slips
    #expect(s2.days[1].allowed == 4 && s2.days[2].allowed == 3)
    #expect(s2.days[2].result == .slip)

    // Two of the last three known days slip → not holding, blocker, then two on-plan days release.
    let slipping = History(feeds: day(1, nursed: 4) + day(2, nursed: 6) + day(3, nursed: 6))
    let st = status(plan(start: 1, target: 29), t(day: 8, 12), history: slipping)
    #expect(st.slips.notHolding)
    #expect(st.slips.message != nil)
    #expect(st.nextDrop?.blockers.contains(.slipping) == true)
    let recovered = History(feeds: slipping.feeds + day(4, nursed: 4) + day(5, nursed: 4))
    let st2 = status(plan(start: 1, target: 29), t(day: 8, 12), history: recovered)
    #expect(!st2.slips.notHolding)
  }

  // MARK: projection

  @Test("Risk levels, reasons and the gentle target")
  func risk() {
    let onTrack = status(plan(start: 8, target: 29), t(day: 8, 12)).risk
    #expect(onTrack?.level == .onTrack)
    #expect(onTrack?.projectedFinish == d(29))
    #expect(onTrack?.gentleTarget == d(29))

    let tight = status(plan(start: 8, target: 21), t(day: 6, 12)).risk
    #expect(tight?.level == .tight)  // 4.3 days per step
    #expect(tight?.reasons.contains(.pace) == true)

    // Hold pushes the projection past the target.
    let base = plan(start: 4, target: 13)
    #expect(status(base, t(day: 4, 12)).risk?.projectedFinish == d(13))
    var held = base
    held.checkIns = [.init(at: t(day: 3, 20), fullness: .painful)]
    let h = status(held, t(day: 4, 12)).risk
    // Painful on the 3rd: full/painful lookback holds the next drop to the 6th.
    #expect(h?.projectedFinish == d(15))
    #expect(h?.reasons.contains(.hold) == true)

    // Late confirmation, well past the target.
    let late = status(base, t(day: 9, 12)).risk
    #expect(late?.level == .atRisk)
    #expect(late?.reasons.contains(.lateConfirmation) == true)
    #expect(late?.projectedFinish == d(18))

    // Gentle target counts from the earliest next drop.
    let g = status(plan(start: 4, target: 13, higherRisk: true), t(day: 4, 12)).risk
    #expect(g?.gentleTarget == d(4).adding(30, calendar: utc))
  }

  // MARK: mood + crisis + clinician

  @Test("Mood escalations")
  func mood() {
    let low = status(plan(checkIns: [.init(at: t(day: 8, 9), mood: .low)]), t(day: 8, 12))
    let slow = low.escalations.first { $0.kind == .slowDown }
    #expect(slow?.suggestedTarget == d(10).adding(3 * 14, calendar: utc))
    #expect(!low.escalations.contains { $0.kind == .talkToProvider })

    func span(_ gap: Int) -> WeaningStatus {
      status(
        plan(checkIns: [.init(at: t(day: 1, 9), mood: .low), .init(at: t(day: 1 + gap, 9), mood: .low)]),
        t(day: 1 + gap, 12))
    }
    #expect(span(15).escalations.contains { $0.kind == .talkToProvider })
    #expect(!span(14).escalations.contains { $0.kind == .talkToProvider })

    let veryLow = status(plan(checkIns: [.init(at: t(day: 8, 9), mood: .veryLow)]), t(day: 8, 12))
    #expect(veryLow.escalations.contains { $0.kind == .talkToProvider })
  }

  @Test("Self-harm shows crisis resources first")
  func crisis() {
    let s = status(
      plan(checkIns: [.init(at: t(day: 8, 9), fever: true, selfHarm: true, mood: .veryLow)]), t(day: 8, 12))
    #expect(s.escalations.first?.kind == .crisis)
    #expect(s.escalations.first?.resources.map(\.number) == ["988", "911", "1-833-852-6262"])
    #expect(P.crisisResources.map(\.number) == ["988", "911", "1-833-852-6262"])
    #expect(!P.crisisResources.contains { $0.number == "1-800-944-4773" })
    #expect(P.supportResources.map(\.number) == ["1-800-944-4773"])
  }

  @Test("Clinician-today prompts")
  func clinician() {
    let fever = status(plan(checkIns: [.init(at: t(day: 8, 9), fever: true)]), t(day: 8, 12))
    #expect(fever.escalations.contains { $0.kind == .clinicianToday })
    func lump(_ hours: Int) -> Bool {
      let a = t(day: 8, 9)
      let p = plan(checkIns: [.init(at: a, lump: true), .init(at: a.addingTimeInterval(Double(hours) * 3600), lump: true)])
      return status(p, a.addingTimeInterval(Double(hours) * 3600)).escalations.contains { $0.kind == .clinicianToday }
    }
    #expect(lump(25))
    #expect(!lump(20))
  }

  // MARK: copy

  @Test("Replacement milk follows age")
  func milk() {
    let now = t(day: 8, 12)
    func milk(months: Int?) -> String {
      let birth = months.flatMap { utc.date(byAdding: .month, value: -$0, to: now) }
      return status(plan(), now, birth: birth).replacementMilk
    }
    #expect(milk(months: 11) == WeaningGuidance.replacementUnder12)
    #expect(milk(months: nil) == WeaningGuidance.replacementUnder12)
    #expect(milk(months: 13) == WeaningGuidance.replacementFrom12)
    #expect(WeaningGuidance.replacementFrom12.contains("cow"))
  }

  @Test("With a size showing, the under-12-months text no longer asks how much")
  func milkWithSize() {
    typealias G = WeaningGuidance
    let withSize =
      "Under 12 months: infant formula (or stored breast milk). Check amounts with your pediatrician."
    #expect(G.replacementMilk(G.replacementUnder12, showsSize: true) == withSize)
    #expect(G.replacementMilk(G.replacementUnder12, showsSize: false) == G.replacementUnder12)
    #expect(G.replacementMilk(G.replacementFrom12, showsSize: true) == G.replacementFrom12)
  }

  @Test("Guidance never carries research rule 7 advice")
  func noRuleSeven() {
    typealias G = WeaningGuidance
    let all =
      (G.motherActions + G.bottleTips + G.badTimesToStart + [
        G.disclaimer, G.replacementUnder12, G.replacementUnder12WithSize, G.replacementFrom12,
        G.higherRiskNote, G.lastFeedNote, G.postWeanNote,
        G.shortenHint(feed: "Midday 12:00 PM"), G.slipMessage, G.tooFastMessage, G.fasterThanGentleMessage,
        G.gentleMessage, G.onTrackMessage, G.tightMessage, G.atRiskMessage, G.softenedRiskMessage, G.crisisMessage,
        G.clinicianTodayMessage, G.talkToProviderMessage, G.slowDownMessage, G.pumpRisingReminder, G.holdMessage,
      ] + (G.crisisResources + G.supportResources).flatMap { [$0.name, $0.detail] })
      .joined(separator: " ").lowercased()
    for word in ["bind", "restrict", "massage", "heat", "suppress", "herb", "cabbage", " mg", "sage "] {
      #expect(!all.contains(word), "\(word)")
    }
  }

  // MARK: keep feeds, finish, tail

  @Test("Keeping feeds finishes the plan early")
  func keep() {
    let p = plan(keep: 1)
    #expect(p.feedsToDrop == 3)
    #expect(P.plannedDrops(plan: p, calendar: utc).count == 3)
    var done = p
    done.drops = [drop(p.feeds[0], 8), drop(p.feeds[1], 15), drop(p.feeds[2], 22)]
    let s = status(done, t(day: 23, 12))
    #expect(done.isFinished)
    #expect(s.nextDrop == nil && s.risk == nil)
    #expect(s.phase == .finished(tailUntil: d(22).adding(42, calendar: utc)))
  }

  @Test("Finished plan keeps its tail, then disappears; stopped plans are over")
  func finish() {
    var p = plan([600], start: 1, target: 8)
    p.checkIns = [clear(t(day: 8, 9))]
    let done = P.confirmDrop(p, history: History(), birthDate: nil, now: t(day: 8, 12), calendar: utc)
    #expect(done?.endedAt == t(day: 8, 12))
    let tail = d(8).adding(42, calendar: utc)
    #expect(status(done!, t(day: 8, 13)).phase == .finished(tailUntil: tail))
    let last = status(done!, utc.date(byAdding: .day, value: 42, to: t(day: 8, 13))!)
    #expect(last.showsCard)
    let over = status(done!, utc.date(byAdding: .day, value: 43, to: t(day: 8, 13))!)
    #expect(over.phase == .over && !over.showsCard)

    var q = plan()
    q.drops = [drop(q.feeds[0], 8)]
    let stopped = P.stop(q, now: t(day: 9, 9))
    let s = status(stopped, t(day: 9, 10))
    #expect(s.phase == .over && !s.showsCard)
    #expect(stopped.drops == q.drops)
    #expect(status(plan(), t(day: 1, 12)).phase == .active)
    #expect(status(plan(start: 5), t(day: 1, 12)).phase == .upcoming)
  }

  // MARK: time zones + Codable

  @Test("Days survive DST and time zones")
  func timeZones() {
    var ny = Calendar(identifier: .gregorian)
    ny.timeZone = TimeZone(identifier: "America/New_York")!
    var la = ny
    la.timeZone = TimeZone(identifier: "America/Los_Angeles")!
    let day = Day(year: 2026, month: 11, day: 1)
    #expect(Day(day.start(in: ny), calendar: ny) == day)
    #expect(Day(day.start(in: la), calendar: la) == day)
    #expect(day.adding(7, calendar: ny) == Day(year: 2026, month: 11, day: 8))
    #expect(Day(year: 2026, month: 10, day: 25).adding(14, calendar: ny) == Day(year: 2026, month: 11, day: 8))
    #expect(Day.days(from: Day(year: 2026, month: 10, day: 25), to: Day(year: 2026, month: 11, day: 8), calendar: ny) == 14)

    let p = WeaningPlan(
      startDate: Day(year: 2026, month: 10, day: 25), targetDate: Day(year: 2026, month: 11, day: 22),
      feeds: feeds([720, 540, 960, 1200]))
    let drops = P.plannedDrops(plan: p, calendar: ny).map(\.day)
    #expect(drops == [(2026, 10, 25), (2026, 11, 3), (2026, 11, 12), (2026, 11, 22)].map { Day(year: $0.0, month: $0.1, day: $0.2) })
  }

  @Test("Plan round-trips and old JSON decodes with defaults")
  func codable() throws {
    var p = plan(keep: 1, higherRisk: true)
    p.drops = [drop(p.feeds[0], 8)]
    p.checkIns = [.init(at: Date(timeIntervalSince1970: 1_800_000_000), fullness: .full, mood: .low, note: "ok")]
    p.endedAt = Date(timeIntervalSince1970: 1_800_100_000)
    let back = try JSONDecoder().decode(WeaningPlan.self, from: JSONEncoder().encode(p))
    #expect(back == p)

    let json = """
      {"startDate":{"year":2026,"month":9,"day":1},"targetDate":{"year":2026,"month":10,"day":1},
       "feeds":[{"id":"11111111-1111-1111-1111-111111111111","minute":720,"label":"Noon"}],
       "checkIns":[{"id":"22222222-2222-2222-2222-222222222222","at":0}]}
      """
    let old = try JSONDecoder().decode(WeaningPlan.self, from: Data(json.utf8))
    #expect(old.keepFeeds == 0 && !old.higherRisk && old.drops.isEmpty && old.endedAt == nil)
    #expect(old.checkIns[0].isClear && old.checkIns[0].note == "")
  }

  // MARK: pumping + last feed

  @Test("Rising pump output prompts a reminder")
  func pumping() {
    let p = plan(target: 29)
    var dropped = p
    dropped.drops = [drop(p.feeds[0], 8)]
    func pump(_ day: Int, _ ml: Double) -> PumpRecord { PumpRecord(startedAt: t(day: day, 9), leftMl: ml / 2, rightMl: ml / 2) }
    let before = (1...7).map { pump($0, 100) }
    let more = (8...10).map { pump($0, 150) }
    let less = (8...10).map { pump($0, 50) }
    let up = status(dropped, t(day: 10, 20), history: History(pumps: before + more)).pumping
    #expect(up?.rising == true && up?.reminder != nil)
    let down = status(dropped, t(day: 10, 20), history: History(pumps: before + less)).pumping
    #expect(down?.rising == false && down?.reminder == nil)
    #expect(status(dropped, t(day: 10, 20)).pumping == nil)
  }

  @Test("The last feed softens the wording")
  func lastFeed() {
    let p = plan(keep: 0)
    var dropped = p
    dropped.drops = [drop(p.feeds[0], 8), drop(p.feeds[1], 15), drop(p.feeds[2], 22)]
    let s = status(dropped, t(day: 30, 12))
    #expect(s.risk?.softened == true)
    #expect(s.lastFeedNote?.isEmpty == false)
    #expect(!WeaningGuidance.lastFeedNote.isEmpty)
    #expect(s.risk?.message.lowercased().contains("risk") == false)
  }

  // MARK: rev3

  @Test("B1: an earlier full check-in today blocks even after a later clear one")
  func b1() {
    var p = plan(start: 8, target: 29)
    p.checkIns = [.init(at: t(day: 8, 8, 0), fullness: .full), clear(t(day: 8, 8, 5))]
    let s = status(p, t(day: 8, 9))
    #expect(s.nextDrop?.canConfirm == false)
    #expect(s.nextDrop?.blockers == [.checkInNotClear])
    #expect(P.confirmDrop(p, history: History(), birthDate: nil, now: t(day: 8, 9), calendar: utc) == nil)
    // Projection: today's full pushes the earliest drop to day + 3.
    #expect(s.risk?.reasons.contains(.hold) == true)
    #expect(s.risk?.projectedFinish == d(8).adding(3 + 21, calendar: utc))
  }

  /// Reviewer B2: higher-risk, 4 feeds, Sep 1 → Sep 22 (7-day step), first drop slipped to Sep 12.
  func b2Plan() -> WeaningPlan {
    var p = plan(start: 1, target: 22, higherRisk: true)
    p.drops = [drop(p.feeds[0], 12)]
    return p
  }

  @Test("B2: a late first drop pushes later steps, never squeezes them")
  func b2() {
    let p = b2Plan()
    let planned = P.plannedDrops(plan: p, calendar: utc).map(\.day)
    #expect(planned == [d(19), d(26), d(12).adding(21, calendar: utc)])
    for (a, b) in zip([d(12)] + planned, planned) { #expect(Day.days(from: a, to: b, calendar: utc) >= 7) }
  }

  @Test("B2: moveTarget solves a step that lands on the new target")
  func b2Move() {
    let p = b2Plan()
    let now = t(day: 13, 12)
    let s = status(p, now)
    #expect(s.nextDrop!.dueOn >= d(12).adding(7, calendar: utc))
    #expect(s.risk?.level == .atRisk)
    #expect(s.risk!.projectedFinish > d(22))
    let moved = P.moveTarget(p, to: s.risk!.gentleTarget, history: History(), birthDate: nil, now: now, calendar: utc)
    let s2 = status(moved, now)
    #expect(s2.risk?.level == .onTrack)
    #expect(s2.risk!.projectedFinish <= moved.targetDate)
    let days = [d(12)] + P.plannedDrops(plan: moved, calendar: utc).map(\.day)
    for (a, b) in zip(days, days.dropFirst()) { #expect(Day.days(from: a, to: b, calendar: utc) >= 7) }
    // Nothing delaying and no drops: the step goes back to derived.
    var fresh = plan(start: 8, target: 29)
    fresh.stepDays = 5
    let reset = P.moveTarget(fresh, to: d(30), history: History(), birthDate: nil, now: t(day: 8, 9), calendar: utc)
    #expect(reset.stepDays == nil && reset.targetDate == d(30))
  }

  @Test("S1: cluster feeds count as one nursing session")
  func s1() {
    let p = plan(target: 29)
    let h = History(feeds: [nursing(t(day: 1, 6)), nursing(t(day: 1, 6, 10)), nursing(t(day: 1, 9)), nursing(t(day: 1, 12)), nursing(t(day: 1, 20))])
    let s = status(p, t(day: 2, 12), history: h).slips
    #expect(s.days[0].nursed == 4 && s.days[0].result == .onPlan)
  }

  /// Four allowed feeds; each day built from a nursed count (nil = no records).
  func slipHistory(_ counts: [Int?]) -> History {
    var recs: [FeedRecord] = []
    for (i, c) in counts.enumerated() {
      guard let c else { continue }
      if c == 0 { recs.append(bottle(t(day: i + 1, 9))) }
      for j in 0..<c { recs.append(nursing(t(day: i + 1, 6 + j * 3))) }
    }
    return History(feeds: recs)
  }

  @Test("S2: a slip hold needs two consecutive on-plan days to lift")
  func s2() {
    let p = plan(target: 29)
    func held(_ counts: [Int?]) -> Bool {
      status(p, t(day: counts.count + 1, 12), history: slipHistory(counts)).slips.notHolding
    }
    #expect(held([4, 6, 4, 4, 6]) == false)  // one slip in the last three
    #expect(held([6, 4, 6]))  // slip, on, slip
    #expect(held([6, 4, 6, 4]))  // + one on-plan: still held
    #expect(!held([6, 4, 6, 4, 4]))  // + second: released
    #expect(held([6, 4, 6, 4, nil, 4]))  // unknown resets the run
  }

  @Test("Nit 14: days inside a hold are never slips")
  func holdDaysNotSlips() {
    let p = plan(target: 29)
    let before = status(p, t(day: 4, 12), history: slipHistory([6, 6])).slips
    #expect(before.notHolding && before.slipCount == 2)
    let during = status(p, t(day: 5, 12), history: slipHistory([6, 6, 6, 6])).slips
    #expect(during.notHolding && during.slipCount == 2)  // days 3 and 4 were neutral
    let after = status(p, t(day: 7, 12), history: slipHistory([6, 6, 6, 4, 4])).slips
    #expect(!after.notHolding && after.slipCount == 2)
  }

  @Test("S3: stale escalations disappear")
  func s3() {
    let p = plan(checkIns: [.init(at: t(day: 2, 9), fever: true, mood: .veryLow)])
    let old = status(p, t(day: 25, 12)).escalations.map(\.kind)
    #expect(!old.contains(.clinicianToday) && !old.contains(.talkToProvider) && !old.contains(.slowDown))
    let fresh = status(p, t(day: 3, 12)).escalations.map(\.kind)
    #expect(fresh.contains(.clinicianToday) && fresh.contains(.talkToProvider))
  }

  @Test("S4: crisis stays prominent for 14 days")
  func s4() {
    let p = plan(checkIns: [.init(at: t(day: 8, 9), selfHarm: true), .init(at: t(day: 8, 9, 2))])
    let s = status(p, t(day: 8, 10))
    #expect(s.escalations.first?.kind == .crisis)
    #expect(status(p, t(day: 21, 9)).escalations.first?.kind == .crisis)
    #expect(!status(p, t(day: 23, 12)).escalations.contains { $0.kind == .crisis })
    #expect(P.crisisResources.map(\.number) == ["988", "911", "1-833-852-6262"])
  }

  @Test("S5: a frequent feeder drifting each day still gets every feed")
  func s5() {
    var recs: [FeedRecord] = []
    for day in 21...27 { for i in 0..<8 { recs.append(nursing(t(day: day, 0, i * 180 + (day - 21) * 25))) } }
    let out = P.suggestFeeds(history: History(feeds: recs), now: t(day: 28, 5), calendar: utc)
    #expect(out.count == 8)
  }

  @Test("S6: assess from mid-plan uses the real position")
  func s6() {
    let p0 = plan(start: 1, target: 29)
    var p = p0
    p.drops = [drop(p0.feeds[0], 8), drop(p0.feeds[1], 22)]
    let a = P.assess(plan: p, target: d(29), history: History(), birthDate: nil, now: t(day: 23, 12), calendar: utc)
    #expect(a.pace == .fasterThanGentle)
    #expect(P.assess(start: d(1), target: d(29), feedsToDrop: 2, calendar: utc).pace == .gentle)  // the old, wrong answer
    // No drops, nothing delaying: same as the simple form.
    let simple = P.assess(plan: p0, target: d(29), history: History(), birthDate: nil, now: t(day: 1, 9), calendar: utc)
    #expect(simple == P.assess(start: d(1), target: d(29), feedsToDrop: 4, calendar: utc))
  }

  @Test("S7/S8: only a truly last feed gets the note and the softened level")
  func s78() {
    let keep = plan(keep: 3)
    let k = status(keep, t(day: 1, 12))
    #expect(k.lastFeedNote == nil && k.risk?.softened == false)
    #expect(k.risk?.level == .onTrack)
    var last = plan(keep: 0)
    last.drops = [drop(last.feeds[0], 8), drop(last.feeds[1], 15), drop(last.feeds[2], 22)]
    let s = status(last, t(day: 30, 12))
    #expect(s.lastFeedNote != nil && s.risk?.softened == true && s.risk?.level == .onTrack)
  }

  @Test("Nits: hold only while running, empty plan is over, deleted feed doesn't lower allowed")
  func nits() {
    var fin = plan([600], start: 1, target: 8)
    fin.checkIns = [clear(t(day: 8, 9))]
    let done = P.confirmDrop(fin, history: History(), birthDate: nil, now: t(day: 8, 12), calendar: utc)!
    var tail = done
    tail.checkIns.append(.init(at: t(day: 9, 9), mood: .low))
    #expect(status(tail, t(day: 9, 12)).hold == nil)
    #expect(status(plan([720, 900], keep: 2), t(day: 3, 12)).phase == .over)
    var gone = plan()
    gone.drops = [.init(feedID: UUID(), day: d(1), confirmedAt: t(day: 1, 12))]
    #expect(status(gone, t(day: 4, 12), history: slipHistory([4, 4])).slips.days.allSatisfy { $0.allowed == 4 })
    #expect(WeaningGuidance.motherActions.contains { $0.contains("thin cloth") })
    #expect(WeaningGuidance.replacementFrom12.contains("offered in a cup"))
  }

  // MARK: rev4 (second review)

  func five(target: Int) -> WeaningPlan { plan([300, 480, 660, 840, 1020], start: 1, target: target) }

  @Test("R1: the slow-down move lands on track, with a hold released before or after last drop + 14")
  func r1SlowDownOnTrack() {
    for (checkIn, now) in [
      (WeaningPlan.CheckIn(at: t(day: 9, 9), mood: .low), t(day: 9, 12)),
      (WeaningPlan.CheckIn(at: t(day: 18, 9), mood: .low), t(day: 18, 12)),  // release (Sep 20) after last drop + 14
    ] {
      var p = five(target: 29)
      p.drops = [drop(p.feeds[0], 1), drop(p.feeds[1], 8)]
      p.checkIns = [checkIn]
      let target = status(p, now).escalations.first { $0.kind == .slowDown }!.suggestedTarget!
      let moved = P.moveTarget(p, to: target, history: History(), birthDate: nil, now: now, calendar: utc)
      let s = status(moved, now)
      #expect(moved.stepDays == 14)
      #expect(s.risk?.level == .onTrack)
      #expect(s.risk!.projectedFinish <= moved.targetDate)
      let days = P.plannedDrops(plan: moved, calendar: utc).map(\.day)
      #expect(zip(days, days.dropFirst()).allSatisfy { Day.days(from: $0, to: $1, calendar: utc) == 14 })
      if checkIn.at == t(day: 9, 9) { #expect(days.first == d(22)) }
    }
  }

  @Test("R2: gentleTarget never shortens a slower set step or lands before the target")
  func r2GentleNeverSpeedsUp() {
    var p = five(target: 27 + 30)  // Oct 27 (Sep has 30 days)
    p.drops = [drop(p.feeds[0], 1)]
    p.stepDays = 14
    p.checkIns = [.init(at: t(day: 14, 9), fullness: .painful)]
    let now = t(day: 15, 12)
    let r = status(p, now).risk!
    #expect(r.gentleTarget >= p.targetDate && r.gentleTarget >= r.projectedFinish)
    let moved = P.moveTarget(p, to: r.gentleTarget, history: History(), birthDate: nil, now: now, calendar: utc)
    #expect((moved.stepDays ?? 0) >= 14)
  }

  @Test("R3: a target before the next drop is rejected; a future too-fast one keeps the floor")
  func r3BeforeNextDrop() {
    var p = five(target: 29)
    p.drops = [drop(p.feeds[0], 1)]
    let now = t(day: 9, 12)
    let moved = P.moveTarget(p, to: d(5), history: History(), birthDate: nil, now: now, calendar: utc)
    #expect(moved == p)
    let a = P.assess(plan: p, target: d(5), history: History(), birthDate: nil, now: now, calendar: utc)
    #expect(a.pace == .tooFast && a.beforeNextDrop && a.message == WeaningGuidance.beforeNextDropMessage)
    #expect(a.projectedFinish > d(9))
    let fast = P.moveTarget(p, to: d(12), history: History(), birthDate: nil, now: now, calendar: utc)
    #expect(fast.stepDays == P.floorDays)
    let b = P.assess(plan: p, target: d(12), history: History(), birthDate: nil, now: now, calendar: utc)
    #expect(b.pace == .tooFast && !b.beforeNextDrop)
    // Last feed (rest == 0) with a target before the next drop.
    var last = plan([600], start: 1, target: 29)
    last.checkIns = [.init(at: t(day: 8, 9), fever: true)]
    let c = P.assess(plan: last, target: d(9), history: History(), birthDate: nil, now: t(day: 8, 12), calendar: utc)
    #expect(c.pace == .tooFast && c.beforeNextDrop)
  }

  @Test("R4: days inside a symptom hold are not slips")
  func r4HoldDaysNotSlips() {
    var p = plan(target: 29)
    p.checkIns = [.init(at: t(day: 1, 7), mood: .low)]
    var recs: [FeedRecord] = []
    for day in 1...3 { for j in 0..<6 { recs.append(nursing(t(day: day, 6 + j * 3))) } }
    let s = status(p, t(day: 4, 12), history: History(feeds: recs))
    #expect(s.slips.slipCount == 0 && !s.slips.notHolding)
    #expect(s.slips.days.allSatisfy { $0.result == .unknown })
    // Once a clear check-in releases the hold, slips count again.
    p.checkIns.append(clear(t(day: 3, 8)))
    let after = status(p, t(day: 6, 12), history: History(feeds: recs + [4, 5].flatMap { day in (0..<6).map { nursing(t(day: day, 6 + $0 * 3)) } }))
    #expect(after.slips.days.map(\.result) == [.unknown, .unknown, .unknown, .slip, .slip])
    #expect(after.slips.notHolding)
  }
}
