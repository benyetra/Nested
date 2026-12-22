import Foundation

/// Keeps the due date in the synced feed size guide settings and this phone's copy of it in step.
/// A phone that had its own date before the settings were synced moves it across.
public enum DueDateSync {
  /// Runs after every store change, so it writes only when something differs.
  public static func reconcile(_ snapshot: NestedSnapshot, store: any EventStore) throws {
    guard snapshot.baby != nil else { return }
    if let guide = snapshot.feedingGuide, guide.dueDateRecorded {
      if DevicePrefs.dueDate != guide.dueDate { DevicePrefs.dueDate = guide.dueDate }
    } else if let local = DevicePrefs.dueDate {
      try store.updateFeedingGuide {
        // The snapshot can be older than a date the partner just recorded.
        guard !$0.dueDateRecorded else { return }
        $0.dueDate = local
        $0.dueDateRecorded = true
      }
    }
  }
}
