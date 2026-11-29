import WidgetKit
import SwiftUI

private struct WidgetShift: Identifiable {
    let date: String
    let dateLabel: String
    let start: TimeInterval
    let time: String

    var id: String { "\(date)-\(time)" }
}

private struct WidgetMonthPay: Identifiable {
    let key: String
    let label: String
    let value: String

    var id: String { key }
}

private struct NojimaWidgetEntry: TimelineEntry {
    let date: Date
    let todayShifts: [WidgetShift]
    let upcomingShifts: [WidgetShift]
    let monthPay: String
    let monthPays: [WidgetMonthPay]
}

private struct NojimaWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> NojimaWidgetEntry {
        NojimaWidgetEntry(
            date: .now,
            todayShifts: [WidgetShift(date: "2026-11-29", dateLabel: "11月29日(日)", start: Date.now.timeIntervalSince1970, time: "15:00–20:30")],
            upcomingShifts: [WidgetShift(date: "2026-12-02", dateLabel: "12月2日(水)", start: Date.now.addingTimeInterval(86_400).timeIntervalSince1970, time: "15:00–20:30")],
            monthPay: "設定未完了",
            monthPays: []
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (NojimaWidgetEntry) -> Void) {
        completion(readEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NojimaWidgetEntry>) -> Void) {
        let entry = readEntry()
        completion(Timeline(entries: [entry], policy: .after(Date.now.addingTimeInterval(30 * 60))))
    }

    private func readEntry() -> NojimaWidgetEntry {
        let appGroup = Bundle.main.object(forInfoDictionaryKey: "APP_GROUP_IDENTIFIER") as? String ?? "group.jp.personal.nojimawork"
        let defaults = UserDefaults(suiteName: appGroup)
        let dayFormatter = DateFormatter()
        dayFormatter.locale = Locale(identifier: "en_US_POSIX")
        dayFormatter.calendar = Calendar(identifier: .gregorian)
        dayFormatter.dateFormat = "yyyy-MM-dd"
        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "en_US_POSIX")
        monthFormatter.calendar = Calendar(identifier: .gregorian)
        monthFormatter.dateFormat = "yyyy-MM"
        let todayKey = dayFormatter.string(from: .now)
        let allShifts = (defaults?.array(forKey: "upcomingShifts") as? [[String: String]] ?? []).compactMap { item -> WidgetShift? in
            guard let date = item["date"], let time = item["time"],
                  let startText = item["start"], let start = Double(startText) else { return nil }
            return WidgetShift(date: date, dateLabel: item["dateLabel"] ?? date, start: start, time: time)
        }
        let todayShifts = allShifts.filter { $0.date == todayKey }
        let upcomingShifts = Array(allShifts.filter { $0.start > Date.now.timeIntervalSince1970 }.prefix(5))
        let pay = defaults?.dictionary(forKey: "payByMonth") as? [String: String]
        let monthPays = (0..<6).compactMap { offset -> WidgetMonthPay? in
            guard let month = Calendar.current.date(byAdding: .month, value: offset, to: .now),
                  let value = pay?[monthFormatter.string(from: month)] else { return nil }
            return WidgetMonthPay(key: monthFormatter.string(from: month),
                                  label: month.formatted(.dateTime.year().month()), value: value)
        }
        return NojimaWidgetEntry(
            date: .now,
            todayShifts: todayShifts,
            upcomingShifts: upcomingShifts,
            monthPay: pay?[monthFormatter.string(from: .now)] ?? "設定未完了",
            monthPays: monthPays
        )
    }
}

private struct NojimaTodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NojimaWidgetEntry

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                todaySmall
            case .systemMedium:
                todayMedium
            default:
                todayLarge
            }
        }
        .containerBackground(.background, for: .widget)
    }

    private var todaySmall: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("今日のシフト", systemImage: "calendar")
                .font(.caption.weight(.semibold)).foregroundStyle(.blue).lineLimit(1)
            if entry.todayShifts.isEmpty {
                Text("シフトなし").font(.title3.bold())
                if let next = entry.upcomingShifts.first {
                    Text("次回 \(next.dateLabel)").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                ForEach(entry.todayShifts.prefix(2)) { shift in
                    Text(shift.time).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                }
                if entry.todayShifts.count > 2 {
                    Text("ほか \(entry.todayShifts.count - 2)件").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14)
    }

    private var todayMedium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Label("今日のシフト", systemImage: "calendar")
                    .font(.caption.weight(.semibold)).foregroundStyle(.blue).lineLimit(1)
                if entry.todayShifts.isEmpty {
                    Text("シフトなし").font(.title3.bold())
                    if let next = entry.upcomingShifts.first {
                        Text("次回 \(next.dateLabel)").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(entry.todayShifts.prefix(2)) { shift in
                        Text(shift.time).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            Rectangle().fill(.quaternary).frame(width: 1).padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 8) {
                Label("今月の給与見込み", systemImage: "yensign.circle")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                Text(entry.monthPay)
                    .font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(16)
    }

    private var todayLarge: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("今日のシフト", systemImage: "calendar")
                .font(.headline).foregroundStyle(.blue)
            if entry.todayShifts.isEmpty {
                Text("今日はシフトなし").font(.title3.bold())
            } else {
                ForEach(entry.todayShifts) { shift in
                    HStack {
                        Text(shift.time).font(.title3.bold().monospacedDigit())
                        Spacer()
                        Text(shift.dateLabel).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if !entry.upcomingShifts.isEmpty {
                Divider()
                Text("次回のシフト").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(entry.upcomingShifts.prefix(3)) { shift in
                    HStack {
                        Text(shift.dateLabel).font(.subheadline)
                        Spacer()
                        Text(shift.time).font(.subheadline.monospacedDigit())
                    }
                }
            }
            Divider()
            paySummary
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(18)
    }

    private var paySummary: some View {
        HStack {
            Label("今月の給与見込み", systemImage: "yensign.circle")
                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Spacer()
            Text(entry.monthPay).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

struct NojimaTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NojimaTodayWidget", provider: NojimaWidgetProvider()) { entry in
            NojimaTodayWidgetView(entry: entry)
        }
        .configurationDisplayName("今日のバイト")
        .description("今日のシフトと給与見込みを表示します。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

private struct NojimaNextShiftWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NojimaWidgetEntry

    private var nextShift: WidgetShift? { entry.upcomingShifts.first }

    var body: some View {
        Group {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 8) {
                    Label("次回のシフト", systemImage: "calendar.badge.clock")
                        .font(.caption.weight(.semibold)).foregroundStyle(.blue).lineLimit(1)
                    if let nextShift {
                        Text(nextShift.dateLabel).font(.headline)
                        Text(nextShift.time).font(.subheadline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                    } else {
                        Text("予定なし").font(.title3.bold())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(14)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Label("次回のシフト", systemImage: "calendar.badge.clock")
                        .font(.headline).foregroundStyle(.blue)
                    if entry.upcomingShifts.isEmpty {
                        Text("シフト予定はありません").foregroundStyle(.secondary)
                    } else {
                        ForEach(entry.upcomingShifts.prefix(family == .systemMedium ? 2 : 5)) { shift in
                            HStack {
                                Text(shift.dateLabel).font(.subheadline)
                                Spacer()
                                Text(shift.time).font(.subheadline.monospacedDigit())
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(16)
            }
        }
        .containerBackground(.background, for: .widget)
    }
}

struct NojimaNextShiftWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NojimaNextShiftWidget", provider: NojimaWidgetProvider()) { entry in
            NojimaNextShiftWidgetView(entry: entry)
        }
        .configurationDisplayName("次回のシフト")
        .description("次に予定されているシフトを表示します。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

private struct NojimaPayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NojimaWidgetEntry

    var body: some View {
        Group {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 8) {
                    Label("今月の見込み", systemImage: "yensign.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(.blue).lineLimit(1)
                    Text(entry.monthPay)
                        .font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                    Text("給与設定に基づく概算").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(14)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Label("給与見込み", systemImage: "yensign.circle.fill")
                        .font(.headline).foregroundStyle(.blue)
                    HStack(alignment: .firstTextBaseline) {
                        Text("今月").font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Text(entry.monthPay).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.65)
                    }
                    if !entry.monthPays.isEmpty {
                        Divider()
                        ForEach(entry.monthPays.dropFirst().prefix(family == .systemMedium ? 1 : 4)) { month in
                            HStack {
                                Text(month.label).font(.subheadline)
                                Spacer()
                                Text(month.value).font(.subheadline.monospacedDigit())
                            }
                        }
                    }
                    Text("給与設定に基づく概算です").font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(16)
            }
        }
        .containerBackground(.background, for: .widget)
    }
}

struct NojimaPayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NojimaPayWidget", provider: NojimaWidgetProvider()) { entry in
            NojimaPayWidgetView(entry: entry)
        }
        .configurationDisplayName("給与見込み")
        .description("今月と翌月以降の給与見込みを表示します。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
    }
}

@main
struct NojimaWidgetBundle: WidgetBundle {
    var body: some Widget {
        NojimaTodayWidget()
        NojimaNextShiftWidget()
        NojimaPayWidget()
    }
}
