import SwiftUI
import SwiftData
import Charts
import UIKit

struct ShiftHomeView: View {
    let openSettings: () -> Void
    @Binding var showsPayroll: Bool

    var body: some View {
        VStack(spacing: 0) {
            Picker("シフト画面", selection: $showsPayroll) {
                Text("カレンダー").tag(false)
                Text("給与見込み").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 10)

            if showsPayroll {
                PayrollView()
            } else {
                ShiftCalendarView()
            }
        }
        .navigationTitle("シフト")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: openSettings) { Image(systemName: "gearshape.fill") }
                    .accessibilityLabel("設定")
            }
        }
    }
}

private enum ShiftScreenRoute: Identifiable {
    case editor(Date, Shift?)
    case bulk(Date)
    case templates
    var id: String {
        switch self {
        case .editor(let date, let shift): return "editor-\(shift?.id.uuidString ?? String(date.timeIntervalSince1970))"
        case .bulk(let date): return "bulk-\(date.timeIntervalSince1970)"
        case .templates: return "templates"
        }
    }
}

private struct ShiftCalendarView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Shift.date) private var shifts: [Shift]
    @Query(sort: \ShiftTemplate.weekday) private var templates: [ShiftTemplate]
    @Query private var paySettings: [PaySettings]
    @Query private var calendarTombstones: [CalendarSyncTombstone]

    @State private var selectedMonth = Calendar.current.startOfMonth(for: .now)
    @State private var selectedDate = Calendar.current.startOfDay(for: .now)
    @State private var calendarMode = "月"
    @State private var activeRoute: ShiftScreenRoute?
    @State private var calendarMessage: String?
    @State private var notificationMessage: String?
    @State private var isPlatformTaskRunning = false

    private let weekdayNames = ["日", "月", "火", "水", "木", "金", "土"]
    private var settings: PaySettings? { paySettings.first }
    private var monthSummary: MonthlyPaySummary? {
        guard let settings else { return nil }
        return PayCalculator.summary(month: selectedMonth, shifts: shifts, settings: settings)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("カレンダー表示", selection: $calendarMode) {
                    Text("月").tag("月")
                    Text("週").tag("週")
                    Text("日").tag("日")
                }
                .pickerStyle(.segmented)

                monthSummaryCard
                dateNavigation

                if calendarMode == "日" {
                    dayDetail
                } else {
                    calendarGrid
                    selectedDayCard
                }

                platformActions

                HStack(spacing: 12) {
                    Button {
                        activeRoute = .editor(selectedDate, nil)
                    } label: {
                        Label("シフト追加", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { activeRoute = .bulk(selectedMonth) } label: {
                        Label("テンプレート一括登録", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                }
                Button { activeRoute = .templates } label: {
                    Label("テンプレートを編集", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
                Button("選択した週を翌週へコピー", systemImage: "doc.on.doc", action: copySelectedWeek)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .buttonStyle(.bordered)
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .sheet(item: $activeRoute) { route in
            switch route {
            case .editor(let date, let shift): ShiftEditorView(date: date, shift: shift, templates: templates, settings: settings)
            case .bulk(let month): BulkShiftRegistrationView(month: month, templates: templates, existingShifts: shifts, settings: settings)
            case .templates: TemplateManagerView()
            }
        }
    }

    private var monthSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("\(selectedMonth.formatted(.dateTime.year().month()))締めの合計", systemImage: "chart.bar.fill")
                    .font(.headline)
                Spacer()
                Text("\(monthSummary?.days ?? 0)日")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if let monthSummary {
                HStack(spacing: 24) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("勤務時間").font(.caption).foregroundStyle(.secondary)
                        Text(AppFormat.duration(monthSummary.workMinutes)).font(.title3.bold())
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("給与見込み").font(.caption).foregroundStyle(.secondary)
                        Text(AppFormat.yen(monthSummary.total)).font(.title3.bold()).foregroundStyle(.blue)
                    }
                }
            } else {
                Text("設定画面で時給などを入力すると表示します")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var dateNavigation: some View {
        HStack {
            Button { moveDate(-1) } label: { Image(systemName: "chevron.left").frame(width: 48, height: 48) }
                .buttonStyle(.bordered)
            Spacer()
            Text(calendarMode == "月" ? selectedMonth.formatted(.dateTime.year().month()) : selectedDate.formatted(.dateTime.year().month().day().weekday(.wide)))
                .font(.title3.bold())
            Spacer()
            Button { moveDate(1) } label: { Image(systemName: "chevron.right").frame(width: 48, height: 48) }
                .buttonStyle(.bordered)
        }
    }

    private var calendarGrid: some View {
        VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(weekdayNames.indices, id: \.self) { index in
                    Text(weekdayNames[index])
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(index == 0 ? Color.red : (index == 6 ? Color.blue : Color.gray))
                        .frame(maxWidth: .infinity, minHeight: 24)
                }
                ForEach(gridDates.indices, id: \.self) { index in
                    let date = gridDates[index]
                    if let date {
                        calendarCell(date)
                    } else {
                        Color.clear.frame(height: 66)
                    }
                }
            }
        }
        .padding(12)
        .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private func calendarCell(_ date: Date) -> some View {
        let dayShifts = shiftsForDate(date)
        let selected = Calendar.current.isDate(date, inSameDayAs: selectedDate)
        Button { selectedDate = date } label: {
            VStack(spacing: 3) {
                Text(date.formatted(.dateTime.day()))
                    .font(.subheadline.weight(selected ? .bold : .regular))
                if let first = dayShifts.first {
                    let markerColor: Color = dayShifts.contains(where: hasActualDifference) ? .orange : .blue
                    Circle().fill(selected ? .white : markerColor).frame(width: 5, height: 5)
                    Text(first.start.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 8, weight: .medium)).lineLimit(1)
                    if dayShifts.count > 1 { Text("+\(dayShifts.count - 1)").font(.system(size: 8)) }
                } else {
                    Spacer().frame(height: 14)
                }
            }
            .foregroundStyle(selected ? .white : dayColor(date))
            .frame(maxWidth: .infinity, minHeight: 64)
            .background(selected ? Color.blue : Color.clear, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(date.formatted(date: .numeric, time: .omitted)) \(dayShifts.count)件のシフト")
    }

    private var selectedDayCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(selectedDate.formatted(.dateTime.month().day().weekday(.wide)))
                .font(.headline)
            shiftRows(for: selectedDate)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var dayDetail: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(selectedDate.formatted(.dateTime.month().day().weekday(.wide))).font(.title2.bold())
            shiftRows(for: selectedDate)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var platformActions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("端末連携", systemImage: "calendar.badge.clock").font(.headline)
            Button {
                Task { await syncCalendar() }
            } label: {
                Label("今すぐ同期", systemImage: "arrow.triangle.2.circlepath.calendar")
                    .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            .disabled(isPlatformTaskRunning)
            Button {
                Task { await updateNotifications() }
            } label: {
                Label("端末通知を設定／更新", systemImage: "bell.badge")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.bordered)
            .disabled(isPlatformTaskRunning)
            if let calendarMessage {
                Text(calendarMessage).font(.caption).foregroundStyle(.secondary)
            }
            if let notificationMessage {
                Text(notificationMessage).font(.caption).foregroundStyle(.secondary)
            }
            Text("自動同期をONにすると、シフトと「バイト先」カレンダーを双方向に同期します。")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder
    private func shiftRows(for date: Date) -> some View {
        let dayShifts = shiftsForDate(date)
        if dayShifts.isEmpty {
            Text("シフトなし").foregroundStyle(.secondary)
        } else {
            ForEach(dayShifts) { shift in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(AppFormat.dateTime(shift.start)) – \(AppFormat.dateTime(shift.end))")
                            .font(.headline)
                        Text("\(shift.kind)・休憩 \(shift.breakMinutes)分\(shift.note.isEmpty ? "" : "・\(shift.note)")")
                            .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        if shift.actualStart != nil || shift.actualEnd != nil {
                            Text("実績 \(shift.actualStart.map(AppFormat.dateTime) ?? "未記録") – \(shift.actualEnd.map(AppFormat.dateTime) ?? "未記録")")
                                .font(.caption).foregroundStyle(.orange)
                            if hasActualDifference(shift) {
                                Label("予定と実績に差があります", systemImage: "exclamationmark.circle.fill")
                                    .font(.caption2).foregroundStyle(.orange)
                            }
                        }
                    }
                    Spacer()
                    Menu {
                        Button("編集", systemImage: "pencil") {
                            activeRoute = .editor(date, shift)
                        }
                        Button("翌週へコピー", systemImage: "doc.on.doc") { copyToNextWeek(shift) }
                        Button("削除", systemImage: "trash", role: .destructive) { deleteShift(shift) }
                    } label: {
                        Image(systemName: "ellipsis.circle.fill").font(.title2).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 5)
            }
        }
    }

    private var gridDates: [Date?] {
        let calendar = Calendar.current
        let dates: [Date]
        if calendarMode == "週" {
            let weekday = calendar.component(.weekday, from: selectedDate)
            guard let start = calendar.date(byAdding: .day, value: -(weekday - 1), to: calendar.startOfDay(for: selectedDate)) else { return [] }
            dates = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            return dates.map(Optional.some)
        }
        guard let interval = calendar.dateInterval(of: .month, for: selectedMonth),
              let dayRange = calendar.range(of: .day, in: .month, for: selectedMonth) else { return [] }
        let leading = calendar.component(.weekday, from: interval.start) - 1
        let monthDates = dayRange.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: interval.start) }
        return Array(repeating: nil, count: leading) + monthDates.map(Optional.some)
    }

    private func shiftsForDate(_ date: Date) -> [Shift] {
        shifts.filter { Calendar.current.isDate($0.date, inSameDayAs: date) }.sorted { $0.start < $1.start }
    }

    private func deleteShift(_ shift: Shift) {
        if shift.calendarEventIdentifier != nil || shift.calendarEventExternalIdentifier != nil {
            modelContext.insert(CalendarSyncTombstone(eventIdentifier: shift.calendarEventIdentifier,
                                                       externalIdentifier: shift.calendarEventExternalIdentifier))
        }
        modelContext.delete(shift)
        try? modelContext.save()
    }

    private func hasActualDifference(_ shift: Shift) -> Bool {
        (shift.actualStart.map { abs($0.timeIntervalSince(shift.start)) >= 60 } ?? false) ||
        (shift.actualEnd.map { abs($0.timeIntervalSince(shift.end)) >= 60 } ?? false)
    }

    private func dayColor(_ date: Date) -> Color {
        let weekday = Calendar.current.component(.weekday, from: date)
        if JapanHolidays.isHoliday(date) || weekday == 1 { return .red }
        if weekday == 7 { return .blue }
        return .primary
    }

    private func moveDate(_ amount: Int) {
        let component: Calendar.Component = calendarMode == "月" ? .month : (calendarMode == "週" ? .weekOfYear : .day)
        if calendarMode == "月" {
            selectedMonth = Calendar.current.date(byAdding: component, value: amount, to: selectedMonth) ?? selectedMonth
            selectedDate = Calendar.current.date(byAdding: component, value: amount, to: selectedDate) ?? selectedDate
        } else {
            selectedDate = Calendar.current.date(byAdding: component, value: amount, to: selectedDate) ?? selectedDate
            selectedMonth = Calendar.current.startOfMonth(for: selectedDate)
        }
    }

    @MainActor
    private func syncCalendar() async {
        guard settings?.calendarAutoSyncEnabled == true else {
            calendarMessage = "設定でカレンダーの自動同期をONにしてください。"
            return
        }
        isPlatformTaskRunning = true
        defer { isPlatformTaskRunning = false }
        do {
            let summary = try await CalendarSyncService.synchronize(shifts: shifts, tombstones: calendarTombstones,
                                                                    settings: settings, modelContext: modelContext)
            calendarMessage = summary.message
            settings?.calendarLastSyncedAt = .now
            try modelContext.save()
        } catch {
            calendarMessage = error.localizedDescription
        }
    }

    @MainActor
    private func updateNotifications() async {
        guard let settings else { notificationMessage = "設定を読み込めません。"; return }
        isPlatformTaskRunning = true
        defer { isPlatformTaskRunning = false }
        do {
            let count = try await LocalNotificationScheduler.scheduleShifts(shifts, settings: settings)
            notificationMessage = "\(count)件の端末通知を予約しました。"
        } catch {
            notificationMessage = error.localizedDescription
        }
    }

    private func copyToNextWeek(_ shift: Shift) {
        let calendar = Calendar.current
        guard let newDate = calendar.date(byAdding: .day, value: 7, to: shift.date),
              let newStart = calendar.date(byAdding: .day, value: 7, to: shift.start),
              let newEnd = calendar.date(byAdding: .day, value: 7, to: shift.end) else { return }
        modelContext.insert(Shift(date: newDate, start: newStart, end: newEnd,
                                  breakMinutes: shift.breakMinutes, kind: shift.kind,
                                  note: shift.note, source: "手入力"))
    }

    private func copySelectedWeek() {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDate)
        guard let start = calendar.date(byAdding: .day, value: -(weekday - 1), to: calendar.startOfDay(for: selectedDate)),
              let endExclusive = calendar.date(byAdding: .day, value: 7, to: start) else { return }
        let sourceShifts = shifts.filter { $0.date >= start && $0.date < endExclusive }
        for shift in sourceShifts {
            guard let newDate = calendar.date(byAdding: .day, value: 7, to: shift.date),
                  let newStart = calendar.date(byAdding: .day, value: 7, to: shift.start),
                  let newEnd = calendar.date(byAdding: .day, value: 7, to: shift.end) else { continue }
            let exists = shifts.contains {
                calendar.isDate($0.date, inSameDayAs: newDate) && abs($0.start.timeIntervalSince(newStart)) < 60 && abs($0.end.timeIntervalSince(newEnd)) < 60
            }
            if !exists {
                modelContext.insert(Shift(date: newDate, start: newStart, end: newEnd,
                                          breakMinutes: shift.breakMinutes, kind: shift.kind, note: shift.note))
            }
        }
        try? modelContext.save()
    }
}

private struct ShiftEditorView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let date: Date
    let shift: Shift?
    let templates: [ShiftTemplate]
    let settings: PaySettings?

    @State private var start: Date
    @State private var end: Date
    @State private var breakMinutes: Int
    @State private var kind: String
    @State private var note: String
    @State private var actualStart: Date?
    @State private var actualEnd: Date?

    init(date: Date, shift: Shift?, templates: [ShiftTemplate], settings: PaySettings?) {
        self.date = date
        self.shift = shift
        self.templates = templates
        self.settings = settings
        let weekday = Calendar.current.component(.weekday, from: date)
        let template = templates.first { $0.weekday == weekday }
        let defaultStart = dateAtMinute(template?.startMinute ?? Calendar.current.component(.hour, from: .now) * 60 + Calendar.current.component(.minute, from: .now), on: date)
        let defaultEnd: Date
        if let template {
            defaultEnd = dateAtMinute(template.endMinute, on: date)
        } else {
            defaultEnd = Calendar.current.date(byAdding: .hour, value: 1, to: defaultStart) ?? defaultStart
        }
        _start = State(initialValue: shift?.start ?? defaultStart)
        _end = State(initialValue: shift?.end ?? defaultEnd)
        _breakMinutes = State(initialValue: shift?.breakMinutes ?? defaultBreakMinutes(for: defaultStart, end: defaultEnd, settings: settings))
        _kind = State(initialValue: shift?.kind ?? "通常")
        _note = State(initialValue: shift?.note ?? "")
        _actualStart = State(initialValue: shift?.actualStart)
        _actualEnd = State(initialValue: shift?.actualEnd)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("予定") {
                    DatePicker("開始", selection: $start, displayedComponents: .hourAndMinute)
                    DatePicker("終了", selection: $end, displayedComponents: .hourAndMinute)
                    HStack {
                        Text("休憩")
                        Spacer()
                        TextField("分", value: $breakMinutes, format: .number)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 100)
                        Text("分").foregroundStyle(.secondary)
                    }
                    Picker("種別", selection: $kind) {
                        Text("通常").tag("通常")
                        Text("研修").tag("研修")
                        Text("その他").tag("その他")
                    }
                    TextField("メモ", text: $note, axis: .vertical).lineLimit(2...4)
                }
                Section("実績（任意）") {
                    Toggle("実際の出勤時刻", isOn: Binding(get: { actualStart != nil }, set: { actualStart = $0 ? (actualStart ?? start) : nil }))
                    if actualStart != nil { DatePicker("出勤", selection: Binding(get: { actualStart ?? start }, set: { actualStart = $0 }), displayedComponents: .hourAndMinute) }
                    Toggle("実際の退勤時刻", isOn: Binding(get: { actualEnd != nil }, set: { actualEnd = $0 ? (actualEnd ?? end) : nil }))
                    if actualEnd != nil { DatePicker("退勤", selection: Binding(get: { actualEnd ?? end }, set: { actualEnd = $0 }), displayedComponents: .hourAndMinute) }
                }
                if let shift {
                    Section {
                        Button("シフトを削除", role: .destructive) {
                            if shift.calendarEventIdentifier != nil || shift.calendarEventExternalIdentifier != nil {
                                modelContext.insert(CalendarSyncTombstone(eventIdentifier: shift.calendarEventIdentifier,
                                                                           externalIdentifier: shift.calendarEventExternalIdentifier))
                            }
                            modelContext.delete(shift)
                            try? modelContext.save()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(shift == nil ? "シフト追加" : "シフト編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.fontWeight(.semibold) }
            }
        }
    }

    private func save() {
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let normalizedStart = combine(day: day, time: start)
        var normalizedEnd = combine(day: day, time: end)
        if normalizedEnd <= normalizedStart { normalizedEnd = calendar.date(byAdding: .day, value: 1, to: normalizedEnd) ?? normalizedEnd }
        if let shift {
            shift.date = day
            shift.start = normalizedStart
            shift.end = normalizedEnd
            shift.breakMinutes = max(0, breakMinutes)
            shift.kind = kind
            shift.note = note
            shift.modifiedAt = .now
            shift.actualStart = actualStart.map { combine(day: day, time: $0) }
            shift.actualEnd = actualEnd.map { combine(day: day, time: $0) }
        } else {
            let newShift = Shift(date: day, start: normalizedStart, end: normalizedEnd,
                                 breakMinutes: max(0, breakMinutes), kind: kind, note: note)
            newShift.actualStart = actualStart.map { combine(day: day, time: $0) }
            newShift.actualEnd = actualEnd.map { combine(day: day, time: $0) }
            modelContext.insert(newShift)
        }
        try? modelContext.save()
        dismiss()
    }

    private func combine(day: Date, time: Date) -> Date {
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        return Calendar.current.date(bySettingHour: components.hour ?? 0, minute: components.minute ?? 0, second: 0, of: day) ?? day
    }
}

private struct BulkShiftRegistrationView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let templates: [ShiftTemplate]
    let existingShifts: [Shift]
    let settings: PaySettings?
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var selectedTemplateIDs: Set<UUID> = []
    @State private var resultMessage: String?
    @State private var didRegister = false

    init(month: Date, templates: [ShiftTemplate], existingShifts: [Shift], settings: PaySettings?) {
        self.templates = templates
        self.existingShifts = existingShifts
        self.settings = settings
        let interval = Calendar.current.dateInterval(of: .month, for: month)
        _startDate = State(initialValue: interval?.start ?? month)
        _endDate = State(initialValue: Calendar.current.date(byAdding: .day, value: -1, to: interval?.end ?? month) ?? month)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("登録する期間") {
                    DatePicker("開始日", selection: $startDate, displayedComponents: .date)
                    DatePicker("終了日", selection: $endDate, displayedComponents: .date)
                }
                Section("使うテンプレート") {
                    ForEach(templates.sorted { $0.weekday < $1.weekday }) { template in
                        Button {
                            if selectedTemplateIDs.contains(template.id) { selectedTemplateIDs.remove(template.id) }
                            else { selectedTemplateIDs.insert(template.id) }
                        } label: {
                            HStack {
                                Image(systemName: selectedTemplateIDs.contains(template.id) ? "checkmark.circle.fill" : "circle")
                                Text(template.title)
                                Spacer()
                                Text("\(timeString(template.startMinute))–\(timeString(template.endMinute))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let resultMessage { Text(resultMessage).foregroundStyle(.secondary) }
                Text("同じ日・同じ時刻のシフトは重複登録しません。休憩は設定ルールから初期入力します。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .navigationTitle("テンプレート一括登録")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if selectedTemplateIDs.isEmpty { selectedTemplateIDs = Set(templates.map(\.id)) } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(didRegister ? "完了" : "登録") {
                        if didRegister { dismiss() } else { register() }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func register() {
        let calendar = Calendar.current
        var cursor = calendar.startOfDay(for: startDate)
        let lastDay = calendar.startOfDay(for: endDate)
        guard cursor <= lastDay else { resultMessage = "終了日は開始日以降にしてください。"; return }
        let chosen = templates.filter { selectedTemplateIDs.contains($0.id) }
        var occupied = existingShifts.map { ($0.date, $0.start, $0.end) }
        var added = 0
        while cursor <= lastDay {
            let weekday = calendar.component(.weekday, from: cursor)
            for template in chosen where template.weekday == weekday {
                let start = dateAtMinute(template.startMinute, on: cursor)
                var end = dateAtMinute(template.endMinute, on: cursor)
                if end <= start { end = calendar.date(byAdding: .day, value: 1, to: end) ?? end }
                let duplicate = occupied.contains {
                    calendar.isDate($0.0, inSameDayAs: cursor) && abs($0.1.timeIntervalSince(start)) < 60 && abs($0.2.timeIntervalSince(end)) < 60
                }
                guard !duplicate else { continue }
                let shift = Shift(date: cursor, start: start, end: end,
                                  breakMinutes: defaultBreakMinutes(for: start, end: end, settings: settings))
                modelContext.insert(shift)
                occupied.append((cursor, start, end))
                added += 1
            }
            cursor = calendar.date(byAdding: .day, value: 1, to: cursor) ?? lastDay.addingTimeInterval(1)
        }
        try? modelContext.save()
        resultMessage = "\(added)件登録しました。重複分はスキップしました。"
        didRegister = true
    }
}

private struct TemplateManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \ShiftTemplate.weekday) private var templates: [ShiftTemplate]
    @State private var showingEditor = false
    @State private var editingTemplate: ShiftTemplate?

    var body: some View {
        NavigationStack {
            List {
                ForEach(templates) { template in
                    Button {
                        editingTemplate = template
                        showingEditor = true
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(template.title).font(.headline)
                                Text("\(timeString(template.startMinute))–\(timeString(template.endMinute))")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("削除", systemImage: "trash", role: .destructive) { modelContext.delete(template) }
                    }
                }
            }
            .navigationTitle("シフトテンプレート")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { editingTemplate = nil; showingEditor = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showingEditor) {
                ShiftTemplateEditor(template: editingTemplate)
            }
        }
    }
}

private struct ShiftTemplateEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let template: ShiftTemplate?
    @State private var title: String
    @State private var weekday: Int
    @State private var start: Date
    @State private var end: Date

    init(template: ShiftTemplate?) {
        self.template = template
        _title = State(initialValue: template?.title ?? "")
        _weekday = State(initialValue: template?.weekday ?? 2)
        _start = State(initialValue: dateAtMinute(template?.startMinute ?? 9 * 60, on: .now))
        _end = State(initialValue: dateAtMinute(template?.endMinute ?? 17 * 60, on: .now))
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("テンプレート名", text: $title)
                Picker("曜日", selection: $weekday) {
                    ForEach(1...7, id: \.self) { day in
                        Text(["日", "月", "火", "水", "木", "金", "土"][day - 1]).tag(day)
                    }
                }
                DatePicker("開始", selection: $start, displayedComponents: .hourAndMinute)
                DatePicker("終了", selection: $end, displayedComponents: .hourAndMinute)
            }
            .navigationTitle(template == nil ? "テンプレート追加" : "テンプレート編集")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty) }
            }
        }
    }

    private func save() {
        let calendar = Calendar.current
        let startParts = calendar.dateComponents([.hour, .minute], from: start)
        let endParts = calendar.dateComponents([.hour, .minute], from: end)
        let startMinute = (startParts.hour ?? 0) * 60 + (startParts.minute ?? 0)
        let endMinute = (endParts.hour ?? 0) * 60 + (endParts.minute ?? 0)
        if let template {
            template.title = title
            template.weekday = weekday
            template.startMinute = startMinute
            template.endMinute = endMinute
        } else {
            modelContext.insert(ShiftTemplate(title: title, weekday: weekday, startMinute: startMinute, endMinute: endMinute))
        }
        try? modelContext.save()
        dismiss()
    }
}

private struct PayrollView: View {
    @Query(sort: \Shift.date) private var shifts: [Shift]
    @Query private var paySettings: [PaySettings]
    @State private var month = Calendar.current.startOfMonth(for: .now)
    @State private var csvURL: URL?
    @State private var exportError: String?

    private var settings: PaySettings? { paySettings.first }
    private var summary: MonthlyPaySummary? {
        guard let settings else { return nil }
        return PayCalculator.summary(month: month, shifts: shifts, settings: settings)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button { changeMonth(-1) } label: { Image(systemName: "chevron.left").frame(width: 48, height: 48) }.buttonStyle(.bordered)
                    Spacer()
                    Text("\(month.formatted(.dateTime.year().month()))締め").font(.title2.bold())
                    Spacer()
                    Button { changeMonth(1) } label: { Image(systemName: "chevron.right").frame(width: 48, height: 48) }.buttonStyle(.bordered)
                }

                if let summary {
                    summaryCards(summary)
                    payDateCard
                    goalCard
                    futureShiftEstimate(summary)
                    trendChart
                    VStack(alignment: .leading, spacing: 10) {
                        Text("日別内訳").font(.headline)
                        if summary.lines.isEmpty {
                            ContentUnavailableView("シフトはありません", systemImage: "calendar", description: Text("シフトを登録すると給与見込みを計算します。"))
                                .frame(height: 180)
                        } else {
                            ForEach(summary.lines.sorted { $0.date > $1.date }) { line in
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack {
                                        Text(line.date.formatted(.dateTime.month().day().weekday(.abbreviated))).font(.headline)
                                        Spacer()
                                        Text(AppFormat.yen(line.total)).font(.headline.monospacedDigit())
                                    }
                                    Text("\(AppFormat.dateTime(line.start))–\(AppFormat.dateTime(line.end))　\(AppFormat.duration(line.workMinutes))")
                                        .font(.caption).foregroundStyle(.secondary)
                                    HStack {
                                        Text("基本 \(AppFormat.yen(line.basePay))")
                                        if line.overtimePremium > 0 { Text("時間外 +\(AppFormat.yen(line.overtimePremium))") }
                                        if line.lateNightPremium > 0 { Text("深夜 +\(AppFormat.yen(line.lateNightPremium))") }
                                        if line.transport > 0 { Text("交通費 +\(AppFormat.yen(line.transport))") }
                                    }
                                    .font(.caption2).foregroundStyle(.secondary)
                                }
                                .padding(14)
                                .background(.background, in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                    }
                    Text("これは見込み計算です。実際の給与明細との一致を保証するものではありません。税・社会保険は含みません。")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.top, 4)
                } else {
                    ContentUnavailableView("給与設定が未完了です", systemImage: "yensign.circle",
                                            description: Text("時給・休憩・締め日・給料日・交通費・割増設定を完了すると表示します。"))
                        .frame(height: 300)
                }
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let csvURL {
                    ShareLink(item: csvURL) { Label("共有", systemImage: "square.and.arrow.up") }
                } else if summary != nil {
                    Button { exportCSV() } label: { Label("CSV", systemImage: "tablecells") }
                }
            }
        }
        .alert("CSVを書き出せません", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("閉じる", role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? "")
        }
    }

    private func summaryCards(_ summary: MonthlyPaySummary) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            metric("出勤日数", "\(summary.days)日", icon: "calendar")
            metric("勤務時間", AppFormat.duration(summary.workMinutes), icon: "clock")
            metric("基本給", AppFormat.yen(summary.basePay), icon: "yensign.circle")
            metric("割増", AppFormat.yen(summary.overtimePremium + summary.lateNightPremium), icon: "plus.circle")
            metric("交通費", AppFormat.yen(summary.transport), icon: "bus")
            metric("合計見込み", AppFormat.yen(summary.total), icon: "sum", prominent: true)
        }
    }

    private func metric(_ title: String, _ value: String, icon: String, prominent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: icon).font(.caption).foregroundStyle(.secondary)
            Text(value).font(prominent ? .title3.bold() : .headline).minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
        .padding(14)
        .background(prominent ? Color.blue.opacity(0.1) : Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private var payDateCard: some View {
        Group {
            if let payday = settings?.payday {
                let days = daysUntilPayday(day: payday)
                Label(days == 0 ? "給料日です" : "給料日まであと\(days)日", systemImage: "banknote")
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(.background, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    @ViewBuilder
    private var goalCard: some View {
        if let goal = settings?.monthlyGoal, goal > 0, let summary {
            VStack(alignment: .leading, spacing: 8) {
                HStack { Text("月の目標").font(.headline); Spacer(); Text("\(AppFormat.yen(summary.total)) / \(AppFormat.yen(goal))") }
                ProgressView(value: min(1, Double(summary.total) / Double(goal)))
                Text(summary.total >= goal ? "目標達成" : "あと\(AppFormat.yen(goal - summary.total))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16).background(.background, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var trendChart: some View {
        let summaries = (0..<6).compactMap { offset -> MonthlyPaySummary? in
            guard let settings, let date = Calendar.current.date(byAdding: .month, value: offset - 5, to: month) else { return nil }
            return PayCalculator.summary(month: date, shifts: shifts, settings: settings)
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text("直近6か月の推移").font(.headline)
            Chart(summaries, id: \.month) { item in
                BarMark(x: .value("月", item.month, unit: .month), y: .value("給与", item.total))
                    .foregroundStyle(.blue.gradient)
            }
            .frame(height: 180)
            .chartYAxis { AxisMarks(position: .leading) }
        }
        .padding(16)
        .background(.background, in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder
    private func futureShiftEstimate(_ summary: MonthlyPaySummary) -> some View {
        let today = Calendar.current.startOfDay(for: .now)
        let futureCount = summary.lines.filter { line in
            line.date > today && (shifts.first(where: { $0.id == line.id })?.actualStart == nil)
        }.count
        if futureCount > 0 {
            Label("この締め期間はあと\(futureCount)回の予定を含め、\(AppFormat.yen(summary.total))の見込みです。",
                  systemImage: "calendar.badge.clock")
                .font(.subheadline.weight(.medium))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(.background, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func daysUntilPayday(day: Int) -> Int {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let components = calendar.dateComponents([.year, .month], from: today)
        func paydayDate(year: Int?, month: Int?) -> Date {
            let base = calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? today
            let lastDay = calendar.range(of: .day, in: .month, for: base)?.count ?? 28
            return calendar.date(from: DateComponents(year: year, month: month, day: min(day, lastDay))) ?? today
        }
        var candidate = paydayDate(year: components.year, month: components.month)
        if candidate < today {
            let nextMonth = calendar.date(byAdding: .month, value: 1, to: today) ?? today
            let nextComponents = calendar.dateComponents([.year, .month], from: nextMonth)
            candidate = paydayDate(year: nextComponents.year, month: nextComponents.month)
        }
        return calendar.dateComponents([.day], from: today, to: candidate).day ?? 0
    }

    private func changeMonth(_ amount: Int) {
        month = Calendar.current.date(byAdding: .month, value: amount, to: month) ?? month
        csvURL = nil
    }

    private func exportCSV() {
        guard let summary else { return }
        do {
            csvURL = try CSVExporter.create(month: month, summary: summary)
        } catch {
            exportError = error.localizedDescription
        }
    }
}

private extension Calendar {
    func startOfMonth(for date: Date) -> Date {
        dateInterval(of: .month, for: date)?.start ?? startOfDay(for: date)
    }
}

private func timeString(_ minute: Int) -> String {
    String(format: "%02d:%02d", minute / 60, minute % 60)
}
