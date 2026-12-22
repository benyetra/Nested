import Foundation
import NestedCore
import Testing

@testable import NestedData

private let birth = t(day: 1, 8)
/// 8 pm on day 76.
private let now = birth.addingTimeInterval(76 * 86_400 + 12 * 3600)

private func hoursAgo(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }

private func bottle(_ hours: Double, _ contents: BottleContents = .formula) -> FeedRecord {
  FeedRecord(startedAt: hoursAgo(hours), kind: .bottle(amountMl: 120, contents: contents))
}

private func nursing(_ hours: Double, minutes: Double? = 20) -> FeedRecord {
  let start = hoursAgo(hours)
  return FeedRecord(
    startedAt: start, endedAt: minutes.map { start.addingTimeInterval($0 * 60) },
    kind: .nursing(leftSeconds: 600, rightSeconds: 600, endedOnSide: .left))
}

/// 5.9 kg and gaining well on day 76, with the same number of feeds every day, all before now, and 6
/// wet diapers today and one last night. `lastFeed` is the last of today's feeds.
private func makeSnapshot(
  _ pattern: FeedingPattern = .alternating, dailyFeeds: Int = 7, lastFeed: FeedRecord = bottle(3)
) -> NestedSnapshot {
  var guide = FeedingGuide()
  guide.isSetUp = true
  guide.pattern = pattern
  guide.formulaType = .standard

  var history = History()
  let feedHours: [Double] = [3, 5.5, 8, 10.5, 13, 15.5, 18]
  for day in [4.0, 3, 2, 1] {
    for hours in feedHours.prefix(dailyFeeds).reversed() { history.feeds.append(bottle(day * 24 + hours)) }
  }
  for hours in feedHours.prefix(dailyFeeds).dropFirst().reversed() { history.feeds.append(bottle(hours)) }
  history.feeds.append(lastFeed)
  let wetHours: [Double] = [23, 18, 15, 12, 9, 6, 3]
  history.diapers = wetHours.map { DiaperRecord(occurredAt: hoursAgo($0), kind: .wet) }

  var snapshot = NestedSnapshot.empty
  snapshot.baby = Baby(name: "Maddie", birthDate: birth, unit: .oz)
  snapshot.generatedAt = now
  snapshot.history = history
  snapshot.feedingGuide = guide
  snapshot.weights = [
    WeightRecord(at: hoursAgo(20 * 24 + 1), grams: 5300), WeightRecord(at: hoursAgo(1), grams: 5900),
  ]
  return snapshot
}

@Suite("Nursing reference")
struct NursingReferenceTests {
  private let cues = "Follow the baby's cues; offer the second side."
  private let average = "An average feed at this age is about 3.75 oz."

  private func lines(_ snapshot: NestedSnapshot) -> [String] {
    snapshot.nursingReference(now: now, calendar: utc)
  }

  @Test("Counts today's feeds and wet diapers, not last night's")
  func today() {
    #expect(lines(makeSnapshot()) == [cues, average, "Today: 7 feeds · 6 wet · gaining well"])
  }

  @Test("Nothing until the guide is set up")
  func needsSetup() {
    var snapshot = makeSnapshot()
    snapshot.feedingGuide?.isSetUp = false
    #expect(lines(snapshot).isEmpty)
    snapshot.feedingGuide = nil
    #expect(lines(snapshot).isEmpty)
  }

  @Test("Bottle patterns show it only once a nursing feed is logged", arguments: FeedingPattern.allCases)
  func pattern(_ pattern: FeedingPattern) {
    let always = pattern == .breastMilk || pattern == .alternating
    #expect(lines(makeSnapshot(pattern)).isEmpty == !always)
    #expect(lines(makeSnapshot(pattern, lastFeed: nursing(3))).count == 3)
    // Still nursing.
    #expect(lines(makeSnapshot(pattern, lastFeed: nursing(0.1, minutes: nil))).count == 3)
  }

  @Test("Too few weigh-ins don't read as gaining well, or as slow gain")
  func noWeighIns() {
    var snapshot = makeSnapshot()
    snapshot.weights = []
    #expect(lines(snapshot) == [cues, average, "Today: 7 feeds · 6 wet"])
  }

  @Test("Gaining well needs a weigh-in from the last 21 days")
  func gainingWellExpires() {
    func today(weighedDaysAgo days: Double) -> String? {
      var snapshot = makeSnapshot()
      snapshot.weights = [
        WeightRecord(at: hoursAgo((days + 20) * 24), grams: 4400), WeightRecord(at: hoursAgo(days * 24), grams: 5000),
      ]
      return lines(snapshot).last
    }
    #expect(today(weighedDaysAgo: 21) == "Today: 7 feeds · 6 wet · gaining well")
    #expect(today(weighedDaysAgo: 22) == "Today: 7 feeds · 6 wet")
  }

  @Test("Few wet diapers leave only the cues")
  func fewWet() {
    var snapshot = makeSnapshot()
    snapshot.history.diapers.removeLast(3)
    #expect(lines(snapshot) == [cues])
  }

  @Test("Fewer feeds than usual for the age leave only the cues")
  func fewFeeds() {
    #expect(lines(makeSnapshot(dailyFeeds: 5)) == [cues])
  }

  @Test("A usual number of feeds for the age isn't few, though the app's own flag still shows")
  func usualFeeds() {
    let snapshot = makeSnapshot()
    #expect(snapshot.flags(now: now, calendar: utc).contains { $0.kind == .fewFeeds })
    #expect(lines(snapshot).count == 3)
  }

  @Test("At day 20, 7 feeds are few unless the parent set a lower limit")
  func parentThreshold() {
    var snapshot = makeSnapshot()
    snapshot.baby?.birthDate = now.addingTimeInterval(-20 * 86_400)
    snapshot.weights = []
    #expect(lines(snapshot) == [cues])
    snapshot.baby?.flagMinFeeds = 6
    #expect(lines(snapshot).count == 3)
  }

  @Test("Other flags don't hide the lines")
  func otherFlags() {
    var snapshot = makeSnapshot()
    snapshot.history.diapers[6].stoolColor = .red
    #expect(snapshot.flags(now: now, calendar: utc).contains { $0.kind == .stoolColor })
    #expect(lines(snapshot).count == 3)
  }

  @Test("Slow gain leaves only the cues, just after nursing and with a pediatrician's amount too")
  func slowGain() {
    var snapshot = makeSnapshot(lastFeed: nursing(0.4))
    snapshot.weights[1].grams = 5350
    #expect(lines(snapshot) == [cues])
    snapshot.feedingGuide?.pediatricianMl = 90
    #expect(lines(snapshot) == [cues])
  }

  @Test("No average for another reason still shows today")
  func noAverage() {
    var snapshot = makeSnapshot()
    snapshot.feedingGuide?.breastMilkFortified = true
    #expect(lines(snapshot) == [cues, "Today: 7 feeds · 6 wet · gaining well"])
  }
}

@Suite("Planned bottle")
struct PlannedBottleTests {
  private func ounces(_ snapshot: NestedSnapshot) -> Double? {
    snapshot.plannedBottleAmount(now: now, calendar: utc).map { Volume.displayValue(ml: $0.ml, unit: .oz) }
  }

  @Test("Uses what the setup says bottles hold")
  func patternContents() {
    #expect(ounces(makeSnapshot(.formula)) == 4.75)
    #expect(ounces(makeSnapshot(.mixedBottles)) == 4.25)
    #expect(ounces(makeSnapshot(.breastMilk)) == 3.75)
  }

  @Test("Uses the last bottle's contents when they vary")
  func lastBottleContents() {
    var snapshot = makeSnapshot()
    #expect(ounces(snapshot) == 4.75)
    snapshot.lastBottle = Bottle(
      id: UUID(), babyID: UUID(), startedAt: hoursAgo(3), amountMl: 120, contents: .breastMilk,
      createdAt: now, editedAt: now)
    #expect(ounces(snapshot) == 3.75)
  }

  @Test("A nursing feed just now doesn't hide it")
  func afterNursing() {
    let snapshot = makeSnapshot(.formula, lastFeed: nursing(0.4))
    #expect(snapshot.feedSuggestion(contents: .formula, now: now, calendar: utc) == .none(.topUp))
    #expect(ounces(snapshot) == 4.75)
  }

  @Test("The pediatrician's amount keeps its source")
  func pediatrician() {
    var snapshot = makeSnapshot(lastFeed: nursing(0.4))
    snapshot.feedingGuide?.pediatricianMl = Volume.ml(fromOunces: 4)
    let amount = snapshot.plannedBottleAmount(now: now, calendar: utc)
    #expect(amount?.basis == .pediatrician(setBy: "", at: nil))
    #expect(ounces(snapshot) == 4)
  }

  @Test("None before setup or when the guide gives no number")
  func none() {
    var snapshot = makeSnapshot()
    snapshot.feedingGuide?.formulaType = nil
    #expect(ounces(snapshot) == nil)
    snapshot.feedingGuide = nil
    #expect(ounces(snapshot) == nil)
  }
}
