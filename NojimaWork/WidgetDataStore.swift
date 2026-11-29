import Foundation
import WidgetKit

enum WidgetDataStore {
    static var appGroup: String {
        Bundle.main.object(forInfoDictionaryKey: "APP_GROUP_IDENTIFIER") as? String ?? "group.jp.personal.nojimawork"
    }
    static func refresh(shifts: [Shift], settings: PaySettings?) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return }
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.calendar = Calendar(identifier: .gregorian)
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "en_US_POSIX")
        monthFormatter.calendar = Calendar(identifier: .gregorian)
        monthFormatter.dateFormat = "yyyy-MM"

        let today = Calendar.current.startOfDay(for: .now)
        let horizon = Calendar.current.date(byAdding: .day, value: 60, to: today) ?? today
        let upcomingShifts: [[String: String]] = shifts.filter { $0.date >= today && $0.date < horizon }
            .sorted { $0.start < $1.start }
            .map { ["date": dayFormatter.string(from: $0.date),
                    "dateLabel": $0.date.formatted(.dateTime.month().day().weekday(.abbreviated)),
                    "start": String($0.start.timeIntervalSince1970),
                    "time": "\(AppFormat.dateTime($0.start))–\(AppFormat.dateTime($0.end))"] }
        defaults.set(upcomingShifts, forKey: "upcomingShifts")

        var payByMonth: [String: String] = [:]
        if let settings {
            for offset in 0..<7 {
                guard let month = Calendar.current.date(byAdding: .month, value: offset, to: .now),
                      let summary = PayCalculator.summary(month: month, shifts: shifts, settings: settings) else { continue }
                payByMonth[monthFormatter.string(from: month)] = AppFormat.yen(summary.total)
            }
        }
        defaults.set(payByMonth, forKey: "payByMonth")
        defaults.set(Date.now, forKey: "updatedAt")
        WidgetCenter.shared.reloadAllTimelines()
    }
}
