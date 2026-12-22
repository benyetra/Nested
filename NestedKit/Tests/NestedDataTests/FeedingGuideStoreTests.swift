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

  @Test("Deleting all data removes the settings")
  func deletedWithBaby() throws {
    let (store, _) = try makeBabyStore(clock: TestClock(t(12)))
    try store.updateFeedingGuide { $0.isSetUp = true }
    try store.deleteAllData()
    #expect(try rows(store).isEmpty)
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

  @Test("A due date kept on this phone moves to the shared settings, once")
  func dueDateMovesToSharedRow() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock)
    DevicePrefs.dueDate = t(day: 15, 8)
    try DueDateSync.reconcile(try store.snapshot(now: clock.now), store: store)
    let guide = try #require(try store.feedingGuide())
    #expect(guide.dueDate == t(day: 15, 8))
    #expect(guide.dueDateRecorded)

    clock.advance(minutes: 5)
    try DueDateSync.reconcile(try store.snapshot(now: clock.now), store: store)
    #expect(try rows(store).map(\.editedAt) == [t(12)])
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
    try DueDateSync.reconcile(try store.snapshot(now: clock.now), store: store)
    #expect(DevicePrefs.dueDate == t(day: 22, 8))
    #expect(try store.feedingGuide()?.dueDate == t(day: 22, 8))

    try store.updateFeedingGuide { $0.dueDate = nil }
    try DueDateSync.reconcile(try store.snapshot(now: clock.now), store: store)
    #expect(DevicePrefs.dueDate == nil)
  }

  @Test("A snapshot read before the partner's date arrived doesn't overwrite it")
  func staleSnapshotKeepsSharedDueDate() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock)
    DevicePrefs.dueDate = t(day: 15, 8)
    let stale = try store.snapshot(now: clock.now)
    try store.updateFeedingGuide {
      $0.dueDate = t(day: 22, 8)
      $0.dueDateRecorded = true
    }
    try DueDateSync.reconcile(stale, store: store)
    #expect(try store.feedingGuide()?.dueDate == t(day: 22, 8))
  }

  @Test("With no due date on either side, nothing is written")
  func noLocalDateWritesNothing() throws {
    let clock = TestClock(t(12))
    let (store, _) = try makeBabyStore(clock: clock)
    try DueDateSync.reconcile(try store.snapshot(now: clock.now), store: store)
    #expect(try rows(store).isEmpty)
    #expect(DevicePrefs.dueDate == nil)
  }
}
