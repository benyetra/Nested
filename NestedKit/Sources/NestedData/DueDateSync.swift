import Foundation

/// Copies the due date recorded in the synced feed size guide settings to this phone's copy.
///
/// It never writes the settings: they are one value that the last writer replaces, so a blank row
/// written in the background could erase the setup the other phone just finished.
public enum DueDateSync {
  public static func reconcile(_ snapshot: NestedSnapshot) {
    guard let guide = snapshot.feedingGuide, guide.dueDateRecorded else { return }
    if DevicePrefs.dueDate != guide.dueDate { DevicePrefs.dueDate = guide.dueDate }
  }
}
