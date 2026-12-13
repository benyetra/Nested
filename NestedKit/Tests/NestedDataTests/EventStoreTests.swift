import Foundation
import NestedCore
import SQLiteData
import Testing

@testable import NestedData

/// A mutable clock the store reads, so tests control "now".
final class TestClock: @unchecked Sendable {
  var now: Date
  init(_ now: Date) { self.now = now }
  func advance(minutes: Double) { now = now.addingTimeInterval(minutes * 60) }
}

let utc: Calendar = {
  var c = Calendar(identifier: .gregorian)
  c.timeZone = TimeZone(identifier: "UTC")!
  return c
}()

func t(day: Int = 20, _ hour: Int, _ minute: Int = 0) -> Date {
  utc.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
}

/// Every defaults suite the tests create. `DevicePrefs.defaults` is one global that parallel suites
/// replace; keeping each old value alive means a reader on another thread can never touch freed
/// memory while a writer swaps it.
private let defaultsKeepAlive = LockedArray<UserDefaults>()

private final class LockedArray<Element>: @unchecked Sendable {
  private let lock = NSLock()
  private var items: [Element] = []
  func append(_ item: Element) {
    lock.lock()
    items.append(item)
    lock.unlock()
  }
}

/// FIFO async lock: one suite at a time may own the `DevicePrefs.defaults` global.
private actor DevicePrefsLock {
  static let shared = DevicePrefsLock()
  private var held = false
  private var waiters: [CheckedContinuation<Void, Never>] = []
  func acquire() async {
    if held { await withCheckedContinuation { waiters.append($0) } } else { held = true }
  }
  func release() {
    if waiters.isEmpty { held = false } else { waiters.removeFirst().resume() }
  }
}

/// Applied to every suite that touches `DevicePrefs.defaults`, so suites don't swap it under each other.
struct DevicePrefsTrait: SuiteTrait, TestScoping {
  func provideScope(for test: Test, testCase: Test.Case?, performing body: @Sendable () async throws -> Void) async throws {
    await DevicePrefsLock.shared.acquire()
    do { try await body() } catch { await DevicePrefsLock.shared.release(); throw error }
    await DevicePrefsLock.shared.release()
  }
}
extension Trait where Self == DevicePrefsTrait {
  static var ownsDevicePrefs: Self { Self() }
}

/// Store over an in-memory database with a named owner and controllable clock.
func makeStore(
  owner: String = "Bennett",
  clock: TestClock,
  database: (any DatabaseWriter)? = nil
) throws -> LiveEventStore {
  let defaults = UserDefaults(suiteName: "nested-tests-\(UUID().uuidString)")!
  defaultsKeepAlive.append(defaults)
  DevicePrefs.defaults = defaults
  let db = try database ?? NestedDatabase.openInMemory()
  return LiveEventStore(database: db, owner: { owner }, now: { clock.now }, calendar: utc)
}

@Suite("EventStore", .serialized, .ownsDevicePrefs)
struct EventStoreTests {
  @Test("Each event type can be created, edited, deleted and restored")
  func crudAllTypes() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: t(day: 1, 0), feedingMode: .mixed, unit: .ml)

    var created: [Entry] = []
    created.append(try store.logBottle(amountMl: 90, contents: .formula, at: t(9)))
    created.append(
      try store.logNursing(leftSeconds: 600, rightSeconds: 300, endedOn: .right, at: t(8), note: ""))
    _ = try store.startPump(at: t(7))
    created.append(try store.stopPump(leftMl: 40, rightMl: 50, destination: .fridge, at: t(7, 20)))
    created.append(try store.logDiaper(kind: .dirty, stoolColor: .yellow, consistency: .seedy, size: .medium, rash: false, at: t(6), note: ""))
    _ = try store.startSleep(location: .crib, at: t(4))
    created.append(try store.stopSleep(at: t(5)))
    created.append(try store.logNote(text: "Spit up after feed", tag: .spitUp, at: t(9, 30)))

    #expect(try store.entries(from: .distantPast, to: .distantFuture).count == 6)
    #expect(Set(created.map(\.kind)) == Set(EventKind.allCases))

    // Edit each.
    for entry in created {
      var edited = entry
      switch edited {
      case .bottle(var e): e.amountMl = 120; edited = .bottle(e)
      case .nursing(var s, let seg): s.note = "good latch"; edited = .nursing(s, segments: seg)
      case .pump(var e): e.leftMl = 60; edited = .pump(e)
      case .diaper(var e): e.kind = .wet; edited = .diaper(e)
      case .sleep(var e): e.location = .arms; edited = .sleep(e)
      case .note(var e): e.text = "Big spit up"; edited = .note(e)
      }
      try store.save(edited)
      #expect(try store.revisions(of: entry.id).count == 1)
    }
    let afterEdit = try store.entries(from: .distantPast, to: .distantFuture)
    #expect(afterEdit.contains { if case .bottle(let b) = $0 { b.amountMl == 120 } else { false } })
    // Editing a diaper to wet drops stool fields.
    #expect(afterEdit.contains { if case .diaper(let d) = $0 { d.kind == .wet && d.stoolColor == nil } else { false } })

    // Delete and undo each.
    for entry in afterEdit {
      try store.delete(entry)
      #expect(try store.entries(from: .distantPast, to: .distantFuture).count == 5)
      try store.restore(entry)
      #expect(try store.entries(from: .distantPast, to: .distantFuture).count == 6)
    }
    let restored = try store.entries(from: .distantPast, to: .distantFuture)
    #expect(restored == afterEdit)
  }

  @Test("Nursing timer: auto side, switch, pause, stop; elapsed from stored times")
  func nursingTimer() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .nursing, unit: .ml)

    // Previous session ended on the left after 15 min -> start on the right.
    try store.logNursing(leftSeconds: 900, rightSeconds: 0, endedOn: .left, at: t(7), note: "")
    let started = try store.startNursing(side: nil, at: t(10), endSleep: true)
    guard case .nursing(let session, let segments) = started else { Issue.record(); return }
    #expect(segments.map(\.side) == [.right])

    // Starting again returns the running session instead of a second one.
    let again = try store.startNursing(side: .left, at: t(10, 1), endSleep: true)
    #expect(again.id == session.id)

    clock.now = t(10, 8)
    try store.switchNursingSide(at: t(10, 8))
    clock.now = t(10, 12)
    try store.pauseNursing(at: t(10, 12))
    clock.now = t(10, 20)
    try store.resumeNursing(at: t(10, 20))
    clock.now = t(10, 23)
    let stopped = try store.stopNursing(at: t(10, 23), latchNote: nil)
    guard case .nursing(let done, let doneSegments) = stopped else { Issue.record(); return }
    let (l, r) = NursingMath.sideTotals(doneSegments, now: clock.now)
    #expect(r == 8 * 60)
    #expect(l == 7 * 60)  // 4 min before pause + 3 after
    #expect(done.pausedSeconds == 8 * 60)
    #expect(done.endedOnSide == .left)

    let snapshot = try store.snapshot(now: t(10, 30))
    #expect(snapshot.activeNursing == nil)
    #expect(snapshot.nextSide == .right)
  }

  @Test("Timers survive: a session started by one parent is stopped by the other")
  func crossDeviceStop() throws {
    let clock = TestClock(t(10))
    let db = try NestedDatabase.openInMemory()
    let yvette = try makeStore(owner: "Yvette", clock: clock, database: db)
    try yvette.createBaby(name: "Maddie", birthDate: nil, feedingMode: .nursing, unit: .oz)
    try yvette.startNursing(side: .left, at: t(10), endSleep: true)

    // A different store (another process / after relaunch) sees and stops the same timer.
    clock.now = t(10, 14)
    let bennett = LiveEventStore(database: db, owner: { "Bennett" }, now: { clock.now }, calendar: utc)
    #expect(try bennett.snapshot(now: clock.now).activeNursing != nil)
    let stopped = try bennett.stopNursing(at: clock.now, latchNote: nil)
    guard case .nursing(let s, let seg) = stopped else { Issue.record(); return }
    #expect(s.loggedBy == "Yvette")
    #expect(NursingMath.sideTotals(seg, now: clock.now).left == 14 * 60)
  }

  @Test("Only one sleep timer; starting a feed can end sleep")
  func sleepAndFeed() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .bottle, unit: .ml)
    let first = try store.startSleep(location: nil, at: t(9))
    let second = try store.startSleep(location: .crib, at: t(9, 30))
    #expect(first.id == second.id)

    try store.logBottle(amountMl: 90, contents: .formula, offeredMl: nil, formulaBrand: nil, at: t(10), note: "", endSleep: true)
    let snapshot = try store.snapshot(now: t(10, 1))
    #expect(snapshot.activeSleep == nil)
    #expect(snapshot.awakeSince == t(10))
    #expect(snapshot.lastSleep?.endedAt == t(10))
  }

  @Test("Stop active timers ends everything running")
  func stopAll() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    try store.startSleep(location: nil, at: t(9))
    try store.startPump(at: t(9, 10))
    try store.startNursing(side: .left, at: t(9, 20), endSleep: false)
    let stopped = try store.stopActiveTimers(at: t(10))
    #expect(stopped.count == 3)
    #expect(try !store.snapshot(now: t(10)).hasRunningTimer)
    #expect(throws: StoreError.nothingRunning) { try store.stopSleep(at: t(10)) }
  }

  @Test("Duplicate copies an entry to a new time with a new id")
  func duplicate() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    let entry = try store.logNursing(leftSeconds: 300, rightSeconds: 600, endedOn: .right, at: t(8), note: "")
    let copy = try store.duplicate(entry, at: t(10))
    #expect(copy.id != entry.id)
    #expect(copy.date == t(10))
    #expect(try store.entries(from: .distantPast, to: .distantFuture).count == 2)
    guard case .nursing(_, let segments) = copy else { Issue.record(); return }
    #expect(NursingMath.sideTotals(segments, now: t(11)) == (300, 600))
  }

  @Test("Switching units changes no stored data")
  func unitSwitch() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    var baby = try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .bottle, unit: .ml)
    try store.logBottle(amountMl: 88.71, contents: .breastMilk, at: t(9))
    let before = try store.entries(from: .distantPast, to: .distantFuture)
    baby.unit = .oz
    try store.updateBaby(baby)
    let after = try store.entries(from: .distantPast, to: .distantFuture)
    #expect(before == after)
    #expect(after.first?.title(unit: .oz) == "3 oz breast milk")
    #expect(after.first?.title(unit: .ml) == "90 ml breast milk")
  }
}

@Suite("Feed alarm", .serialized, .ownsDevicePrefs)
struct FeedAlarmStoreTests {
  @Test("11:40pm feed arms 2:40am; 1:15am feed moves it to 4:15am")
  func armAndReplace() throws {
    let clock = TestClock(t(23, 40))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .nursing, unit: .ml)
    try store.startNursing(side: nil, at: t(23, 40), endSleep: true)
    #expect(try store.snapshot(now: clock.now).feedAlarm?.fireAt == t(day: 21, 2, 40))

    clock.now = t(23, 55)
    try store.stopNursing(at: clock.now, latchNote: nil)
    clock.now = t(day: 21, 1, 15)
    try store.logBottle(amountMl: 60, contents: .breastMilk, at: t(day: 21, 1, 15))
    let alarm = try #require(try store.snapshot(now: clock.now).feedAlarm)
    #expect(alarm.fireAt == t(day: 21, 4, 15))
    #expect(alarm.handledAt == nil)
    #expect(alarm.setBy == "Bennett")
  }

  @Test("Backdated feeds older than the latest don't move the alarm")
  func backdated() throws {
    let clock = TestClock(t(23, 40))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .bottle, unit: .ml)
    try store.logBottle(amountMl: 90, contents: .formula, at: t(23, 30))
    try store.logBottle(amountMl: 30, contents: .formula, at: t(22))
    #expect(try store.snapshot(now: clock.now).feedAlarm?.fireAt == t(day: 21, 2, 30))
  }

  @Test("Manual alarm, handling, and daytime feeds clearing a pending alarm")
  func manualAndHandled() throws {
    let clock = TestClock(t(21))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .bottle, unit: .ml)
    try store.setFeedAlarm(fireAt: t(23, 30), manual: true)
    var snapshot = try store.snapshot(now: clock.now)
    #expect(snapshot.pendingAlarm(now: clock.now)?.isManual == true)

    try store.handleFeedAlarm()
    snapshot = try store.snapshot(now: clock.now)
    #expect(snapshot.pendingAlarm(now: clock.now) == nil)
    #expect(snapshot.feedAlarm?.handledBy == "Bennett")

    // Night feed arms; a daytime feed replaces it with nothing.
    clock.now = t(day: 21, 5)
    try store.logBottle(amountMl: 90, contents: .formula, at: clock.now)
    #expect(try store.snapshot(now: clock.now).pendingAlarm(now: clock.now)?.fireAt == t(day: 21, 8))
    clock.now = t(day: 21, 7, 30)
    try store.logBottle(amountMl: 90, contents: .formula, at: clock.now)
    #expect(try store.snapshot(now: clock.now).pendingAlarm(now: clock.now) == nil)
  }
}

@Suite("Snapshot, devices, import/export", .serialized, .ownsDevicePrefs)
struct SnapshotTests {
  @Test("Snapshot predictions and totals")
  func snapshot() throws {
    let clock = TestClock(t(day: 20, 11))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: t(day: 1, 0), feedingMode: .bottle, unit: .ml)
    for i in 0..<12 {
      try store.logBottle(amountMl: 90, contents: .formula, at: t(day: 19, 0).addingTimeInterval(Double(i) * 3 * 3600))
    }
    try store.logDiaper(kind: .wet, at: t(day: 20, 10, 30))
    let snapshot = try store.snapshot(now: clock.now)
    #expect(snapshot.babyName == "Maddie")
    #expect(snapshot.defaultBottleMl == 90)
    #expect(snapshot.feedPrediction?.expected == t(day: 20, 12))
    #expect(snapshot.todayWet == 1)
    #expect(snapshot.lastDiaper?.kind == .wet)
    #expect(snapshot.flags(now: clock.now, calendar: utc).map(\.kind) == [.fewWetDiapers])
  }

  @Test("Device rows record push tokens and alarm state")
  func devices() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(owner: "Yvette", clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    try store.updateDevice { $0.pushToStartToken = "abc" }
    try store.updateDevice { $0.alarmArmedFor = t(13) }
    let snapshot = try store.snapshot(now: clock.now)
    #expect(snapshot.devices.count == 1)
    #expect(snapshot.devices.first?.pushToStartToken == "abc")
    #expect(snapshot.devices.first?.alarmArmedFor == t(13))
    #expect(snapshot.devices.first?.ownerName == "Yvette")
  }

  @Test("CSV export imports into a fresh database with nothing lost; re-import is a no-op")
  func csvRoundTrip() throws {
    let clock = TestClock(t(12))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    try store.logBottle(amountMl: 90, contents: .formula, at: t(9))
    try store.logNursing(leftSeconds: 600, rightSeconds: 300, endedOn: .right, at: t(8), note: "a, b")
    try store.logDiaper(kind: .dirty, stoolColor: .mustardYellow, consistency: .seedy, size: nil, rash: true, at: t(7), note: "")
    try store.startSleep(location: .bassinet, at: t(5))
    try store.stopSleep(at: t(6))
    try store.logNote(text: "37.8°C", tag: .temperature, at: t(10))
    let csv = try store.exportCSV()

    let other = try makeStore(owner: "Yvette", clock: clock)
    try other.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    #expect(try other.importCSV(csv) == 5)
    #expect(try other.importCSV(csv) == 0)
    let imported = try other.entries(from: .distantPast, to: .distantFuture)
    let original = try store.entries(from: .distantPast, to: .distantFuture)
    #expect(imported.map { $0.title(unit: .ml) } == original.map { $0.title(unit: .ml) })
    #expect(imported.map(\.loggedBy) == original.map(\.loggedBy))
  }

  @Test("Writes without a baby fail clearly")
  func noBaby() throws {
    let store = try makeStore(clock: TestClock(t(10)))
    #expect(throws: StoreError.noBaby) { try store.logDiaper(kind: .wet) }
  }
}

@Suite("Delete all", .serialized, .ownsDevicePrefs)
struct DeleteAllTests {
  @Test("Deleting all data cascades to every entry")
  func deleteAll() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    try store.logBottle(amountMl: 90, contents: .formula, at: t(9))
    try store.logNursing(leftSeconds: 60, rightSeconds: 60, endedOn: .left, at: t(8), note: "")
    try store.setFeedAlarm(fireAt: t(12), manual: true)
    try store.deleteAllData()
    #expect(try store.baby() == nil)
    #expect(try store.database.read { db in try NursingSegment.all.fetchCount(db) } == 0)
    #expect(try store.database.read { db in try FeedAlarm.all.fetchCount(db) } == 0)
  }
}


@Suite("Questions", .serialized, .ownsDevicePrefs)
struct QuestionTests {
  @Test("Add, answer, toggle, restore and delete")
  func lifecycle() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)

    let q = try store.addQuestion(RichText(runs: [RichRun("Is this "), RichRun("spit up", bold: true), RichRun(" normal?")]))
    #expect(RichText(stored: q.body).plain == "Is this spit up normal?")
    #expect(q.askedBy == "Bennett" && !q.isDone)

    clock.advance(minutes: 5)
    try store.setQuestionDone(id: q.id, done: true)
    try store.setQuestionDone(id: q.id, done: false)

    try store.updateQuestion(id: q.id, body: RichText(stored: q.body), answer: RichText(plain: "Totally normal"))
    let updated = try #require(store.questions().first)
    #expect(updated.isDone && updated.doneAt != nil)
    #expect(RichText(stored: updated.answer).plain == "Totally normal")

    try store.deleteQuestion(id: q.id)
    #expect(try store.questions().isEmpty)
    try store.restoreQuestion(updated)
    #expect(try store.questions().count == 1)
  }

  @Test("Rich text round-trips and merges runs; plain strings still read")
  func richText() {
    let text = RichText(runs: [RichRun("a"), RichRun("b"), RichRun("c", bold: true), RichRun("")])
    #expect(text.runs.count == 2)
    #expect(RichText(stored: text.stored) == text)
    #expect(RichText(stored: "just words").plain == "just words")
    #expect(RichText(stored: "[not json").plain == "[not json")
    #expect(RichText(plain: "  \n").isEmpty)
    #expect(RichText().stored == "")
  }
}


@Suite("Avatars", .serialized, .ownsDevicePrefs)
struct AvatarTests {
  @Test("Set, replace and remove a photo per subject")
  func lifecycle() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)

    try store.setAvatar(subject: Avatar.babySubject, photo: Data([1, 2, 3]))
    try store.setAvatar(subject: Avatar.parentSubject("Yvette"), photo: Data([9]))
    clock.advance(minutes: 1)
    try store.setAvatar(subject: Avatar.babySubject, photo: Data([4, 5]))

    let all = try store.avatars()
    #expect(all.count == 2)
    #expect(all.first { $0.subject == Avatar.babySubject }?.photo == Data([4, 5]))

    try store.setAvatar(subject: Avatar.babySubject, photo: nil)
    #expect(try store.avatars().map(\.subject) == [Avatar.parentSubject("Yvette")])
  }
}

@Suite("Medications", .serialized, .ownsDevicePrefs)
struct MedicationStoreTests {
  private func makeMedication(_ store: LiveEventStore, at start: Date) throws -> Medication {
    var medication = try store.draftMedication()
    medication.name = "Vitamin D"
    medication.dose = "1 mL"
    medication.cadence = .fixedTimes
    medication.times = [20 * 60, 8 * 60]
    medication.startsAt = start
    try store.saveMedication(medication)
    return medication
  }

  @Test("Saved medicines keep their times, sorted, and show in the snapshot with their doses")
  func saveAndSnapshot() throws {
    let clock = TestClock(t(day: 3, 7))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    let saved = try makeMedication(store, at: t(day: 1, 0))

    let loaded = try #require(store.medications().first)
    #expect(loaded.id == saved.id && loaded.times == [8 * 60, 20 * 60] && loaded.dose == "1 mL")

    try store.logDose(medicationID: saved.id, dueAt: nil, at: t(day: 3, 8, 5), skipped: false)
    let snapshot = try store.snapshot(now: clock.now)
    #expect(snapshot.medications.count == 1)
    #expect(snapshot.medicationDoses.count == 1)
  }

  @Test("Giving a dose settles the nearest due time; both parents tapping is one dose")
  func bothParentsTap() throws {
    let clock = TestClock(t(day: 3, 8, 10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    let medication = try makeMedication(store, at: t(day: 1, 0))
    let due = t(day: 3, 8)

    let first = try store.logDose(medicationID: medication.id, dueAt: due, at: t(day: 3, 8, 10), skipped: false)
    // The partner's phone, a few seconds later, answering the same reminder.
    let second = try store.logDose(medicationID: medication.id, dueAt: due, at: t(day: 3, 8, 11), skipped: false)
    #expect(first.id == second.id)
    #expect(try store.doses(since: .distantPast).count == 1)

    // A repeat tap from the app a moment later is the same dose.
    let repeatTap = try store.logDose(medicationID: medication.id, dueAt: nil, at: t(day: 3, 8, 11), skipped: false)
    #expect(repeatTap.id == first.id)

    // Ten minutes later is a real extra dose, which the app warns about before logging.
    let extra = try store.logDose(medicationID: medication.id, dueAt: nil, at: t(day: 3, 8, 20), skipped: false)
    #expect(extra.id != first.id && extra.dueAt == nil)

    // The evening dose settles the evening due time.
    let evening = try store.logDose(medicationID: medication.id, dueAt: nil, at: t(day: 3, 20, 5), skipped: false)
    #expect(evening.dueAt == t(day: 3, 20))
    #expect(try store.doses(since: .distantPast).count == 3)
  }

  @Test("A skipped dose is recorded and an extra dose has no due time")
  func skippedAndExtra() throws {
    let clock = TestClock(t(day: 3, 12))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    let medication = try makeMedication(store, at: t(day: 1, 0))

    let skipped = try store.logDose(medicationID: medication.id, dueAt: t(day: 3, 8), at: t(day: 3, 9), skipped: true)
    #expect(skipped.skipped && skipped.dueAt == t(day: 3, 8))
    let extra = try store.logDose(medicationID: medication.id, dueAt: nil, at: t(day: 3, 14), skipped: false)
    #expect(extra.dueAt == nil)
  }

  @Test("Deleting a medicine deletes its doses; deleting the baby's data removes everything")
  func deleting() throws {
    let clock = TestClock(t(day: 3, 12))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    let medication = try makeMedication(store, at: t(day: 1, 0))
    let dose = try store.logDose(medicationID: medication.id, dueAt: nil, at: t(day: 3, 8, 5), skipped: false)

    try store.deleteDose(id: dose.id)
    #expect(try store.doses(since: .distantPast).isEmpty)
    try store.logDose(medicationID: medication.id, dueAt: nil, at: t(day: 3, 8, 5), skipped: false)
    try store.deleteMedication(id: medication.id)
    #expect(try store.medications().isEmpty && (try store.doses(since: .distantPast)).isEmpty)
  }
}

@Suite("Devices", .serialized, .ownsDevicePrefs)
struct DeviceListTests {
  @Test("A stale row from an old install is listed, can be removed, and this install can't be")
  func removeStaleDevice() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(owner: "Ben", clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    try store.updateDevice { _ in }

    // An earlier install of the same person, under the name they used then.
    let staleID = UUID()
    let stale = LiveEventStore(
      database: store.database, owner: { "Bennett" }, deviceID: staleID, now: { clock.now }, calendar: utc)
    try stale.updateDevice { _ in }

    var snapshot = try store.snapshot(now: clock.now)
    #expect(snapshot.otherDevices.map(\.id) == [staleID])

    try store.removeDevices(ids: [staleID, store.deviceID])
    snapshot = try store.snapshot(now: clock.now)
    #expect(snapshot.otherDevices.isEmpty)
    #expect(snapshot.devices.map(\.id) == [store.deviceID])
  }

  @Test("My own rows never count as a partner, whatever the case or spacing of my name")
  func ownRowsAreNotPartners() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(owner: "Bennett", clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    let other = LiveEventStore(
      database: store.database, owner: { " bennett " }, deviceID: UUID(), now: { clock.now }, calendar: utc)
    try other.updateDevice { _ in }
    try store.updateDevice { _ in }
    let snapshot = try store.snapshot(now: clock.now)
    #expect(snapshot.devices.count == 2)
    #expect(snapshot.otherDevices.isEmpty)
  }

  @Test("Last seen refreshes after a few hours even when nothing else changed")
  func lastSeenRefreshes() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(owner: "Yvette", clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    try store.updateDevice { _ in }
    clock.now = t(11)
    try store.updateDevice { _ in }
    #expect(try store.snapshot(now: clock.now).devices.first?.updatedAt == t(10))
    clock.now = t(17)
    try store.updateDevice { _ in }
    #expect(try store.snapshot(now: clock.now).devices.first?.updatedAt == t(17))
  }
}

@Suite("Forgotten timers", .serialized, .ownsDevicePrefs)
struct ForgottenTimerTests {
  func make() throws -> (LiveEventStore, TestClock) {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    return (store, clock)
  }

  func nursingEnd(_ store: LiveEventStore) throws -> (end: Date?, left: TimeInterval) {
    let entries = try store.entries(from: .distantPast, to: .distantFuture)
    for case .nursing(let session, let segments) in entries {
      return (session.endedAt, NursingMath.sideTotals(segments, now: t(23)).left)
    }
    return (nil, 0)
  }

  @Test("Stopping a feed that ran past 30 minutes on a side ends it at 30")
  func stopCapsSide() throws {
    let (store, _) = try make()
    try store.startNursing(side: .left, at: t(8), endSleep: false)
    try store.stopNursing(at: t(9, 30), latchNote: nil)
    let result = try nursingEnd(store)
    #expect(result.end == t(8, 30))
    #expect(result.left == 1800)
  }

  @Test("A diaper change ends a nursing timer left running, at the limit")
  func diaperEndsNursing() throws {
    let (store, _) = try make()
    try store.startNursing(side: .left, at: t(8), endSleep: false)
    try store.logDiaper(kind: .wet, stoolColor: nil, consistency: nil, size: nil, rash: false, at: t(9), note: "")
    #expect(try store.snapshot(now: t(9)).activeNursing == nil)
    #expect(try nursingEnd(store).end == t(8, 30))
  }

  @Test("A diaper soon after the feed starts ends it at the diaper time")
  func diaperEndsNursingEarly() throws {
    let (store, _) = try make()
    try store.startNursing(side: .left, at: t(8), endSleep: false)
    try store.logDiaper(kind: .wet, stoolColor: nil, consistency: nil, size: nil, rash: false, at: t(8, 12), note: "")
    #expect(try nursingEnd(store).end == t(8, 12))
  }

  @Test("A diaper ends a sleep timer left running")
  func diaperEndsSleep() throws {
    let (store, _) = try make()
    try store.startSleep(location: nil, at: t(8))
    try store.logDiaper(kind: .dirty, stoolColor: nil, consistency: nil, size: nil, rash: false, at: t(9), note: "")
    let snapshot = try store.snapshot(now: t(9))
    #expect(snapshot.activeSleep == nil)
    #expect(snapshot.lastSleep?.endedAt == t(9))
  }

  @Test("A back-dated diaper from before the timer started leaves it running")
  func backdatedLeavesTimer() throws {
    let (store, _) = try make()
    try store.startNursing(side: .left, at: t(8), endSleep: false)
    try store.logDiaper(kind: .wet, stoolColor: nil, consistency: nil, size: nil, rash: false, at: t(7), note: "")
    #expect(try store.snapshot(now: t(8, 5)).activeNursing != nil)
  }

  @Test("Starting a sleep ends nursing")
  func sleepEndsNursing() throws {
    let (store, _) = try make()
    try store.startNursing(side: .right, at: t(8), endSleep: false)
    try store.startSleep(location: nil, at: t(8, 20))
    let snapshot = try store.snapshot(now: t(8, 21))
    #expect(snapshot.activeNursing == nil)
    #expect(snapshot.activeSleep != nil)
  }

  @Test("Stale sweep closes old timers and leaves fresh ones")
  func staleSweep() throws {
    let (store, _) = try make()
    try store.startNursing(side: .left, at: t(8), endSleep: false)
    #expect(try store.closeStaleTimers(at: t(8, 20)).isEmpty)
    #expect(try store.closeStaleTimers(at: t(9)).count == 1)
    #expect(try nursingEnd(store).end == t(8, 30))
    try store.startPump(at: t(10))
    try store.startSleep(location: nil, at: t(10, 5))
    let closed = try store.closeStaleTimers(at: t(12))
    #expect(closed.count == 1)  // pump (45 min) closes; sleep (2 h) is normal
    #expect(try store.snapshot(now: t(12)).activeSleep != nil)
  }
}

@Suite("Weight", .serialized, .ownsDevicePrefs)
struct WeightStoreTests {
  @Test("Weigh-ins are saved oldest first, edited, deleted and restored")
  func crud() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: t(day: 1, 8), feedingMode: .mixed, unit: .oz)
    let second = try store.logWeight(grams: 3500, at: t(day: 12, 9), note: "")
    let first = try store.logWeight(grams: 3300, at: t(day: 5, 9), note: "home scale")
    #expect(try store.weighings().map(\.grams) == [3300, 3500])
    #expect(first.loggedBy == "Bennett")
    var edited = second
    edited.grams = 3550
    try store.saveWeight(edited)
    #expect(try store.weighings().last?.grams == 3550)
    try store.deleteWeight(id: first.id)
    #expect(try store.weighings().count == 1)
    try store.restoreWeight(first)
    #expect(try store.weighings().count == 2)
  }

  @Test("Trends reads every weigh-in and reaches back to the first one")
  func trendsRequest() throws {
    let clock = TestClock(Date())
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: Date().addingTimeInterval(-60 * 86_400), feedingMode: .mixed, unit: .ml)
    try store.logWeight(grams: 4000, at: Date().addingTimeInterval(-55 * 86_400), note: "")
    try store.logWeight(grams: 5200, at: Date().addingTimeInterval(-2 * 86_400), note: "")
    let value = try store.database.read { db in try TrendsRequest(days: 7).fetch(db) }
    #expect(value.weights.map(\.grams) == [4000, 5200])
  }

  @Test("Deleting all data removes weigh-ins too")
  func cascade() throws {
    let clock = TestClock(t(10))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: nil, feedingMode: .mixed, unit: .ml)
    try store.logWeight(grams: 3300, at: t(9), note: "")
    try store.deleteAllData()
    let count = try store.database.read { db in try Weighing.fetchCount(db) }
    #expect(count == 0)
  }
}

@Suite("Sleep plan store", .serialized, .ownsDevicePrefs)
struct SleepPlanStoreTests {
  @Test("A saved plan comes back in the snapshot, and its wake window drives the nap prediction")
  func roundTrip() throws {
    let clock = TestClock(t(12))
    let store = try makeStore(clock: clock)
    try store.createBaby(name: "Maddie", birthDate: t(day: 1, 8), feedingMode: .mixed, unit: .ml)
    #expect(try store.sleepPlan() == nil)
    var plan = SleepPlan.starter
    plan.enabled = true
    plan.stages = [SleepPlan.Stage(fromWeek: 0, wakeMinute: 420, napMinutes: [540], napLength: 90, wakeWindow: 100)]
    try store.saveSleepPlan(plan)
    try store.saveSleepPlan(plan)  // saving again replaces, never duplicates
    #expect(try store.sleepPlan() == plan)
    let count = try store.database.read { db in try SleepPlanRow.fetchCount(db) }
    #expect(count == 1)
    try store.startSleep(location: nil, at: t(9))
    try store.stopSleep(at: t(10))
    let snapshot = try store.snapshot(now: t(10, 5))
    #expect(snapshot.sleepPlan == plan)
    #expect(snapshot.napPrediction?.wakeWindow == TimeInterval(100 * 60))
  }
}

@Suite("Weaning plan store", .serialized, .ownsDevicePrefs)
struct WeaningPlanStoreTests {
  func plan() -> WeaningPlan {
    let day = WeaningPlan.Day(year: 2026, month: 12, day: 1)
    return WeaningPlan(
      startDate: day, targetDate: day.adding(28, calendar: .current),
      feeds: [WeaningPlan.Feed(minute: 480), WeaningPlan.Feed(minute: 720)])
  }

  @Test("A weaning plan saves one row, round-trips, and replaces on re-save")
  func roundTrip() throws {
    let store = try makeStore(clock: TestClock(t(12)))
    try store.createBaby(name: "Maddie", birthDate: t(day: 1, 8), feedingMode: .mixed, unit: .ml)
    #expect(try store.weaningPlan() == nil)
    var p = plan()
    try store.saveWeaningPlan(p)
    try store.saveWeaningPlan(p)
    #expect(try store.weaningPlan() == p)
    #expect(try store.database.read { db in try WeaningPlanRow.fetchCount(db) } == 1)
    #expect(try store.snapshot(now: t(12, 5)).weaningPlan == p)
    p.checkIns.append(WeaningPlan.CheckIn(at: t(12), fullness: .full))
    try store.saveWeaningPlan(p)
    #expect(try store.weaningPlan()?.checkIns.count == 1)
    #expect(try store.database.read { db in try WeaningPlanRow.fetchCount(db) } == 1)
  }
}

@Suite("Timer state for controls", .ownsDevicePrefs)
struct TimerStateCacheTests {
  let now = t(10)
  let started = t(9, 58)

  @Test("A write from the last few seconds beats a database read that may not have caught up")
  func freshCacheWins() {
    let cached = TimerStateCache.State(nursingStart: started, sleepStart: nil, updatedAt: now.addingTimeInterval(-2))
    let state = TimerStateCache.resolve(cached: cached, database: (nil, nil), now: now)
    #expect(state.nursingStart == started)
  }

  @Test("An older cache gives way to the database")
  func databaseWins() {
    let cached = TimerStateCache.State(nursingStart: started, sleepStart: nil, updatedAt: now.addingTimeInterval(-60))
    let state = TimerStateCache.resolve(cached: cached, database: (nil, nil), now: now)
    #expect(state.nursingStart == nil)
  }

  @Test("If the database can't be read, the last known state stands")
  func fallsBackToCache() {
    let cached = TimerStateCache.State(nursingStart: started, sleepStart: nil, updatedAt: now.addingTimeInterval(-600))
    #expect(TimerStateCache.resolve(cached: cached, database: nil, now: now).nursingStart == started)
    #expect(TimerStateCache.resolve(cached: nil, database: nil, now: now).nursingStart == nil)
  }

  @Test("State round-trips through the shared defaults")
  func roundTrip() {
    DevicePrefs.defaults = UserDefaults(suiteName: "nested-tests-\(UUID().uuidString)")!
    TimerStateCache.write(nursingStart: started, sleepStart: nil, now: now)
    #expect(TimerStateCache.read() == TimerStateCache.State(nursingStart: started, sleepStart: nil, updatedAt: now))
  }
}
