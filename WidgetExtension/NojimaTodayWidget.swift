import WidgetKit
import SwiftUI

private struct NojimaWidgetEntry: TimelineEntry {
    let date: Date
    let todayTitle: String
    let todayShift: String
    let monthPay: String
}

private struct NojimaWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> NojimaWidgetEntry {
        NojimaWidgetEntry(date: .now, todayTitle: "今日のシフト", todayShift: "15:00–20:30", monthPay: "設定未完了")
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
        let todayShifts = (defaults?.array(forKey: "upcomingShifts") as? [[String: String]] ?? [])
            .filter { $0["date"] == todayKey }
        let pay = defaults?.dictionary(forKey: "payByMonth") as? [String: String]
        return NojimaWidgetEntry(
            date: .now,
            todayTitle: todayShifts.isEmpty ? "今日のシフトなし" : "今日のシフト",
            todayShift: todayShifts.compactMap { $0["time"] }.joined(separator: "／").isEmpty
                ? "シフト未登録"
                : todayShifts.compactMap { $0["time"] }.joined(separator: "／"),
            monthPay: pay?[monthFormatter.string(from: .now)] ?? "設定未完了"
        )
    }
}

private struct NojimaTodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NojimaWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "calendar").foregroundStyle(.blue)
                Text(entry.todayTitle).font(.caption.weight(.semibold)).lineLimit(1)
            }
            Text(entry.todayShift)
                .font(family == .systemSmall ? .headline : .title3.bold())
                .minimumScaleFactor(0.7).lineLimit(1)
            Spacer(minLength: 2)
            Text("今月の給与見込み").font(.caption2).foregroundStyle(.secondary)
            Text(entry.monthPay).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding()
        .containerBackground(.background, for: .widget)
    }
}

struct NojimaTodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NojimaTodayWidget", provider: NojimaWidgetProvider()) { entry in
            NojimaTodayWidgetView(entry: entry)
        }
        .configurationDisplayName("今日のバイト")
        .description("今日のシフトと今月の給与見込みを表示します。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct NojimaWidgetBundle: WidgetBundle {
    var body: some Widget { NojimaTodayWidget() }
}
