import NestedCore
import NestedData
import SwiftUI
import UserNotifications

/// Optional predicted-feed reminders and gentle-flag notifications, with actionable buttons.
@MainActor
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
  static let shared = NotificationService()

  static let feedCategory = "FEED_REMINDER"
  static let flagCategory = "HEALTH_FLAG"
  static let feedReminderKey = "feedReminders"

  private enum Action {
    static let logBottle = "LOG_BOTTLE"
    static let startNursing = "START_NURSING"
    static let snooze = "SNOOZE_15"
  }

  private let center = UNUserNotificationCenter.current()
  private let reminderID = "predicted-feed"
  private var notifiedFlags: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: "notifiedFlags") ?? []) }
    set { UserDefaults.standard.set(Array(newValue.suffix(50)), forKey: "notifiedFlags") }
  }

  var feedRemindersEnabled: Bool {
    UserDefaults.standard.bool(forKey: Self.feedReminderKey)
  }

  func configure() {
    center.delegate = self
    let logBottle = UNNotificationAction(identifier: Action.logBottle, title: "Log bottle", options: [])
    let startNursing = UNNotificationAction(identifier: Action.startNursing, title: "Start nursing", options: [])
    let snooze = UNNotificationAction(identifier: Action.snooze, title: "Snooze 15 min", options: [])
    let given = UNNotificationAction(identifier: MedicationReminderService.given, title: "Given", options: [])
    let medSnooze = UNNotificationAction(identifier: MedicationReminderService.snooze, title: "Snooze 15 min", options: [])
    let skip = UNNotificationAction(identifier: MedicationReminderService.skip, title: "Skip", options: [.destructive])
    center.setNotificationCategories([
      UNNotificationCategory(
        identifier: MedicationReminderService.category, actions: [given, medSnooze, skip], intentIdentifiers: []),
      UNNotificationCategory(
        identifier: Self.feedCategory, actions: [logBottle, startNursing, snooze], intentIdentifiers: []),
      UNNotificationCategory(identifier: Self.flagCategory, actions: [], intentIdentifiers: []),
    ])
  }

  func requestAuthorization() async {
    _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
  }

  func reconcile(_ snapshot: NestedSnapshot) {
    scheduleFeedReminder(snapshot)
    scheduleWeaningStep(snapshot)
    postFlags(snapshot)
  }

  private func scheduleFeedReminder(_ snapshot: NestedSnapshot) {
    center.removePendingNotificationRequests(withIdentifiers: [reminderID])
    guard feedRemindersEnabled, let prediction = snapshot.feedPrediction, snapshot.activeNursing == nil
    else { return }
    let fireAt = prediction.earliest
    guard fireAt > Date() else { return }
    let content = UNMutableNotificationContent()
    content.title = "Feed window opening"
    content.body = "Next feed ~\(fireAt.formatted(date: .omitted, time: .shortened)) (\(prediction.basis))."
    content.categoryIdentifier = Self.feedCategory
    content.interruptionLevel = .timeSensitive
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fireAt.timeIntervalSinceNow), repeats: false)
    center.add(UNNotificationRequest(identifier: reminderID, content: content, trigger: trigger))
  }

  /// One notification at 9:00 on the day the engine says the next weaning drop is due. Nothing while a
  /// hold, a slip pause or the readiness gate keeps the drop closed; it comes back once that clears.
  /// ponytail: uses the snapshot's 14 days of history; slip pauses only look at the last few days.
  private func scheduleWeaningStep(_ snapshot: NestedSnapshot) {
    let id = "weaning-step"
    center.removePendingNotificationRequests(withIdentifiers: [id])
    let calendar = Calendar.current
    let now = Date()
    guard let plan = snapshot.weaningPlan else { return }
    let status = WeaningPlanner.status(
      plan: plan, history: snapshot.history, birthDate: snapshot.baby?.birthDate, now: now, calendar: calendar)
    let closed: Set<WeaningStatus.Blocker> = [.hold, .slipping, .checkInNotClear]
    guard status.phase == .active || status.phase == .upcoming, status.hold == nil,
      let next = status.nextDrop, closed.isDisjoint(with: next.blockers),
      let fireAt = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: next.dueOn.start(in: calendar)),
      fireAt > now
    else { return }
    let content = UNMutableNotificationContent()
    content.title = "Weaning"
    content.body = "Next weaning step is ready — check in."
    let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireAt)
    center.add(
      UNNotificationRequest(
        identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
  }

  private func postFlags(_ snapshot: NestedSnapshot) {
    guard let baby = snapshot.baby, baby.flagNotifications else { return }
    let now = Date()
    let day = now.formatted(.iso8601.year().month().day())
    var notified = notifiedFlags
    for flag in snapshot.flags(now: now) {
      let key = "\(day)-\(flag.kind.rawValue)"
      guard !notified.contains(key) else { continue }
      notified.insert(key)
      let content = UNMutableNotificationContent()
      content.title = flag.title
      content.body = flag.detail
      content.categoryIdentifier = Self.flagCategory
      center.add(UNNotificationRequest(identifier: key, content: content, trigger: nil))
    }
    notifiedFlags = notified
  }

  // MARK: Delegate

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification
  ) async -> UNNotificationPresentationOptions {
    // The partner activity note is only for when Nested isn't open; the screen is live already.
    if notification.request.content.threadIdentifier == "nested-activity" { return [] }
    return [.banner, .sound, .list]
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse
  ) async {
    let action = response.actionIdentifier
    let info = response.notification.request.content.userInfo
    let medicationID = info["medicationID"] as? String
    let dueAt = info["dueAt"] as? Double
    let body = response.notification.request.content.body
    await MainActor.run {
      guard let store = try? SharedStore.store else { return }
      switch action {
      case Action.logBottle:
        let snapshot = try? store.snapshot(now: Date())
        let contents = snapshot?.defaultBottleContents ?? .formula
        _ = try? store.logBottle(
          amountMl: snapshot?.startingBottleMl(contents: contents, now: Date()) ?? 90, contents: contents,
          offeredMl: nil, formulaBrand: snapshot?.baby?.formulaBrand, at: Date(), note: "", endSleep: true)
      case Action.startNursing:
        _ = try? store.startNursing(side: nil, at: Date(), endSleep: true)
      case MedicationReminderService.given, MedicationReminderService.skip:
        guard let medicationID, let id = UUID(uuidString: medicationID) else { return }
        _ = try? store.logDose(
          medicationID: id, dueAt: dueAt.map { Date(timeIntervalSince1970: $0) }, at: Date(),
          skipped: action == MedicationReminderService.skip)
      case MedicationReminderService.snooze:
        guard let medicationID, let dueAt else { return }
        let content = UNMutableNotificationContent()
        content.title = "Medicine time"
        content.body = body
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        content.categoryIdentifier = MedicationReminderService.category
        content.userInfo = ["medicationID": medicationID, "dueAt": dueAt]
        UNUserNotificationCenter.current().add(
          UNNotificationRequest(
            identifier: MedicationReminderService.snoozeIdentifier(medicationID: medicationID, due: dueAt),
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 15 * 60, repeats: false)))
      case Action.snooze:
        let content = UNMutableNotificationContent()
        content.title = "Feed reminder"
        content.body = "Snoozed 15 minutes ago."
        content.categoryIdentifier = Self.feedCategory
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(
          UNNotificationRequest(
            identifier: "snoozed-feed", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 15 * 60, repeats: false)))
      default:
        break
      }
    }
  }
}
