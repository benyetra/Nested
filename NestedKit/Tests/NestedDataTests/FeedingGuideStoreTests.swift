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
}
