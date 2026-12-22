import Foundation
import Testing

@testable import NestedCore

private func oz(_ value: Double) -> Double { Volume.ml(fromOunces: value) }

private let weighDay = t(day: 3, 9)

/// 5.9 kg, 76 days, 7 feeds of formula.
private func weighed() -> FeedSizeAmount {
  let daily = FeedSizeGuide.formulaDailyLimitMl  // 5.9 kg x 165 is past it
  let ml = daily / 7
  return FeedSizeAmount(
    ml: ml, range: ml * 0.85...ml * 1.15, basis: .weighed(on: weighDay), ageDays: 76,
    weightGrams: 5900, feedsPerDay: 7, dailyMl: daily)
}

private func typical() -> FeedSizeAmount {
  var a = weighed()
  a.basis = .typicalWeight
  return a
}

private func pediatrician(_ setBy: String, _ at: Date?) -> FeedSizeAmount {
  FeedSizeAmount(ml: 90, basis: .pediatrician(setBy: setBy, at: at))
}

private let firstWeek = FeedSizeAmount(
  ml: oz(1.5), range: oz(1)...oz(2), basis: .firstWeek, ageDays: 3)

private func reasons(
  _ a: FeedSizeAmount, _ contents: BottleContents = .formula, unit: VolumeUnit = .ml,
  now: Date = weighDay
) -> [String] {
  FeedSizeText.reasons(a, contents: contents, unit: unit, now: now, calendar: utc)
}

private func suggestion(_ a: FeedSizeAmount, _ unit: VolumeUnit) -> String {
  FeedSizeText.suggestion(a, unit: unit, calendar: utc)
}

private func spokenText(_ a: FeedSizeAmount, _ unit: VolumeUnit, now: Date = weighDay) -> String {
  FeedSizeText.spoken(a, unit: unit, now: now, calendar: utc)
}

private func planned(_ a: FeedSizeAmount, _ unit: VolumeUnit) -> String {
  FeedSizeText.planned(a, unit: unit, calendar: utc)
}

private func daysLater(_ days: Int) -> Date { weighDay.addingTimeInterval(Double(days) * 86_400) }

private let checkAmount = "Set over 4 weeks ago. Check that it's still right."

@Suite("FeedSizeText")
struct FeedSizeTextTests {
  @Test func amountAndRange() {
    #expect(FeedSizeText.amount(weighed(), unit: .oz) == "4.75 oz")
    #expect(FeedSizeText.range(weighed(), unit: .oz) == "range 4–5.25")
    #expect(FeedSizeText.amount(weighed(), unit: .ml) == "135 ml")
    #expect(FeedSizeText.range(pediatrician("Sam", nil), unit: .oz) == nil)
  }

  @Test func spoken() {
    #expect(
      spokenText(weighed(), .oz)
        == "Suggested 4 and three quarter ounces, range 4 to 5 and a quarter")
    #expect(spokenText(weighed(), .ml) == "Suggested 135 ml, range 115 to 160")
    let first = FeedSizeAmount(ml: oz(0.5), basis: .firstWeek, ageDays: 0)
    #expect(spokenText(first, .oz) == "Suggested half an ounce")
  }

  @Test("The line under the bottle amount")
  func suggestionLine() {
    #expect(suggestion(weighed(), .oz) == "Suggested 4.75 oz · range 4–5.25")
    #expect(suggestion(weighed(), .ml) == "Suggested 135 ml · range 115–160")
    let first = FeedSizeAmount(ml: oz(0.5), basis: .firstWeek, ageDays: 0)
    #expect(suggestion(first, .oz) == "Suggested 0.5 oz")
    let pediatrician = pediatrician("Sam", weighDay)
    #expect(suggestion(pediatrician, .ml) == "From your pediatrician: 90 ml · set Sep 3")
    #expect(FeedSizeText.usual(ml: oz(4), unit: .oz) == "Usually takes 4 oz")
  }

  @Test("The usual amount shows only next to an amount")
  func displayAmount() {
    let a = weighed()
    #expect(
      FeedSuggestionDisplay(.amount(a), usualMl: 120, offerDismissed: true) == .amount(a, usualMl: 120))
    #expect(
      FeedSuggestionDisplay(.amount(a), usualMl: nil, offerDismissed: false) == .amount(a, usualMl: nil))
  }

  @Test("Not now hides the offer to set up, and nothing else")
  func displayOffer() {
    func display(_ reason: FeedSizeResult.Reason, dismissed: Bool) -> FeedSuggestionDisplay {
      FeedSuggestionDisplay(.none(reason), usualMl: 120, offerDismissed: dismissed)
    }
    #expect(display(.needsSetup, dismissed: false) == .offer)
    #expect(display(.needsSetup, dismissed: true) == .hidden)
    let opensSettings: Set<FeedSizeResult.Reason> = [
      .bornEarly, .slowGain, .specializedMilk, .needsFormulaType,
    ]
    for reason in FeedSizeResult.Reason.allCases where reason != .needsSetup {
      #expect(
        display(reason, dismissed: true)
          == .reason(reason, opensSettings: opensSettings.contains(reason)))
    }
  }

  @Test func spokenPediatrician() {
    let a = pediatrician("Sam", weighDay)
    #expect(spokenText(a, .oz) == "From your pediatrician: 3 ounces, set Sep 3")
    #expect(spokenText(a, .ml) == "From your pediatrician: 90 ml, set Sep 3")
    #expect(spokenText(a, .ml, now: daysLater(29)) == "From your pediatrician: 90 ml, set Sep 3. \(checkAmount)")
  }

  @Test("A pediatrician's amount set more than 28 days ago asks for a check")
  func pediatricianCheck() {
    func check(_ a: FeedSizeAmount, _ days: Int) -> String? {
      FeedSizeText.pediatricianCheck(a, now: daysLater(days), calendar: utc)
    }
    let a = pediatrician("Sam", weighDay)
    #expect(check(a, 0) == nil)
    #expect(check(a, 28) == nil)
    #expect(check(a, 29) == checkAmount)
    #expect(check(pediatrician("Sam", nil), 29) == nil)
    #expect(check(weighed(), 60) == nil)
    let source = "Your pediatrician's amount, added by Sam on Sep 3"
    #expect(reasons(a, now: daysLater(28)) == [source])
    #expect(reasons(a, now: daysLater(29)) == [source, checkAmount])
  }

  @Test("With no date stored, a pediatrician's amount shows without one")
  func pediatricianWithoutDate() {
    let a = pediatrician("Sam", nil)
    #expect(suggestion(a, .ml) == "From your pediatrician: 90 ml")
    #expect(spokenText(a, .ml, now: daysLater(60)) == "From your pediatrician: 90 ml")
    #expect(planned(a, .ml) == "90 ml, from your pediatrician")
  }

  @Test(arguments: [
    (0.25, "a quarter ounce"), (0.75, "three quarters of an ounce"), (1.0, "1 ounce"),
    (1.5, "1 and a half ounces"), (2.0, "2 ounces"), (2.25, "2 and a quarter ounces"),
  ])
  func spokenOunces(value: Double, words: String) {
    let a = FeedSizeAmount(ml: oz(value), basis: .firstWeek)
    #expect(spokenText(a, .oz) == "Suggested \(words)")
  }

  @Test func reasonsListInputs() {
    #expect(
      reasons(weighed()) == [
        "About 5.90 kg today, from the weigh-in on Sep 3",
        "7 feeds a day",
        "Formula: about 960 ml a day",
      ])
    #expect(
      reasons(weighed(), .mixed, unit: .oz) == [
        "About 13 lb 0.1 oz today, from the weigh-in on Sep 3",
        "7 feeds a day",
        "Mixed: about 32.5 oz a day",
      ])
    #expect(
      reasons(typical(), .breastMilk) == [
        "About 5.90 kg, typical for this age, not measured",
        "Add a weigh-in for a better number",
        "7 feeds a day",
        "Breast milk: about 960 ml a day",
      ])
    #expect(reasons(firstWeek) == ["In the first week, the amount goes by age alone"])
    #expect(
      reasons(pediatrician("Sam", weighDay)) == ["Your pediatrician's amount, added by Sam on Sep 3"])
    #expect(reasons(pediatrician("", weighDay)) == ["Your pediatrician's amount, added on Sep 3"])
    #expect(reasons(pediatrician("Sam", nil)) == ["Your pediatrician's amount, added by Sam"])
    #expect(reasons(pediatrician("", nil)) == ["Your pediatrician's amount"])
  }

  @Test("Dates follow the calendar's time zone")
  func datesUseTimeZone() {
    var honolulu = utc
    honolulu.timeZone = TimeZone(identifier: "Pacific/Honolulu")!
    let lines = FeedSizeText.reasons(weighed(), contents: .formula, unit: .ml, now: weighDay, calendar: honolulu)
    #expect(lines.first == "About 5.90 kg today, from the weigh-in on Sep 2")
    let line = FeedSizeText.suggestion(pediatrician("Sam", weighDay), unit: .ml, calendar: honolulu)
    #expect(line == "From your pediatrician: 90 ml · set Sep 2")
  }

  @Test func noneText() {
    let expected: [FeedSizeResult.Reason: String] = [
      .needsSetup: "Set up the feed size guide to see a suggested amount.",
      .topUp: "Top-up after nursing. Start small and follow the baby's cues.",
      .needsBirthDate: "Add a birth date in Settings to see a suggested amount.",
      .overSixMonths:
        "The guide covers the first 6 months. Ask your pediatrician about amounts with solids.",
      .bornEarly: "For a baby born early, add the amount your pediatrician gave you.",
      .slowGain:
        "Weigh-ins show slow gain. Ask your pediatrician how much to offer, then add that amount.",
      .specializedMilk: "For this milk, add the amount your pediatrician gave you.",
      .needsFormulaType: "Choose a formula type to see a suggested amount.",
    ]
    for reason in FeedSizeResult.Reason.allCases {
      #expect(FeedSizeText.none(reason) == expected[reason])
    }
  }

  @Test func fixedCopy() {
    #expect(FeedSizeText.disclaimer == "General guidance, not medical advice.")
    #expect(
      FeedSizeText.cues == [
        "Hungry: rooting, hands to mouth, licking lips. Crying comes late.",
        "Full: turning away, slowing down, easily distracted. It's fine to leave some.",
        "Smacking lips after an empty bottle? Offer a little more.",
      ])
  }

  private let nursingCue = "Follow the baby's cues; offer the second side."

  private func nursing(
    average: FeedSizeAmount?, feeds: Int = 7, gainingWell: Bool = true, hasFlags: Bool = false
  ) -> [String] {
    FeedSizeText.nursing(
      average: average, feeds: feeds, wet: 6, gainingWell: gainingWell, hasFlags: hasFlags, unit: .oz)
  }

  /// Breast milk at 5.9 kg on day 76, 7 feeds a day.
  private let averageFeed = FeedSizeAmount(ml: 800.0 / 7, basis: .weighed(on: weighDay), ageDays: 76)

  @Test("Nursing lines: cues, an average feed, and today")
  func nursingLines() {
    let average = "An average feed at this age is about 3.75 oz."
    #expect(
      nursing(average: averageFeed) == [nursingCue, average, "Today: 7 feeds · 6 wet · gaining well"])
    #expect(
      nursing(average: averageFeed, gainingWell: false) == [nursingCue, average, "Today: 7 feeds · 6 wet"])
    #expect(nursing(average: nil) == [nursingCue, "Today: 7 feeds · 6 wet · gaining well"])
    #expect(nursing(average: nil, feeds: 1, gainingWell: false) == [nursingCue, "Today: 1 feed · 6 wet"])
  }

  @Test("With a flag, only the cues")
  func nursingWithFlags() {
    #expect(nursing(average: averageFeed, hasFlags: true) == [nursingCue])
  }

  @Test("A planned bottle's size says when it's the pediatrician's")
  func plannedBottle() {
    #expect(planned(weighed(), .oz) == "About 4.75 oz")
    #expect(planned(weighed(), .ml) == "About 135 ml")
    #expect(planned(pediatrician("Sam", weighDay), .ml) == "90 ml, from your pediatrician · set Sep 3")
  }

  private func planNote(_ a: FeedSizeAmount?, under note: String) -> String? {
    FeedSizeText.sleepPlanNote(a, under: note, name: "Maddie", unit: .oz, calendar: utc)
  }

  @Test(
    "The sleep plan's label shows when the stage's note gives a size",
    arguments: ["A bottle is 3–4 oz.", "Offer 120ml", "about 4 ounces", "1 Ounce", "5–7oz", "120 mL"])
  func sleepPlanNoteWithSize(note: String) {
    let general = "Bottle sizes in this note are general."
    #expect(planNote(nil, under: note) == general)
    #expect(planNote(weighed(), under: note) == "\(general) Suggested for Maddie: about 4.75 oz.")
    #expect(
      planNote(pediatrician("Sam", nil), under: note)
        == "\(general) For Maddie: 3 oz, from your pediatrician.")
    #expect(
      planNote(pediatrician("Sam", weighDay), under: note)
        == "\(general) For Maddie: 3 oz, from your pediatrician · set Sep 3.")
  }

  @Test(
    "Without a size in the note there's no label, only the amount",
    arguments: ["", "Feeds at 9, 12 and 3.", "Fine if she is dozing", "Pounces on the html toy"])
  func sleepPlanNoteWithoutSize(note: String) {
    #expect(planNote(nil, under: note) == nil)
    #expect(planNote(weighed(), under: note) == "Suggested for Maddie: about 4.75 oz.")
    #expect(
      planNote(pediatrician("Sam", nil), under: note) == "For Maddie: 3 oz, from your pediatrician.")
  }

  @Test func wordingRules() {
    var texts = FeedSizeResult.Reason.allCases.map(FeedSizeText.none) + FeedSizeText.cues
    texts += [FeedSizeText.disclaimer, FeedSizeText.usual(ml: 120, unit: .oz)]
    let amounts = [weighed(), typical(), firstWeek, pediatrician("Sam", weighDay), pediatrician("", nil)]
    for a in amounts {
      for contents in BottleContents.allCases {
        texts += reasons(a, contents, now: daysLater(29))
      }
      texts.append(spokenText(a, .oz, now: daysLater(29)))
      texts.append(suggestion(a, .oz))
      texts.append(planned(a, .oz))
      if let note = planNote(a, under: "3–4 oz") { texts.append(note) }
      texts += nursing(average: a)
    }
    for text in texts {
      for word in ["should", "target", "goal", "behind"] {
        #expect(!text.localizedCaseInsensitiveContains(word), "\(text)")
      }
    }
  }
}
