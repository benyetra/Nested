import Foundation
import NestedCore
import SQLiteData
import Testing

@testable import NestedData

@Suite("Feeding guide store", .serialized, .ownsDevicePrefs)
struct FeedingGuideStoreTests {
  func makeBabyStore(clock: TestClock, mode: FeedingMode = .mixed) throws -> (LiveEventStore, Baby) {
    let store = try makeStore(clock: clock)
    let baby = try store.createBaby(name: "Maddie", birthDate: t(day: 1, 8), feedingMode: mode, unit: .ml)
    return (store, baby)
  }

  func rows(_ store: LiveEventStore) throws -> [FeedingGuideRow] {
    try store.database.read { db in try FeedingGuideRow.all.fetchAll(db) }
  }

  @Test("Settings save one row and a later update keeps the earlier fields")
  func roundTrip() throws {
    let (store, _) = try makeBabyStore(clock: TestClock(t(12)))
    #expect(try store.feedingGuide() == nil)
    try store.updateFeedingGuide {
      $0.isSetUp = true
      $0.formulaType = .soy
    }
    try store.updateFeedingGuide { $0.breastMilkFortified = true }
    let guide = try #require(try store.feedingGuide())
    #expect(guide.isSetUp)
    #expect(guide.formulaType == .soy)
    #expect(guide.breastMilkFortified)
    #expect(try store.database.read { db in try FeedingGuideRow.fetchCount(db) } == 1)
  }

  @Test("The row's id is the baby's id, so two phones make one row")
  func rowUsesBabyID() throws {
    let (store, baby) = try makeBabyStore(clock: TestClock(t(12)))
    try store.updateFeedingGuide { $0.isSetUp = true }
    #expect(try rows(store).map(\.id) == [baby.id])
    #expect(try rows(store).map(\.babyID) == [baby.id])
  }

  @Test("A new guide starts from the baby's feeding mode")
  func newGuideStartsFromFeedingMode() throws {
    let (store, _) = try makeBabyStore(clock: TestClock(t(12)), mode: .bottle)
    var seen: FeedingPattern?
    try store.updateFeedingGuide { seen = $0.pattern }
    #expect(seen == .formula)
    #expect(try rows(store).isEmpty)

    try store.updateFeedingGuide { $0.isSetUp = true }
    #expect(try store.feedingGuide()?.pattern == .formula)
  }

  @Test("The store stamps who set the pediatrician's amount and when")
  func pediatricianStamp() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock)
    try store.updateFeedingGuide {
      $0.pediatricianMl = 90
      $0.pediatricianSetBy = "Someone else"
      $0.pediatricianSetAt = t(1)
    }
    #expect(try store.feedingGuide()?.pediatricianSetBy == "Bennett")
    #expect(try store.feedingGuide()?.pediatricianSetAt == t(12))

    clock.advance(minutes: 5)
    try store.updateFeedingGuide {
      $0.breastMilkFortified = true
      $0.pediatricianSetBy = "Someone else"
      $0.pediatricianSetAt = nil
    }
    #expect(try store.feedingGuide()?.pediatricianSetBy == "Bennett")
    #expect(try store.feedingGuide()?.pediatricianSetAt == t(12))

    try store.updateFeedingGuide { $0.pediatricianMl = nil }
    #expect(try store.feedingGuide()?.pediatricianSetBy == "")
    #expect(try store.feedingGuide()?.pediatricianSetAt == nil)
  }

  @Test("An update that changes nothing doesn't rewrite the row")
  func unchangedUpdateDoesNotWrite() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock)
    try store.updateFeedingGuide { $0.pediatricianMl = 90 }
    clock.advance(minutes: 5)
    try store.updateFeedingGuide { $0.pediatricianMl = 90 }
    #expect(try rows(store).map(\.editedAt) == [t(12)])
  }

  @Test("Settings that can't be encoded throw and leave the stored row alone")
  func unencodableGuideIsNotStored() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock)
    try store.updateFeedingGuide { $0.pediatricianMl = 90 }
    let stored = try rows(store)
    clock.advance(minutes: 5)
    #expect(throws: EncodingError.self) { try store.updateFeedingGuide { $0.pediatricianMl = .infinity } }
    #expect(try rows(store) == stored)
  }

  @Test("Settings that can't be decoded are left alone, not replaced with defaults")
  func undecodableGuideIsNotOverwritten() throws {
    let (store, baby) = try makeBabyStore(clock: TestClock(t(12)))
    try store.database.write { db in
      try FeedingGuideRow.insert {
        FeedingGuideRow(id: baby.id, babyID: baby.id, guide: "not json", updatedBy: "", editedAt: t(9))
      }.execute(db)
    }
    #expect(try store.feedingGuide() == nil)
    #expect(throws: DecodingError.self) { try store.updateFeedingGuide { $0.isSetUp = true } }
    #expect(try rows(store).map(\.guide) == ["not json"])
  }

  @Test("Deleting all data removes the settings and what this phone kept about the baby")
  func deletedWithBaby() throws {
    let (store, _) = try makeBabyStore(clock: TestClock(t(12)))
    try store.updateFeedingGuide { $0.isSetUp = true }
    DevicePrefs.dueDate = t(day: 15, 8)
    DevicePrefs.feedGuideOfferDismissed = true
    try store.deleteAllData()
    #expect(try rows(store).isEmpty)
    #expect(DevicePrefs.dueDate == nil)
    #expect(!DevicePrefs.feedGuideOfferDismissed)
  }

  /// Day 76 for the baby `makeBabyStore` creates.
  let day76 = t(day: 1, 8).addingTimeInterval(76 * 86_400)

  @Test("The snapshot carries the guide and every weigh-in, and suggests from them")
  func snapshotCarriesGuideAndWeights() throws {
    let clock = TestClock(day76)
    let (store, _) = try makeBabyStore(clock: clock)
    try store.updateFeedingGuide {
      $0.isSetUp = true
      $0.formulaType = .standard
    }
    _ = try store.logWeight(grams: 5900, at: day76, note: "")
    _ = try store.logWeight(grams: 5000, at: day76.addingTimeInterval(-30 * 86_400), note: "")

    let snapshot = try store.snapshot(now: clock.now)
    #expect(try snapshot.feedingGuide == store.feedingGuide())
    #expect(snapshot.weights.map(\.grams) == [5000, 5900])
    guard case .amount(let amount) = snapshot.feedSuggestion(contents: .formula, now: clock.now, calendar: utc)
    else {
      Issue.record("Expected an amount")
      return
    }
    #expect(Volume.displayValue(ml: amount.ml, unit: .ml) == 135)
  }

  @Test("A bottle starts on the usual amount, else the suggestion, else 90 ml")
  func startingAmount() throws {
    let clock = TestClock(day76)
    let (store, _) = try makeBabyStore(clock: clock)
    func starting() throws -> Double {
      try store.snapshot(now: clock.now).startingBottleMl(contents: .formula, now: clock.now, calendar: utc)
    }
    #expect(try starting() == 90)

    try store.updateFeedingGuide {
      $0.isSetUp = true
      $0.formulaType = .standard
    }
    _ = try store.logWeight(grams: 5900, at: day76, note: "")
    #expect(try starting() == 135)

    try store.logBottle(amountMl: 120, contents: .formula, at: day76.addingTimeInterval(-3 * 3600))
    #expect(try starting() == 120)
  }

  @Test("A running nursing session counts as a logged nursing feed")
  func runningNursingShowsReference() throws {
    let clock = TestClock(day76)
    let (store, _) = try makeBabyStore(clock: clock)
    try store.updateFeedingGuide {
      $0.isSetUp = true
      $0.pattern = .formula
    }
    func lines() throws -> [String] {
      try store.snapshot(now: clock.now).nursingReference(now: clock.now, calendar: utc)
    }
    #expect(try lines().isEmpty)
    _ = try store.startNursing(side: .left, at: clock.now, endSleep: false)
    #expect(try !lines().isEmpty)
  }

  @Test("A bottle's contents start from the setup, else the last bottle's")
  func startingContents() throws {
    let clock = TestClock(day76)
    let (store, _) = try makeBabyStore(clock: clock)
    func starting() throws -> BottleContents { try store.snapshot(now: clock.now).startingBottleContents }
    #expect(try starting() == .formula)

    try store.logBottle(amountMl: 120, contents: .mixed, at: day76.addingTimeInterval(-3 * 3600))
    try store.updateFeedingGuide { $0.pattern = .breastMilk }
    #expect(try starting() == .mixed)

    try store.updateFeedingGuide { $0.isSetUp = true }
    #expect(try starting() == .breastMilk)

    try store.updateFeedingGuide { $0.pattern = .alternating }
    #expect(try starting() == .mixed)
  }

  @Test("One-tap logging repeats the last bottle's contents, else what the setup says bottles hold")
  func oneTapContents() throws {
    let clock = TestClock(day76)
    let (store, _) = try makeBabyStore(clock: clock)
    func oneTap() throws -> BottleContents { try store.snapshot(now: clock.now).defaultBottleContents }
    try store.updateFeedingGuide { $0.pattern = .breastMilk }
    #expect(try oneTap() == .formula)
    try store.updateFeedingGuide { $0.isSetUp = true }
    #expect(try oneTap() == .breastMilk)
    try store.updateFeedingGuide { $0.pattern = .alternating }
    #expect(try oneTap() == .formula)

    try store.logBottle(amountMl: 120, contents: .mixed, at: day76.addingTimeInterval(-3 * 3600))
    try store.updateFeedingGuide { $0.pattern = .breastMilk }
    #expect(try oneTap() == .mixed)
  }

  @Test("With no number, a set-up guide keeps the first amount to the most for the age")
  func startingAmountIsCapped() throws {
    func starting(day: Int, unit: VolumeUnit = .ml, setUp: Bool = true) throws -> Double {
      let clock = TestClock(t(day: day, 12))
      let (store, made) = try makeBabyStore(clock: clock)
      var baby = made
      baby.unit = unit
      try store.updateBaby(baby)
      // No formula type, so no number.
      try store.updateFeedingGuide { $0.isSetUp = setUp }
      return try store.snapshot(now: clock.now).startingBottleMl(contents: .formula, now: clock.now, calendar: utc)
    }
    // Born on the 1st, so the 7th is day 6.
    #expect(try starting(day: 7) == 60)
    #expect(try starting(day: 7, unit: .oz) == Volume.ml(fromOunces: 2))
    #expect(try starting(day: 8) == 90)
    #expect(try starting(day: 7, setUp: false) == 90)
  }

  @Test("The setup page starts from the feeding mode and this baby's due date, else what's saved")
  func setupDraft() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock, mode: .bottle)
    func draft() throws -> FeedingGuide { try store.snapshot(now: clock.now).feedingGuideDraft }
    DevicePrefs.dueDate = t(day: 15, 8)
    #expect(try draft().pattern == .formula)
    #expect(try draft().dueDate == t(day: 15, 8))
    #expect(try !draft().isSetUp)
    #expect(try rows(store).isEmpty)

    try store.updateFeedingGuide {
      $0.isSetUp = true
      $0.pattern = .mixedBottles
      $0.dueDateRecorded = true
    }
    #expect(try draft() == store.feedingGuide())
    #expect(try draft().dueDate == nil)
  }

  @Test("Not now on the offer to set up is remembered on this phone")
  func offerDismissed() throws {
    _ = try makeStore(clock: TestClock(t(12)))
    #expect(!DevicePrefs.feedGuideOfferDismissed)
    DevicePrefs.feedGuideOfferDismissed = true
    #expect(DevicePrefs.feedGuideOfferDismissed)
  }

  @Test("A date only this phone has is never written in the background")
  func localDueDateIsNotWritten() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock)
    DevicePrefs.dueDate = t(day: 15, 8)
    DueDateSync.reconcile(try store.snapshot(now: clock.now))
    #expect(try rows(store).isEmpty)
    #expect(DevicePrefs.dueDate == t(day: 15, 8))
  }

  @Test("A recorded due date replaces this phone's copy, including born on time")
  func sharedDueDateWins() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock)
    try store.updateFeedingGuide {
      $0.dueDate = t(day: 22, 8)
      $0.dueDateRecorded = true
    }
    DevicePrefs.dueDate = t(day: 15, 8)
    DueDateSync.reconcile(try store.snapshot(now: clock.now))
    #expect(DevicePrefs.dueDate == t(day: 22, 8))
    #expect(try store.feedingGuide()?.dueDate == t(day: 22, 8))

    try store.updateFeedingGuide { $0.dueDate = nil }
    DueDateSync.reconcile(try store.snapshot(now: clock.now))
    #expect(DevicePrefs.dueDate == nil)
  }

  @Test("This baby's due date is the recorded one, else this phone's if it could be theirs")
  func snapshotDueDate() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock)
    func dueDate() throws -> Date? { try store.snapshot(now: clock.now).dueDate }
    #expect(try dueDate() == nil)

    DevicePrefs.dueDate = t(day: 15, 8)
    #expect(try dueDate() == t(day: 15, 8))

    // Left over from an earlier baby.
    DevicePrefs.dueDate = t(day: 15, 8).addingTimeInterval(-400 * 86_400)
    #expect(try dueDate() == nil)

    DevicePrefs.dueDate = t(day: 15, 8)
    try store.updateFeedingGuide {
      $0.dueDate = t(day: 22, 8)
      $0.dueDateRecorded = true
    }
    #expect(try dueDate() == t(day: 22, 8))

    try store.updateFeedingGuide { $0.dueDate = nil }
    #expect(try dueDate() == nil)
  }
}
