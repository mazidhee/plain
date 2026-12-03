import EventKit
import Foundation

extension Planner {
    // MARK: Is the calendar really there?

    /// Why the calendar can't be read, in plain words; nil when it can. Without this a missing permission looks
    /// like an empty week and plans land on top of meetings.
    func calendarProblem() -> String? {
        if !accounts.isEmpty { return nil }
        if mac.enabled || UserDefaults.standard.object(forKey: "macCalendarOn") == nil {
            switch mac.status {
            case .notDetermined: return "Plain hasn't been allowed to read your calendars yet, so I can't see your meetings. Allow it when macOS asks, or in System Settings → Privacy & Security → Calendars."
            case .denied, .restricted: return "Calendar access is off for Plain, so I can't see your meetings. Turn it on in System Settings → Privacy & Security → Calendars."
            case .writeOnly: return "Plain can only add to your calendar, not read it, so I can't see your meetings. Give it full access in System Settings → Privacy & Security → Calendars."
            default: break
            }
        }
        return "No calendar is connected, so I can't see your meetings."
    }
}
