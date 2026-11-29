import Foundation
import SwiftData

enum DailyReportTemplateDefaults {
    static let value = """
    【日報】
    日付：{{date}}
    対応件数：{{count}}件

    ■ お客様対応
    {{customer_memos}}

    ■ メモ
    {{free_memos}}

    ■ 共有・引き継ぎ
    """
}

@Model
final class Shift {
    @Attribute(.unique) var id: UUID
    var date: Date
    var start: Date
    var end: Date
    var breakMinutes: Int
    var kind: String
    var note: String
    var actualStart: Date?
    var actualEnd: Date?
    var bagCheckedAt: Date?
    var reportWrittenAt: Date?
    var source: String
    var modifiedAt: Date?
    var calendarEventIdentifier: String?
    var calendarEventExternalIdentifier: String?

    init(date: Date, start: Date, end: Date, breakMinutes: Int = 0,
         kind: String = "通常", note: String = "", source: String = "手入力") {
        self.id = UUID()
        self.date = date
        self.start = start
        self.end = end
        self.breakMinutes = breakMinutes
        self.kind = kind
        self.note = note
        self.bagCheckedAt = nil
        self.reportWrittenAt = nil
        self.source = source
        self.modifiedAt = .now
        self.calendarEventIdentifier = nil
        self.calendarEventExternalIdentifier = nil
    }
}

@Model
final class PaySettings {
    @Attribute(.unique) var id: UUID
    var hourlyWage: Int?
    var breakThresholdMinutes: Int?
    var breakDurationMinutes: Int?
    var closingDay: Int?
    var payday: Int?
    var transportMode: String?
    var transportPerDay: Int?
    var monthlyTransport: Int?
    var overtimeEnabled: Bool?
    var lateNightEnabled: Bool?
    var roundingMode: String
    var appLockEnabled: Bool
    var customerMemoRetentionDays: Int
    var monthlyGoal: Int?
    var pointRatePercent: Int
    var installmentFeeRatePercent: Int
    var geminiModel: String
    var morningNotificationsEnabled: Bool
    var weekdayDepartureReminderEnabled: Bool
    var previousNightNotificationsEnabled: Bool
    var morningNotificationMinute: Int
    var weekdayDepartureReminderMinute: Int
    var previousNightNotificationMinute: Int
    var weatherNote: String
    var calendarAutoSyncEnabled: Bool = true
    var calendarLastSyncedAt: Date?
    var dailyReportTemplate: String = DailyReportTemplateDefaults.value

    init() {
        self.id = UUID()
        self.hourlyWage = nil
        self.breakThresholdMinutes = nil
        self.breakDurationMinutes = nil
        self.closingDay = nil
        self.payday = nil
        self.transportMode = nil
        self.transportPerDay = nil
        self.monthlyTransport = nil
        self.overtimeEnabled = nil
        self.lateNightEnabled = nil
        self.roundingMode = "none"
        self.appLockEnabled = true
        self.customerMemoRetentionDays = 7
        self.monthlyGoal = nil
        self.pointRatePercent = 0
        self.installmentFeeRatePercent = 0
        self.geminiModel = "gemini-2.5-flash"
        self.morningNotificationsEnabled = false
        self.weekdayDepartureReminderEnabled = false
        self.previousNightNotificationsEnabled = false
        self.morningNotificationMinute = 8 * 60
        self.weekdayDepartureReminderMinute = 12 * 60 + 37
        self.previousNightNotificationMinute = 20 * 60
        self.weatherNote = ""
        self.dailyReportTemplate = DailyReportTemplateDefaults.value
    }

    var isInitialSetupComplete: Bool {
        guard let hourlyWage, hourlyWage > 0,
              let breakThresholdMinutes, breakThresholdMinutes > 0,
              breakDurationMinutes != nil,
              closingDay != nil, payday != nil,
              overtimeEnabled != nil, lateNightEnabled != nil else { return false }
        if transportMode == "none" { return true }
        if transportMode == "perDay" { return transportPerDay != nil }
        if transportMode == "monthly" { return monthlyTransport != nil }
        return false
    }
}

@Model
final class CustomerMemo {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var content: String
    var nextAction: String
    var remindAt: Date?
    var status: String
    var completedAt: Date?
    var handwritingData: Data?
    var linkedCalcId: UUID?
    var archivedAt: Date?

    init(name: String = "", content: String = "", status: String = "対応中") {
        self.id = UUID()
        self.name = name
        self.createdAt = .now
        self.content = content
        self.nextAction = ""
        self.status = status
        self.completedAt = nil
        self.handwritingData = nil
        self.linkedCalcId = nil
        self.archivedAt = nil
    }
}

@Model
final class FreeMemo {
    @Attribute(.unique) var id: UUID
    var title: String
    var body: String
    var pinned: Bool
    var updatedAt: Date
    var templateId: UUID?

    init(title: String = "", body: String = "") {
        self.id = UUID()
        self.title = title
        self.body = body
        self.pinned = false
        self.updatedAt = .now
        self.templateId = nil
    }
}

@Model
final class MemoTemplate {
    @Attribute(.unique) var id: UUID
    var title: String
    var body: String

    init(title: String, body: String) {
        self.id = UUID()
        self.title = title
        self.body = body
    }
}

@Model
final class CalcSheet {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var linkedCustomerId: UUID?

    init(title: String = "見積り") {
        self.id = UUID()
        self.title = title
        self.createdAt = .now
        self.linkedCustomerId = nil
    }
}

@Model
final class CalcColumn {
    @Attribute(.unique) var id: UUID
    var sheetId: UUID
    var title: String
    var order: Int

    init(sheetId: UUID, title: String, order: Int) {
        self.id = UUID()
        self.sheetId = sheetId
        self.title = title
        self.order = order
    }
}

@Model
final class CalcRow {
    @Attribute(.unique) var id: UUID
    var columnId: UUID
    var label: String
    /// 金額または割引率。円の金額は整数で保持します。
    var amount: Int
    var quantity: Int
    var kind: String
    var order: Int
    var note: String

    init(columnId: UUID, label: String = "", amount: Int = 0,
         quantity: Int = 1, kind: String = "通常", order: Int = 0, note: String = "") {
        self.id = UUID()
        self.columnId = columnId
        self.label = label
        self.amount = amount
        self.quantity = quantity
        self.kind = kind
        self.order = order
        self.note = note
    }
}

@Model
final class Phrase {
    @Attribute(.unique) var id: UUID
    var scene: String
    var text: String
    var order: Int

    init(scene: String, text: String, order: Int = 0) {
        self.id = UUID()
        self.scene = scene
        self.text = text
        self.order = order
    }
}

@Model
final class PresetAmount {
    @Attribute(.unique) var id: UUID
    var label: String
    var amount: Int

    init(label: String, amount: Int) {
        self.id = UUID()
        self.label = label
        self.amount = amount
    }
}

@Model
final class ShiftTemplate {
    @Attribute(.unique) var id: UUID
    var title: String
    /// Calendar weekday: Sunday = 1 ... Saturday = 7.
    var weekday: Int
    var startMinute: Int
    var endMinute: Int

    init(title: String, weekday: Int, startMinute: Int, endMinute: Int) {
        self.id = UUID()
        self.title = title
        self.weekday = weekday
        self.startMinute = startMinute
        self.endMinute = endMinute
    }
}

@Model
final class CalendarSyncTombstone {
    @Attribute(.unique) var id: UUID
    var eventIdentifier: String?
    var externalIdentifier: String?
    var createdAt: Date

    init(eventIdentifier: String?, externalIdentifier: String?) {
        self.id = UUID()
        self.eventIdentifier = eventIdentifier
        self.externalIdentifier = externalIdentifier
        self.createdAt = .now
    }
}
