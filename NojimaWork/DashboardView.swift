import SwiftUI
import SwiftData
import UIKit

struct DashboardView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Shift.date) private var shifts: [Shift]
    @Query(sort: \CustomerMemo.createdAt, order: .reverse) private var customerMemos: [CustomerMemo]
    @Query private var paySettings: [PaySettings]

    let openSettings: () -> Void
    let openPayroll: () -> Void
    let openShiftCalendar: () -> Void
    let openDailyReport: () -> Void
    let openDailyReportTemplate: () -> Void

    private var settings: PaySettings? { paySettings.first }
    private var todayShifts: [Shift] {
        shifts.filter { Calendar.current.isDateInToday($0.date) }.sorted { $0.start < $1.start }
    }
    private var todayCustomers: [CustomerMemo] {
        customerMemos.filter {
            Calendar.current.isDateInToday($0.createdAt) && $0.archivedAt == nil && $0.status != "完了"
        }
    }
    private var currentMonthSummary: MonthlyPaySummary? {
        guard let settings else { return nil }
        return PayCalculator.summary(month: .now, shifts: shifts, settings: settings)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                Group {
                    if geometry.size.width >= 850 {
                        VStack(alignment: .leading, spacing: 16) {
                            dashboardHeader
                            HStack(alignment: .top, spacing: 18) {
                                VStack(alignment: .leading, spacing: 16) {
                                    scheduleContent
                                }
                                .frame(maxWidth: .infinity, alignment: .topLeading)

                                VStack(spacing: 16) {
                                    customerCard
                                    payrollCard
                                    settingsButton
                                }
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            dashboardHeader
                            scheduleContent
                            customerCard
                            payrollCard
                            settingsButton
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: 1200)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("今日")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: openSettings) { Image(systemName: "gearshape.fill") }
                    .accessibilityLabel("設定")
            }
        }
    }

    private var dashboardHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(Date.now.formatted(.dateTime.year().month().day().weekday(.wide)))
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            Text("今日の予定").font(.largeTitle.bold())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var scheduleContent: some View {
        if let shift = todayShifts.first {
            shiftCard(shift)
            departureCard(for: shift)
            checklistCard(shift, openDailyReport: openDailyReport,
                          openDailyReportTemplate: openDailyReportTemplate)
        } else {
            card {
                Label("今日のシフト", systemImage: "calendar")
                    .font(.headline)
                Text("今日はシフトが登録されていません")
                    .foregroundStyle(.secondary)
                Text("シフトタブから追加、またはテンプレートでまとめて登録できます。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("シフトを開く", action: openShiftCalendar)
                    .buttonStyle(.borderedProminent).frame(minHeight: 48)
                Button("日報テンプレートを設定", systemImage: "doc.text.below.ecg", action: openDailyReportTemplate)
                    .buttonStyle(.bordered).frame(minHeight: 48)
            }
        }
    }

    private var settingsButton: some View {
        Button(action: openSettings) {
            Label("給与・勤務設定", systemImage: "gearshape")
                .frame(maxWidth: .infinity, minHeight: 50)
        }
        .buttonStyle(.bordered)
    }

    private func shiftCard(_ shift: Shift) -> some View {
        card {
            HStack {
                Label("今日のシフト", systemImage: "calendar.badge.clock").font(.headline)
                Spacer()
                Text(shift.kind).font(.caption.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Color.blue.opacity(0.12), in: Capsule())
            }
            Text("\(AppFormat.dateTime(shift.start)) – \(AppFormat.dateTime(shift.end))")
                .font(.largeTitle.bold().monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            HStack(spacing: 6) {
                Image(systemName: "clock.badge.checkmark")
                Text("到着目標　\(shift.start.addingTimeInterval(-15 * 60).formatted(date: .omitted, time: .shortened))（開始15分前）")
            }
            .font(.subheadline).foregroundStyle(.secondary)
            if shift.breakMinutes > 0 {
                Text("休憩 \(shift.breakMinutes)分　\(shift.note)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func departureCard(for shift: Shift) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            let holiday = JapanHolidays.isHoliday(timeline.date) || Calendar.current.isDateInWeekend(timeline.date)
            let departure = departureTime(for: shift, holiday: holiday, now: timeline.date)
            card {
                Label("出発目安", systemImage: "bus.fill").font(.headline)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(departure.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 34, weight: .bold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(holiday ? "自宅発・約30分" : "学校発・約80分")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if departure > timeline.date {
                    Text("出発まであと \(countdown(departure.timeIntervalSince(timeline.date)))")
                        .font(.title3.weight(.semibold)).foregroundStyle(.blue)
                } else {
                    Text("出発目安時刻を過ぎています")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                }
                Text(holiday ? "休日・祝日の通勤目安" : "平日は昼食後の13:05出発を目安にします")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func checklistCard(_ shift: Shift, openDailyReport: @escaping () -> Void,
                               openDailyReportTemplate: @escaping () -> Void) -> some View {
        card {
            Label("勤務チェック", systemImage: "checklist").font(.headline)
            Button {
                shift.bagCheckedAt = shift.bagCheckedAt == nil ? .now : nil
                try? modelContext.save()
            } label: {
                Label(shift.bagCheckedAt == nil ? "手荷物チェック" : "手荷物チェック済み \(AppFormat.dateTime(shift.bagCheckedAt!))",
                      systemImage: shift.bagCheckedAt == nil ? "circle" : "checkmark.circle.fill")
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            }
            .buttonStyle(.bordered)

            Button(action: openDailyReport) {
                Label("退勤時に日報を書く", systemImage: "doc.text")
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            }
            .buttonStyle(.borderedProminent)
            Button("日報テンプレートを設定", systemImage: "doc.text.below.ecg", action: openDailyReportTemplate)
                .buttonStyle(.bordered)
            if let writtenAt = shift.reportWrittenAt {
                Label("日報記入済み \(AppFormat.dateTime(writtenAt))", systemImage: "checkmark.circle.fill")
                    .font(.subheadline).foregroundStyle(.green)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
        }
    }

    private var customerCard: some View {
        card {
            HStack {
                Label("今日のお客様メモ", systemImage: "person.crop.circle").font(.headline)
                Spacer()
                Text("\(todayCustomers.count)件").font(.subheadline).foregroundStyle(.secondary)
            }
            if todayCustomers.isEmpty {
                Text("未完了のメモはありません")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(todayCustomers.prefix(4)) { memo in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(memo.name.isEmpty ? "名前なし" : memo.name).font(.subheadline.weight(.semibold))
                            Text(memo.status).font(.caption).foregroundStyle(.blue)
                        }
                        if !memo.nextAction.isEmpty {
                            Text(memo.nextAction).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        } else if !memo.content.isEmpty {
                            Text(memo.content).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var payrollCard: some View {
        Button(action: openPayroll) {
            card {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("今月の給与見込み", systemImage: "yensign.circle").font(.headline)
                        if let currentMonthSummary {
                            Text(AppFormat.yen(currentMonthSummary.total)).font(.title2.bold()).foregroundStyle(.primary)
                            Text("\(currentMonthSummary.days)日出勤・\(AppFormat.duration(currentMonthSummary.workMinutes))")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            Text("設定を完了すると表示します").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "arrow.right").foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18)
            .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func departureTime(for shift: Shift, holiday: Bool, now: Date) -> Date {
        if holiday { return shift.start.addingTimeInterval(-45 * 60) }
        let day = Calendar.current.startOfDay(for: now)
        return Calendar.current.date(bySettingHour: 13, minute: 5, second: 0, of: day) ?? shift.start.addingTimeInterval(-80 * 60)
    }

    private func countdown(_ interval: TimeInterval) -> String {
        let minutes = max(0, Int(interval / 60))
        return "\(minutes / 60)時間\(String(format: "%02d", minutes % 60))分"
    }
}
