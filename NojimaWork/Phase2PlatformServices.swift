import Foundation
import SwiftData
import EventKit
import UserNotifications

struct CalendarSyncSummary {
    let imported: Int
    let updatedFromCalendar: Int
    let updatedInCalendar: Int
    let removed: Int

    var message: String {
        "同期完了：取込 \(imported)件／端末カレンダー更新 \(updatedFromCalendar)件／アプリ更新 \(updatedInCalendar)件／削除反映 \(removed)件"
    }
}

@MainActor
enum CalendarSyncService {
    private static let calendarTitle = "バイト先"
    private static var isSynchronizing = false

    static func importShifts(from start: Date, through end: Date, shifts: [Shift],
                             settings: PaySettings?, modelContext: ModelContext) async throws -> Int {
        let store = EKEventStore()
        try await requestCalendarAccess(store)
        guard let calendar = store.calendars(for: .event).first(where: { $0.title == calendarTitle }) else { return 0 }
        let endExclusive = Calendar.current.date(byAdding: .day, value: 1, to: end) ?? end
        let predicate = store.predicateForEvents(withStart: start, end: endExclusive, calendars: [calendar])
        let events = store.events(matching: predicate).filter { !$0.isAllDay }
        var occupied = shifts.map { ($0.date, $0.start, $0.end) }
        var imported = 0
        let calendarMath = Calendar.current

        for event in events {
            guard let eventStart = event.startDate, let eventEnd = event.endDate else { continue }
            let day = calendarMath.startOfDay(for: eventStart)
            let duplicate = occupied.contains {
                calendarMath.isDate($0.0, inSameDayAs: day) &&
                abs($0.1.timeIntervalSince(eventStart)) < 60 &&
                abs($0.2.timeIntervalSince(eventEnd)) < 60
            }
            guard !duplicate else { continue }
            let shift = Shift(date: day, start: eventStart, end: eventEnd,
                              breakMinutes: defaultBreakMinutes(for: eventStart, end: eventEnd, settings: settings),
                              kind: "その他", note: event.notes ?? "", source: "カレンダー取込")
            modelContext.insert(shift)
            occupied.append((day, eventStart, eventEnd))
            imported += 1
        }
        try modelContext.save()
        return imported
    }

    static func exportShifts(from start: Date, through end: Date, shifts: [Shift]) async throws -> Int {
        let store = EKEventStore()
        try await requestCalendarAccess(store)
        let targetCalendar = try calendar(named: calendarTitle, in: store)
        let calendar = Calendar.current
        let endExclusive = calendar.date(byAdding: .day, value: 1, to: end) ?? end
        let predicate = store.predicateForEvents(withStart: start, end: endExclusive, calendars: [targetCalendar])
        let existingEvents = store.events(matching: predicate)
        var occupied = existingEvents.compactMap { event -> (Date, Date)? in
            guard let start = event.startDate, let end = event.endDate else { return nil }
            return (start, end)
        }
        let selected = shifts.filter { $0.date >= start && $0.date <= end }.sorted { $0.start < $1.start }
        var exported = 0
        for shift in selected {
            let duplicate = occupied.contains {
                calendar.isDate($0.0, inSameDayAs: shift.date) &&
                abs($0.0.timeIntervalSince(shift.start)) < 60 &&
                abs($0.1.timeIntervalSince(shift.end)) < 60
            }
            guard !duplicate else { continue }
            let event = EKEvent(eventStore: store)
            event.calendar = targetCalendar
            event.title = "アルバイト（\(shift.kind)）"
            event.startDate = shift.start
            event.endDate = shift.end
            event.notes = shift.note
            try store.save(event, span: .thisEvent, commit: false)
            occupied.append((shift.start, shift.end))
            exported += 1
        }
        try store.commit()
        return exported
    }

    static func synchronize(shifts: [Shift], tombstones: [CalendarSyncTombstone],
                            settings: PaySettings?, modelContext: ModelContext) async throws -> CalendarSyncSummary {
        guard !isSynchronizing else { throw CalendarSyncError.syncInProgress }
        isSynchronizing = true
        defer { isSynchronizing = false }
        let store = EKEventStore()
        try await requestCalendarAccess(store)
        let targetCalendar = try calendar(named: calendarTitle, in: store)
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -365, to: calendar.startOfDay(for: .now)) ?? .distantPast
        let end = calendar.date(byAdding: .day, value: 730, to: .now) ?? .distantFuture
        let syncableShifts = shifts.filter {
            ($0.date >= start && $0.date <= end) ||
            $0.calendarEventIdentifier != nil || $0.calendarEventExternalIdentifier != nil
        }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: [targetCalendar])
        var events = store.events(matching: predicate)

        // Include linked events outside the normal sync window so calendar moves still propagate.
        for shift in syncableShifts {
            guard let identifier = shift.calendarEventIdentifier,
                  !events.contains(where: { $0.eventIdentifier == identifier }),
                  let linked = store.event(withIdentifier: identifier),
                  linked.calendar?.calendarIdentifier == targetCalendar.calendarIdentifier else { continue }
            events.append(linked)
        }

        var eventChangesPending = false
        var deletedRemoteIdentifiers = Set<String>()
        var removedCount = 0
        for tombstone in tombstones {
            let event = tombstone.eventIdentifier.flatMap { store.event(withIdentifier: $0) } ??
                events.first(where: { eventMatchesExternalIdentifier($0, tombstone.externalIdentifier) })
            if let event, event.calendar?.calendarIdentifier == targetCalendar.calendarIdentifier {
                try store.remove(event, span: .thisEvent, commit: false)
                if let identifier = event.eventIdentifier { deletedRemoteIdentifiers.insert(identifier) }
                eventChangesPending = true
            }
            modelContext.delete(tombstone)
            removedCount += 1
        }

        var matchedShiftIDs = Set<UUID>()
        var imported = 0
        var updatedFromCalendar = 0
        var updatedInCalendar = 0

        for event in events {
            if let identifier = event.eventIdentifier, deletedRemoteIdentifiers.contains(identifier) { continue }
            guard !event.isAllDay,
                  let eventStart = event.startDate, let eventEnd = event.endDate, eventEnd > eventStart else { continue }

            let existing = syncableShifts.first(where: { shiftMatchesEvent($0, event, calendar: calendar) })
            if let shift = existing {
                matchedShiftIDs.insert(shift.id)
                shift.calendarEventIdentifier = event.eventIdentifier
                shift.calendarEventExternalIdentifier = event.calendarItemExternalIdentifier
                let remoteModified = event.lastModifiedDate ?? event.startDate ?? .distantPast
                let localModified = shift.modifiedAt ?? shift.start
                if localModified > remoteModified.addingTimeInterval(1) {
                    if eventDiffersFromShift(event, shift) {
                        applyShiftToEvent(shift, event: event)
                        try store.save(event, span: .thisEvent, commit: false)
                        eventChangesPending = true
                        shift.modifiedAt = .now
                        updatedInCalendar += 1
                    }
                } else if eventDiffersFromShift(event, shift) {
                    let timingChanged = abs(shift.start.timeIntervalSince(eventStart)) >= 60 || abs(shift.end.timeIntervalSince(eventEnd)) >= 60
                    shift.date = calendar.startOfDay(for: eventStart)
                    shift.start = eventStart
                    shift.end = eventEnd
                    shift.kind = kind(from: event.title)
                    shift.note = event.notes ?? ""
                    if timingChanged {
                        shift.breakMinutes = defaultBreakMinutes(for: eventStart, end: eventEnd, settings: settings)
                    }
                    shift.source = "カレンダー取込"
                    shift.modifiedAt = remoteModified
                    updatedFromCalendar += 1
                }
            } else {
                let shift = Shift(
                    date: calendar.startOfDay(for: eventStart),
                    start: eventStart,
                    end: eventEnd,
                    breakMinutes: defaultBreakMinutes(for: eventStart, end: eventEnd, settings: settings),
                    kind: kind(from: event.title),
                    note: event.notes ?? "",
                    source: "カレンダー取込"
                )
                shift.calendarEventIdentifier = event.eventIdentifier
                shift.calendarEventExternalIdentifier = event.calendarItemExternalIdentifier
                shift.modifiedAt = event.lastModifiedDate ?? .now
                modelContext.insert(shift)
                matchedShiftIDs.insert(shift.id)
                imported += 1
            }
        }

        for shift in syncableShifts where !matchedShiftIDs.contains(shift.id) {
            if shift.calendarEventIdentifier != nil || shift.calendarEventExternalIdentifier != nil {
                // A linked calendar event was deleted or moved out of the "バイト先" calendar.
                modelContext.delete(shift)
                removedCount += 1
                continue
            }

            let event = EKEvent(eventStore: store)
            event.calendar = targetCalendar
            applyShiftToEvent(shift, event: event)
            try store.save(event, span: .thisEvent, commit: false)
            shift.calendarEventIdentifier = event.eventIdentifier
            shift.calendarEventExternalIdentifier = event.calendarItemExternalIdentifier
            shift.modifiedAt = .now
            eventChangesPending = true
            updatedInCalendar += 1
        }

        if eventChangesPending { try store.commit() }
        try modelContext.save()
        return CalendarSyncSummary(imported: imported, updatedFromCalendar: updatedFromCalendar,
                                   updatedInCalendar: updatedInCalendar, removed: removedCount)
    }

    private static func requestCalendarAccess(_ store: EKEventStore) async throws {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .fullAccess { return }
        guard status == .notDetermined else { throw CalendarSyncError.permissionDenied }
        guard try await store.requestFullAccessToEvents() else { throw CalendarSyncError.permissionDenied }
    }

    private static func calendar(named title: String, in store: EKEventStore) throws -> EKCalendar {
        if let existing = store.calendars(for: .event).first(where: { $0.title == title }) { return existing }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = title
        guard let source = store.defaultCalendarForNewEvents?.source ?? store.sources.first(where: { $0.sourceType == .local }) else {
            throw CalendarSyncError.noWritableCalendar
        }
        calendar.source = source
        try store.saveCalendar(calendar, commit: true)
        return calendar
    }

    private static func shiftMatchesEvent(_ shift: Shift, _ event: EKEvent, calendar: Calendar) -> Bool {
        if let eventIdentifier = shift.calendarEventIdentifier, event.eventIdentifier == eventIdentifier { return true }
        if eventMatchesExternalIdentifier(event, shift.calendarEventExternalIdentifier) { return true }
        guard let start = event.startDate, let end = event.endDate else { return false }
        return calendar.isDate(shift.date, inSameDayAs: start) &&
            abs(shift.start.timeIntervalSince(start)) < 60 && abs(shift.end.timeIntervalSince(end)) < 60
    }

    private static func eventMatchesExternalIdentifier(_ event: EKEvent, _ identifier: String?) -> Bool {
        guard let identifier, !identifier.isEmpty else { return false }
        return event.calendarItemExternalIdentifier == identifier
    }

    private static func eventDiffersFromShift(_ event: EKEvent, _ shift: Shift) -> Bool {
        guard let start = event.startDate, let end = event.endDate else { return true }
        return abs(shift.start.timeIntervalSince(start)) >= 60 ||
            abs(shift.end.timeIntervalSince(end)) >= 60 ||
            kind(from: event.title) != shift.kind ||
            (event.notes ?? "") != shift.note
    }

    private static func applyShiftToEvent(_ shift: Shift, event: EKEvent) {
        event.title = eventTitle(for: shift)
        event.startDate = shift.start
        event.endDate = shift.end
        event.notes = shift.note
    }

    private static func eventTitle(for shift: Shift) -> String {
        "アルバイト（\(shift.kind)）"
    }

    private static func kind(from title: String?) -> String {
        guard let title else { return "その他" }
        if title.contains("研修") { return "研修" }
        if title.contains("通常") { return "通常" }
        return "その他"
    }

    enum CalendarSyncError: LocalizedError {
        case permissionDenied, noWritableCalendar, syncInProgress
        var errorDescription: String? {
            switch self {
            case .permissionDenied: return "カレンダーへのフルアクセスが必要です。iPadの「設定」>「プライバシーとセキュリティ」>「カレンダー」から許可してください。"
            case .noWritableCalendar: return "書き込み可能なカレンダーが見つかりません。"
            case .syncInProgress: return "カレンダーを同期中です。少し待ってから再度お試しください。"
            }
        }
    }
}

@MainActor
enum LocalNotificationScheduler {
    private static let prefix = "nojima-shift-"

    static func scheduleShifts(_ shifts: [Shift], settings: PaySettings) async throws -> Int {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let oldIdentifiers = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: oldIdentifiers)

        guard settings.morningNotificationsEnabled || settings.weekdayDepartureReminderEnabled || settings.previousNightNotificationsEnabled else {
            return 0
        }
        let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        guard granted else { throw NotificationScheduleError.permissionDenied }

        let calendar = Calendar.current
        let now = Date.now
        let horizon = calendar.date(byAdding: .day, value: 45, to: now) ?? now
        var candidates: [(Date, UNNotificationRequest)] = []

        for shift in shifts where shift.date >= calendar.startOfDay(for: now) && shift.date < horizon {
            if settings.morningNotificationsEnabled,
               let fireDate = dateAtMinute(settings.morningNotificationMinute, on: shift.date), fireDate > now {
                let content = UNMutableNotificationContent()
                content.title = "今日のシフト"
                content.body = "\(AppFormat.dateTime(shift.start))–\(AppFormat.dateTime(shift.end))／出発目安 \(departureLabel(for: shift, calendar: calendar))\(settings.weatherNote.isEmpty ? "" : "／\(settings.weatherNote)")"
                content.sound = .default
                candidates.append((fireDate, request(id: "\(prefix)morning-\(shift.id)", content: content, date: fireDate, calendar: calendar)))
            }

            let weekday = calendar.component(.weekday, from: shift.date)
            if settings.weekdayDepartureReminderEnabled, (2...6).contains(weekday), !JapanHolidays.isHoliday(shift.date),
               let fireDate = dateAtMinute(settings.weekdayDepartureReminderMinute, on: shift.date), fireDate > now {
                let content = UNMutableNotificationContent()
                content.title = "学校を出発する目安です"
                content.body = "今日のシフトは\(AppFormat.dateTime(shift.start))開始です。出発前の確認をしましょう。"
                content.sound = .default
                candidates.append((fireDate, request(id: "\(prefix)departure-\(shift.id)", content: content, date: fireDate, calendar: calendar)))
            }

            if settings.previousNightNotificationsEnabled,
               let previousDay = calendar.date(byAdding: .day, value: -1, to: shift.date),
               let fireDate = dateAtMinute(settings.previousNightNotificationMinute, on: previousDay), fireDate > now {
                let content = UNMutableNotificationContent()
                content.title = "明日のシフト"
                content.body = "明日は\(AppFormat.dateTime(shift.start))–\(AppFormat.dateTime(shift.end))です。"
                content.sound = .default
                candidates.append((fireDate, request(id: "\(prefix)previous-\(shift.id)", content: content, date: fireDate, calendar: calendar)))
            }
        }

        for (_, notification) in candidates.sorted(by: { $0.0 < $1.0 }).prefix(60) {
            try await center.add(notification)
        }
        return min(candidates.count, 60)
    }

    static func scheduleCustomerReminder(id: UUID, date: Date?) async {
        let center = UNUserNotificationCenter.current()
        let identifier = "nojima-customer-\(id)"
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        guard let date, date > .now else { return }
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return }
        let content = UNMutableNotificationContent()
        // Keep names and free-text notes off the lock-screen notification.
        content.title = "お客様メモのリマインド"
        content.body = "設定した時刻です。アプリを開いて確認してください。"
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    static func cancelCustomerReminder(id: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["nojima-customer-\(id)"])
    }

    private static func request(id: String, content: UNMutableNotificationContent, date: Date, calendar: Calendar) -> UNNotificationRequest {
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return UNNotificationRequest(identifier: id, content: content,
                                     trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
    }

    private static func dateAtMinute(_ minute: Int, on date: Date) -> Date? {
        let calendar = Calendar.current
        return calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: date)
    }

    private static func departureLabel(for shift: Shift, calendar: Calendar) -> String {
        let weekday = calendar.component(.weekday, from: shift.date)
        let isHomeDay = weekday == 1 || weekday == 7 || JapanHolidays.isHoliday(shift.date)
        if isHomeDay {
            return shift.start.addingTimeInterval(-45 * 60).formatted(date: .omitted, time: .shortened)
        }
        return "13:05（学校発）"
    }

    enum NotificationScheduleError: LocalizedError {
        case permissionDenied
        var errorDescription: String? { "通知を許可してください。" }
    }
}

enum CSVExporter {
    static func create(month: Date, summary: MonthlyPaySummary) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ja_JP")
        formatter.dateFormat = "yyyy-MM-dd"
        var lines = ["日付,開始,終了,勤務分,基本給,時間外割増,深夜割増,交通費,合計"]
        for line in summary.lines.sorted(by: { $0.date < $1.date }) {
            lines.append([
                formatter.string(from: line.date),
                AppFormat.dateTime(line.start),
                AppFormat.dateTime(line.end),
                String(line.workMinutes), String(line.basePay), String(line.overtimePremium),
                String(line.lateNightPremium), String(line.transport), String(line.total)
            ].map(csvEscape).joined(separator: ","))
        }
        lines.append(["合計", "", "", String(summary.workMinutes), String(summary.basePay),
                      String(summary.overtimePremium), String(summary.lateNightPremium),
                      String(summary.transport), String(summary.total)].map(csvEscape).joined(separator: ","))
        let fileName = "nojima-pay-\(formatter.string(from: month)).csv"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        let contents = "\u{FEFF}" + lines.joined(separator: "\r\n")
        try contents.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        return url
    }

    private static func csvEscape(_ value: String) -> String {
        "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}
