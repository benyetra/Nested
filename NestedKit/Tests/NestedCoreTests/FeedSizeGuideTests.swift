import Foundation
import Testing

@testable import NestedCore

private let now = t(12)

private func daysAgo(_ days: Int, hour: Int = 12) -> Date {
  let day = utc.date(byAdding: .day, value: -days, to: utc.startOfDay(for: now))!
  return day.addingTimeInterval(Double(hour) * 3600)
}

private func born(_ ageDays: Int) -> Date { daysAgo(ageDays, hour: 8) }

private func setUp(_ edit: (inout FeedingGuide) -> Void = { _ in }) -> FeedingGuide {
  var g = FeedingGuide()
  g.isSetUp = true
  g.formulaType = .standard
  edit(&g)
  return g
}

private func weighed(_ grams: Double, at: Date = now) -> [WeightRecord] { [WeightRecord(at: at, grams: grams)] }

private func nursing(endedMinutesAgo minutes: Double) -> History {
  let end = now.addingTimeInterval(-minutes * 60)
  return History(feeds: [
    FeedRecord(
      startedAt: end.addingTimeInterval(-600), endedAt: end,
      kind: .nursing(leftSeconds: 600, rightSeconds: 0, endedOnSide: .left))
  ])
}

/// `count` bottles, `gapMinutes` apart from 00:10, on each of the last `days` days.
private func logged(_ count: Int, gapMinutes: Double, days: Int = 3) -> History {
  History(
    feeds: (1...days).flatMap { day in
      (0..<count).map { bottle(daysAgo(day, hour: 0).addingTimeInterval(600 + Double($0) * gapMinutes * 60)) }
    })
}

private func suggest(
  _ contents: BottleContents = .formula, guide: FeedingGuide = setUp(), age: Int? = 61,
  birth: Date? = nil, weights: [WeightRecord] = [], history: History = History(),
  isNursing: Bool = false, checksTopUp: Bool = true
) -> FeedSizeResult {
  FeedSizeGuide.suggest(
    contents: contents, guide: guide, birthDate: birth ?? age.map(born), weights: weights,
    history: history, isNursing: isNursing, now: now, calendar: utc, checksTopUp: checksTopUp)
}

private func amount(_ result: FeedSizeResult) -> FeedSizeAmount? {
  if case .amount(let a) = result { a } else { nil }
}

private func shown(_ ml: Double?, _ unit: VolumeUnit = .ml) -> Double? {
  ml.map { Volume.displayValue(ml: $0, unit: unit) }
}

/// Amount, low and high as displayed.
private func shown(_ a: FeedSizeAmount?, _ unit: VolumeUnit) -> [Double?] {
  [shown(a?.ml, unit), shown(a?.range?.lowerBound, unit), shown(a?.range?.upperBound, unit)]
}

struct GoldenCell: Sendable, CustomTestStringConvertible {
  var kg: Double
  var age: Int
  var feeds: Int
  var contents: BottleContents
  var oz: [Double]
  var ml: [Double]
  var testDescription: String { "\(kg) kg, \(age) d, \(contents)" }
}

private func row(
  _ kg: Double, _ age: Int, _ feeds: Int,
  _ formula: ([Double], [Double]), _ mixed: ([Double], [Double]), _ breast: ([Double], [Double])
) -> [GoldenCell] {
  [(BottleContents.formula, formula), (.mixed, mixed), (.breastMilk, breast)].map {
    GoldenCell(kg: kg, age: age, feeds: feeds, contents: $0.0, oz: $0.1.0, ml: $0.1.1)
  }
}

private let golden: [GoldenCell] =
  row(3.4, 14, 8, ([2.25, 2, 2.75], [70, 60, 80]), ([2.25, 2, 2.5], [65, 55, 75]), ([2.25, 1.75, 2.5], [65, 55, 75]))
  + row(4.6, 32, 8, ([3.25, 2.75, 3.75], [95, 80, 110]), ([3, 2.5, 3.5], [90, 75, 105]), ([3, 2.5, 3.25], [85, 75, 100]))
  + row(5.9, 76, 7, ([4.75, 4, 5.25], [135, 115, 160]), ([4.25, 3.5, 5], [125, 105, 145]), ([3.75, 3.25, 4.5], [115, 95, 130]))
  + row(6.9, 137, 6, ([5.5, 4.5, 6.25], [160, 135, 185]), ([5, 4.25, 5.75], [145, 125, 170]), ([4.5, 3.75, 5.25], [135, 115, 155]))

@Suite("Feed size guide")
struct FeedSizeGuideTests {
  @Test("Spec table, in both units", arguments: golden)
  func goldenTable(cell: GoldenCell) {
    let a = amount(suggest(cell.contents, age: cell.age, weights: weighed(cell.kg * 1000)))
    #expect(a?.feedsPerDay == cell.feeds)
    #expect(shown(a, .oz) == cell.oz)
    #expect(shown(a, .ml) == cell.ml)
  }

  @Test(arguments: [4600.0, 3500.0])
  func growthCurveInverse(grams: Double) {
    let z = WeightReference.zScore(grams: grams, ageDays: 32)
    #expect(abs(WeightReference.grams(zScore: z, ageDays: 32) - grams) < 0.01)
  }

  @Test func carriesWeightForward() {
    let at = daysAgo(31, hour: 9)
    let a = amount(suggest(weights: weighed(WeightReference.median(ageDays: 30), at: at)))
    #expect(shown(a, .ml) == [120, 100, 140])
    #expect(a?.basis == .weighed(on: at))
    #expect(abs((a?.weightGrams ?? 0) - WeightReference.median(ageDays: 61)) < 0.01)
    #expect(a?.ageDays == 61)
    #expect(a?.feedsPerDay == 7)
    #expect(abs((a?.dailyMl ?? 0) - WeightReference.median(ageDays: 61) * 0.165) < 0.01)
  }

  @Test func noWeight() {
    let a = amount(suggest())
    #expect(shown(a, .ml) == [120, 90, 150])
    #expect(a?.basis == .typicalWeight)
  }

  @Test func ignoresBadWeights() {
    let bad = [WeightRecord(at: now.addingTimeInterval(3600), grams: 9000), WeightRecord(at: daysAgo(1), grams: 0)]
    #expect(suggest(weights: bad) == suggest())
  }

  @Test("A lone implausible weigh-in counts as none", arguments: [43_000.0, 1])
  func implausibleWeightAlone(grams: Double) {
    #expect(suggest(age: 32, weights: weighed(grams)) == suggest(age: 32))
  }

  @Test func implausibleWeightAfterAGoodOne() {
    let good = weighed(4600, at: daysAgo(3))
    let result = suggest(age: 32, weights: good + weighed(43_000))
    #expect(result == suggest(age: 32, weights: good))
    #expect(amount(result)?.basis == .weighed(on: daysAgo(3)))
  }

  @Test func smallBabyIsStillUsed() {
    let small = WeightReference.grams(zScore: -3, ageDays: 32)
    let a = amount(suggest(age: 32, weights: weighed(small)))
    #expect(a?.basis == .weighed(on: now))
    #expect(abs((a?.weightGrams ?? 0) - small) < 0.01)
  }

  @Test func typosNeitherHideNorTriggerSlowGain() {
    let slow = [(14, 4000.0), (7, 4050), (1, 4100)].map { WeightRecord(at: daysAgo($0.0), grams: $0.1) }
    #expect(suggest(age: 76, weights: slow + weighed(43_000)) == .none(.slowGain))
    let fine = weighed(5900, at: daysAgo(7))
    #expect(suggest(age: 76, weights: fine + weighed(590)) == suggest(age: 76, weights: fine))
  }

  @Test func missedLogging() {
    let few = amount(suggest(age: 76, weights: weighed(5900), history: logged(3, gapMinutes: 240)))
    #expect(shown(few?.ml) == 160)
    #expect(few?.feedsPerDay == 6)
    let many = amount(suggest(age: 76, weights: weighed(5900), history: logged(20, gapMinutes: 65)))
    #expect(shown(many?.ml) == 80)
    #expect(many?.feedsPerDay == 12)
  }

  @Test func clusterCountsOnce() {
    let feeds = (1...3).flatMap { day in
      (0..<7).flatMap { i -> [FeedRecord] in
        let start = daysAgo(day, hour: 0).addingTimeInterval(600 + Double(i) * 3 * 3600)
        return [
          FeedRecord(startedAt: start, kind: .nursing(leftSeconds: 600, rightSeconds: 0, endedOnSide: nil)),
          bottle(start.addingTimeInterval(20 * 60)),
        ]
      }
    }
    #expect(FeedSizeGuide.feedsPerDay(history: History(feeds: feeds), ageDays: 76, now: now, calendar: utc) == 7)
  }

  @Test("Median of full days only, rounded half up")
  func feedsPerDayDays() {
    func day(_ ago: Int, _ count: Int) -> [FeedRecord] {
      (0..<count).map { bottle(daysAgo(ago, hour: 2 * $0)) }
    }
    func count(_ feeds: [FeedRecord], age: Int = 76) -> Int {
      FeedSizeGuide.feedsPerDay(history: History(feeds: feeds), ageDays: age, now: now, calendar: utc)
    }
    // The first day of logging is partial, today is unfinished, and four days ago is too old.
    #expect(count(day(5, 1) + day(4, 12) + day(3, 8) + day(2, 9) + day(0, 1)) == 9)
    #expect(count(day(3, 1) + day(2, 9)) == 9)
    #expect(count(day(5, 1) + day(3, 8) + day(2, 9)) == 9)
    #expect(count(day(2, 9)) == 7)
    #expect(count([]) == 7)
    // The birth day is left out even when something was logged before it.
    #expect(count(day(40, 1) + day(2, 12), age: 2) == 8)
    #expect(count(day(40, 1) + day(3, 10) + day(2, 12), age: 3) == 12)
  }

  @Test(
    "Each age row's default, limits and cap",
    arguments: [
      (6, 8, 8, 12, 2.0), (7, 8, 8, 12, 4), (27, 8, 8, 12, 4), (28, 8, 7, 12, 5), (60, 8, 7, 12, 5),
      (61, 7, 6, 12, 6), (121, 7, 6, 12, 6), (122, 6, 5, 10, 8),
    ])
  func ageRows(age: Int, usual: Int, least: Int, most: Int, maxOz: Double) {
    func count(_ history: History) -> Int {
      FeedSizeGuide.feedsPerDay(history: history, ageDays: age, now: now, calendar: utc)
    }
    #expect(count(History()) == usual)
    // A feed long before birth only stops the first logged day being treated as partial.
    let earlier = [bottle(daysAgo(400))]
    #expect(count(History(feeds: earlier + logged(1, gapMinutes: 60).feeds)) == least)
    #expect(count(History(feeds: earlier + logged(20, gapMinutes: 65).feeds)) == most)
    if age >= 7 {
      let capped = amount(suggest(age: age, weights: weighed(6000)))
      let cap = Volume.ml(fromOunces: maxOz)
      // 960 ml over the usual feeds is under the 8 oz cap.
      #expect(capped?.ml == min(960 / Double(usual), cap))
      #expect((capped?.range?.upperBound ?? .infinity) <= cap)
    }
  }

  @Test func firstWeek() {
    for age in [0, 1] {
      let a = amount(suggest(age: age, weights: weighed(3400)))
      #expect(shown(a?.ml, .oz) == 0.5)
      #expect(a?.range == nil)
      #expect(a?.basis == .firstWeek)
      #expect(a?.weightGrams == nil && a?.feedsPerDay == nil && a?.dailyMl == nil)
      #expect(a?.ageDays == age)
    }
    for age in [2, 4, 6] {
      let a = amount(suggest(age: age))
      #expect(shown(a, .oz) == [1.5, 1, 2])
      #expect(a?.basis == .firstWeek)
    }
    #expect(amount(suggest(age: 7))?.basis == .typicalWeight)
  }

  @Test func topUpWindowEdges() {
    #expect(suggest(history: nursing(endedMinutesAgo: 0)) == .none(.topUp))
    #expect(suggest(history: nursing(endedMinutesAgo: 29)) == .none(.topUp))
    #expect(suggest(history: nursing(endedMinutesAgo: 30)) == .none(.topUp))
    #expect(amount(suggest(history: nursing(endedMinutesAgo: 31))) != nil)
    #expect(suggest(isNursing: true) == .none(.topUp))
    let set = setUp { $0.pediatricianMl = 100 }
    #expect(suggest(guide: set, isNursing: true) == .none(.topUp))
    #expect(suggest(guide: set, history: nursing(endedMinutesAgo: 10)) == .none(.topUp))
  }

  @Test func topUpCheckCanBeSkipped() {
    let skipped = suggest(history: nursing(endedMinutesAgo: 10), isNursing: true, checksTopUp: false)
    #expect(skipped == suggest())
  }

  @Test func pediatricianWins() {
    let at = daysAgo(2)
    let set = setUp {
      $0.pediatricianMl = 100
      $0.pediatricianSetBy = "Dr. Lee"
      $0.pediatricianSetAt = at
      $0.formulaType = .enriched
      $0.dueDate = born(61).addingTimeInterval(35 * 86_400)
    }
    let a = amount(suggest(guide: set, weights: weighed(3000)))
    #expect(a?.ml == 100)
    #expect(a?.range == nil)
    #expect(a?.basis == .pediatrician(setBy: "Dr. Lee", at: at))
    #expect(a?.ageDays == nil && a?.weightGrams == nil && a?.feedsPerDay == nil && a?.dailyMl == nil)
    #expect(suggest(.breastMilk, guide: set, age: nil) == suggest(guide: set))
  }

  @Test func withheld() {
    #expect(suggest(guide: FeedingGuide()) == .none(.needsSetup))
    #expect(suggest(guide: FeedingGuide(), isNursing: true) == .none(.needsSetup))
    #expect(suggest(age: nil) == .none(.needsBirthDate))

    let birth = born(61)
    func due(_ days: Int) -> FeedingGuide {
      setUp { $0.dueDate = utc.date(byAdding: .day, value: days, to: utc.startOfDay(for: birth))! }
    }
    #expect(amount(suggest(guide: due(20))) != nil)
    #expect(suggest(guide: due(21)) == .none(.bornEarly))

    // Six calendar months before 2026-09-20 is 2026-03-20.
    let sixMonths = utc.date(from: DateComponents(year: 2026, month: 3, day: 20, hour: 23))!
    #expect(suggest(birth: sixMonths) == .none(.overSixMonths))
    #expect(amount(suggest(birth: sixMonths.addingTimeInterval(86_400))) != nil)

    // Gaining slowly as of the last weigh-in, a month ago.
    let slow = [(44, 4000.0), (37, 4050), (30, 4100)].map { WeightRecord(at: daysAgo($0.0), grams: $0.1) }
    #expect(suggest(age: 76, weights: slow) == .none(.slowGain))
    // Still under birth weight after two weeks.
    let under = [WeightRecord(at: born(20), grams: 3300), WeightRecord(at: daysAgo(10), grams: 3200)]
    #expect(suggest(age: 20, weights: under) == .none(.slowGain))
    // A future weigh-in can't count as regaining it.
    #expect(suggest(age: 20, weights: under + weighed(3600, at: now.addingTimeInterval(86_400))) == .none(.slowGain))

    #expect(suggest(guide: setUp { $0.formulaType = nil }) == .none(.needsFormulaType))
    #expect(suggest(guide: setUp { $0.formulaType = .other }) == .none(.needsFormulaType))
    for type in [FormulaType.hypoallergenic, .aminoAcid, .antiReflux, .enriched] {
      #expect(suggest(guide: setUp { $0.formulaType = type }) == .none(.specializedMilk))
    }
  }

  /// Weigh-ins by day of life for a baby who is `age` days old now.
  private func byDayOfLife(age: Int, _ entries: [(Int, Double)]) -> [WeightRecord] {
    entries.map { WeightRecord(at: daysAgo(age - $0.0), grams: $0.1) }
  }

  private func gain(age: Int, _ entries: [(Int, Double)]) -> InsightSeverity? {
    FeedSizeGuide.weightGain(
      birthDate: born(age), dueDate: nil, weights: byDayOfLife(age: age, entries), now: now, calendar: utc)
  }

  @Test(
    "Weight lost just after birth isn't slow gain",
    arguments: [[(0, 3400.0), (4, 3200), (14, 3500)], [(0, 3400), (14, 3550)]])
  func earlyWeightLoss(entries: [(Int, Double)]) {
    #expect(amount(suggest(age: 14, weights: byDayOfLife(age: 14, entries))) != nil)
  }

  @Test func slowGainAfterTheFirstDays() {
    let under = byDayOfLife(age: 15, [(0, 3400), (4, 3200), (14, 3300)])
    #expect(suggest(age: 15, weights: under) == .none(.slowGain))
    let slow = [(0, 3400.0), (4, 3200), (14, 3500), (24, 3550), (35, 3620)]
    #expect(suggest(age: 35, weights: byDayOfLife(age: 35, slow)) == .none(.slowGain))
    #expect(gain(age: 35, slow) == .attention)
  }

  @Test("A normal early dip with no weigh-in since isn't slow gain", arguments: [13, 14, 40])
  func earlyDipNotWeighedSince(age: Int) {
    let dip = byDayOfLife(age: age, [(0, 3400), (4, 3230)])
    #expect(amount(suggest(age: age, weights: dip)) != nil)
  }

  @Test("Under birth weight counts from a weigh-in on day 10 or later")
  func underBirthWeightFromDay10() {
    func result(weighedOn day: Int) -> FeedSizeResult {
      suggest(age: 14, weights: byDayOfLife(age: 14, [(0, 3400), (day, 3300)]))
    }
    #expect(amount(result(weighedOn: 9)) != nil)
    #expect(result(weighedOn: 10) == .none(.slowGain))
    #expect(result(weighedOn: 12) == .none(.slowGain))
  }

  @Test func weightGainLeavesOutTheFirstDays() {
    #expect(gain(age: 28, [(14, 3600), (21, 3810), (28, 4020)]) == .good)
    #expect(gain(age: 14, [(4, 3200), (14, 3250)]) == nil)
    #expect(gain(age: 14, [(5, 3200), (14, 3250)]) == .attention)
    #expect(gain(age: 14, []) == nil)
  }

  @Test("Days still match where the clocks change at midnight")
  func feedsPerDayAcrossAMidnightClockChange() throws {
    var santiago = Calendar(identifier: .gregorian)
    santiago.timeZone = try #require(TimeZone(identifier: "America/Santiago"))
    func at(_ day: Int, _ hour: Int) throws -> Date {
      try #require(santiago.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour)))
    }
    // Midnight on 6 September is skipped, so that day starts at 01:00.
    let changeDay = try at(6, 12)
    #expect(santiago.component(.hour, from: santiago.startOfDay(for: changeDay)) == 1)
    let feeds = try (2...5).flatMap { day in try (0..<9).map { bottle(try at(day, 2 * $0 + 1)) } }
    let count = FeedSizeGuide.feedsPerDay(
      history: History(feeds: feeds), ageDays: 76, now: changeDay, calendar: santiago)
    #expect(count == 9)
  }

  @Test func restrictionsFollowContents() {
    let enriched = setUp { $0.formulaType = .enriched }
    #expect(suggest(.formula, guide: enriched) == .none(.specializedMilk))
    #expect(suggest(.mixed, guide: enriched) == .none(.specializedMilk))
    #expect(amount(suggest(.breastMilk, guide: enriched)) != nil)

    let fortified = setUp { $0.breastMilkFortified = true }
    #expect(suggest(.breastMilk, guide: fortified) == .none(.specializedMilk))
    #expect(suggest(.mixed, guide: fortified) == .none(.specializedMilk))
    #expect(amount(suggest(.formula, guide: fortified)) != nil)

    let unset = setUp { $0.formulaType = nil }
    #expect(suggest(.mixed, guide: unset) == .none(.needsFormulaType))
    #expect(amount(suggest(.breastMilk, guide: unset)) != nil)
  }

  @Test func averageIgnoresTopUpAndPediatrician() {
    func average(_ guide: FeedingGuide) -> FeedSizeAmount? {
      FeedSizeGuide.averageNursingFeed(
        guide: guide, birthDate: born(76), weights: weighed(5900), history: nursing(endedMinutesAgo: 0),
        now: now, calendar: utc)
    }
    let a = average(setUp { $0.pediatricianMl = 100 })
    #expect(shown(a?.ml, .oz) == 3.75)
    #expect(average(FeedingGuide()) == nil)
    #expect(average(setUp { $0.breastMilkFortified = true }) == nil)
  }
}
