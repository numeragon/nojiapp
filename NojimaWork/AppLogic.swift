import Foundation
import SwiftUI

struct PayLine: Identifiable {
    let id: UUID
    let date: Date
    let workMinutes: Int
    let basePay: Int
    let overtimePremium: Int
    let lateNightPremium: Int
    let transport: Int
    let start: Date
    let end: Date

    var total: Int { basePay + overtimePremium + lateNightPremium + transport }
}

struct MonthlyPaySummary {
    let month: Date
    let lines: [PayLine]

    var days: Int { Set(lines.map { Calendar.current.startOfDay(for: $0.date) }).count }
    var workMinutes: Int { lines.reduce(0) { $0 + $1.workMinutes } }
    var basePay: Int { lines.reduce(0) { $0 + $1.basePay } }
    var overtimePremium: Int { lines.reduce(0) { $0 + $1.overtimePremium } }
    var lateNightPremium: Int { lines.reduce(0) { $0 + $1.lateNightPremium } }
    var transport: Int { lines.reduce(0) { $0 + $1.transport } }
    var total: Int { basePay + overtimePremium + lateNightPremium + transport }
}

enum PayCalculator {
    static func summary(month: Date, shifts: [Shift], settings: PaySettings) -> MonthlyPaySummary? {
        guard settings.isInitialSetupComplete,
              let wage = settings.hourlyWage,
              let closingDay = settings.closingDay,
              let overtimeEnabled = settings.overtimeEnabled,
              let lateNightEnabled = settings.lateNightEnabled else { return nil }

        let calendar = Calendar.current
        let monthComponents = calendar.dateComponents([.year, .month], from: month)
        let monthStart = calendar.date(from: monthComponents) ?? calendar.startOfDay(for: month)
        let currentMonthDays = calendar.range(of: .day, in: .month, for: monthStart)?.count ?? 28
        let periodCloseDay = min(closingDay, currentMonthDays)
        let periodEnd = calendar.date(from: DateComponents(year: monthComponents.year, month: monthComponents.month, day: periodCloseDay)) ?? monthStart
        let previousMonth = calendar.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
        let previousMonthDays = calendar.range(of: .day, in: .month, for: previousMonth)?.count ?? 28
        let previousCloseDay = min(closingDay, previousMonthDays)
        let previousClose = calendar.date(from: DateComponents(
            year: calendar.component(.year, from: previousMonth),
            month: calendar.component(.month, from: previousMonth),
            day: previousCloseDay
        )) ?? previousMonth
        let periodStart = calendar.date(byAdding: .day, value: 1, to: previousClose) ?? previousClose
        let periodEndExclusive = calendar.date(byAdding: .day, value: 1, to: periodEnd) ?? periodEnd
        let monthInterval = DateInterval(start: periodStart, end: periodEndExclusive)
        let monthShifts = shifts
            .filter { monthInterval.contains($0.date) }
            .sorted { lhs, rhs in
                if !calendar.isDate(lhs.date, inSameDayAs: rhs.date) { return lhs.date < rhs.date }
                return lhs.start < rhs.start
            }

        var accumulatedWorkByDay: [Date: Int] = [:]
        let lines = monthShifts.map { shift -> PayLine in
            let start = shift.actualStart ?? shift.start
            var end = shift.actualEnd ?? shift.end
            if end <= start { end = calendar.date(byAdding: .day, value: 1, to: end) ?? end }

            let grossMinutes = max(0, Int(end.timeIntervalSince(start) / 60))
            let unroundedWorkMinutes = max(0, grossMinutes - max(0, shift.breakMinutes))
            let workMinutes = roundedMinutes(unroundedWorkMinutes, mode: settings.roundingMode)
            let basePay = (workMinutes * wage) / 60
            let dayKey = calendar.startOfDay(for: shift.date)
            let priorDayMinutes = accumulatedWorkByDay[dayKey, default: 0]
            let totalDayMinutes = priorDayMinutes + workMinutes
            let overtimeMinutes = overtimeEnabled
                ? max(0, totalDayMinutes - 8 * 60) - max(0, priorDayMinutes - 8 * 60)
                : 0
            accumulatedWorkByDay[dayKey] = totalDayMinutes
            let overtimePremium = (overtimeMinutes * wage) / 240

            let nightGrossMinutes = lateNightEnabled ? minutesBetween22And05(start: start, end: end) : 0
            // The model stores break duration, not its clock time. Allocate it proportionally for this estimate.
            let nightBreak = grossMinutes == 0 ? 0 : (nightGrossMinutes * max(0, shift.breakMinutes)) / grossMinutes
            let nightPaidMinutes = max(0, nightGrossMinutes - nightBreak)
            let lateNightPremium = (nightPaidMinutes * wage) / 240

            return PayLine(
                id: shift.id,
                date: shift.date,
                workMinutes: workMinutes,
                basePay: basePay,
                overtimePremium: overtimePremium,
                lateNightPremium: lateNightPremium,
                transport: 0,
                start: start,
                end: end
            )
        }

        var adjustedLines = lines
        var lineIndexesByDay: [Date: [Int]] = [:]
        for (index, line) in adjustedLines.enumerated() {
            lineIndexesByDay[calendar.startOfDay(for: line.date), default: []].append(index)
        }
        for indexes in lineIndexesByDay.values {
            guard let last = indexes.last else { continue }
            let line = adjustedLines[last]
            let transport: Int
            if settings.transportMode == "perDay" {
                transport = settings.transportPerDay ?? 0
            } else if settings.transportMode == "monthly", indexes.last == adjustedLines.indices.last {
                transport = settings.monthlyTransport ?? 0
            } else {
                transport = 0
            }
            adjustedLines[last] = PayLine(
                id: line.id, date: line.date, workMinutes: line.workMinutes,
                basePay: line.basePay, overtimePremium: line.overtimePremium,
                lateNightPremium: line.lateNightPremium, transport: transport,
                start: line.start, end: line.end
            )
        }
        return MonthlyPaySummary(month: month, lines: adjustedLines)
    }

    private static func roundedMinutes(_ minutes: Int, mode: String) -> Int {
        switch mode {
        case "floor15": return (minutes / 15) * 15
        case "round15": return ((minutes + 7) / 15) * 15
        default: return minutes
        }
    }

    private static func minutesBetween22And05(start: Date, end: Date) -> Int {
        guard end > start else { return 0 }
        var minutes = 0
        var cursor = start
        let calendar = Calendar.current
        while cursor < end {
            let hour = calendar.component(.hour, from: cursor)
            if hour >= 22 || hour < 5 { minutes += 1 }
            cursor = cursor.addingTimeInterval(60)
        }
        return minutes
    }
}

enum CalculatorMath {
    static func subtotal(rows: [CalcRow], columnID: UUID) -> Int {
        rows.filter { $0.columnId == columnID && $0.kind != "値引%" && $0.kind != "値引額" }
            .reduce(0) { $0 + $1.amount * max(1, $1.quantity) }
    }

    static func total(rows: [CalcRow], columnID: UUID) -> Int {
        let columnRows = rows.filter { $0.columnId == columnID }.sorted { $0.order < $1.order }
        let baseSubtotal = subtotal(rows: rows, columnID: columnID)
        return columnRows.reduce(0) { running, row in
                switch row.kind {
                case "値引%": return running - (max(0, baseSubtotal) * max(0, row.amount) / 100)
                case "値引額": return running - (max(0, row.amount) * max(1, row.quantity))
                default: return running + row.amount * max(1, row.quantity)
                }
            }
    }

    static func discount(row: CalcRow, rows: [CalcRow], columnID: UUID) -> Int {
        switch row.kind {
        case "値引%": return -(subtotal(rows: rows, columnID: columnID) * row.amount / 100)
        case "値引額": return -(row.amount * max(1, row.quantity))
        default: return row.amount * max(1, row.quantity)
        }
    }

    static func summaryText(column: CalcColumn, rows: [CalcRow]) -> String {
        let lines = rows.filter { $0.columnId == column.id }.sorted { $0.order < $1.order }
            .map { row in
                let label = row.label.isEmpty ? row.kind : row.label
                return row.kind == "値引%"
                    ? "\(label): \(row.amount)%引き"
                    : "\(label): \(row.amount.formatted())円 × \(row.quantity)"
            }
        return ([column.title] + lines + ["合計: \(total(rows: rows, columnID: column.id).formatted())円"]).joined(separator: "\n")
    }
}

enum AppFormat {
    static func yen(_ amount: Int) -> String {
        "¥\(amount.formatted(.number.locale(Locale(identifier: "ja_JP"))))"
    }

    static func duration(_ minutes: Int) -> String {
        "\(minutes / 60)時間\(String(format: "%02d", minutes % 60))分"
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}

enum JapanHolidays {
    static func isHoliday(_ date: Date) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ja_JP")
        let year = calendar.component(.year, from: date)
        guard (1980...2099).contains(year) else { return false }
        let holidays = holidaySet(year: year, calendar: calendar)
        let key = dateKey(date, calendar: calendar)
        return holidays.contains(key)
    }

    private static func holidaySet(year: Int, calendar: Calendar) -> Set<String> {
        func date(_ month: Int, _ day: Int) -> Date? {
            calendar.date(from: DateComponents(year: year, month: month, day: day))
        }
        func nthWeekday(_ month: Int, _ weekday: Int, _ nth: Int) -> Date? {
            guard let first = date(month, 1) else { return nil }
            let firstWeekday = calendar.component(.weekday, from: first)
            let offset = (weekday - firstWeekday + 7) % 7
            return calendar.date(byAdding: .day, value: offset + (nth - 1) * 7, to: first)
        }

        var dates: [Date] = []
        [date(1, 1), date(2, 11), date(4, 29), date(5, 3), date(5, 4), date(5, 5),
         date(8, 11), date(11, 3), date(11, 23)].compactMap { $0 }.forEach { dates.append($0) }
        if year >= 2020, let emperorBirthday = date(2, 23) { dates.append(emperorBirthday) }
        if year >= 2000 {
            [nthWeekday(1, 2, 2), nthWeekday(7, 2, 3), nthWeekday(9, 2, 3), nthWeekday(10, 2, 2)]
                .compactMap { $0 }.forEach { dates.append($0) }
        } else {
            [date(1, 15), date(7, 20), date(9, 15), date(10, 10)].compactMap { $0 }.forEach { dates.append($0) }
        }
        if let spring = date(3, Int(floor(20.8431 + 0.242194 * Double(year - 1980) - Double((year - 1980) / 4)))) { dates.append(spring) }
        if let autumn = date(9, Int(floor(23.2488 + 0.242194 * Double(year - 1980) - Double((year - 1980) / 4)))) { dates.append(autumn) }

        var result = Set(dates.map { dateKey($0, calendar: calendar) })
        for holiday in dates where calendar.component(.weekday, from: holiday) == 1 {
            var substitute = calendar.date(byAdding: .day, value: 1, to: holiday)!
            while result.contains(dateKey(substitute, calendar: calendar)) {
                substitute = calendar.date(byAdding: .day, value: 1, to: substitute)!
            }
            result.insert(dateKey(substitute, calendar: calendar))
        }
        // Citizen's holidays: a weekday between two national holidays is also a holiday.
        if let start = date(1, 2), let end = date(12, 30) {
            var cursor = start
            while cursor <= end {
                let key = dateKey(cursor, calendar: calendar)
                if !result.contains(key), calendar.component(.weekday, from: cursor) != 1,
                   let previous = calendar.date(byAdding: .day, value: -1, to: cursor),
                   let next = calendar.date(byAdding: .day, value: 1, to: cursor),
                   result.contains(dateKey(previous, calendar: calendar)),
                   result.contains(dateKey(next, calendar: calendar)) {
                    result.insert(key)
                }
                cursor = calendar.date(byAdding: .day, value: 1, to: cursor)!
            }
        }
        return result
    }

    private static func dateKey(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
    }
}

func dateAtMinute(_ minute: Int, on date: Date, calendar: Calendar = .current) -> Date {
    let day = calendar.startOfDay(for: date)
    return calendar.date(byAdding: .minute, value: minute, to: day) ?? day
}

func defaultBreakMinutes(for start: Date, end: Date, settings: PaySettings?) -> Int {
    guard let threshold = settings?.breakThresholdMinutes,
          let duration = settings?.breakDurationMinutes else { return 0 }
    return Int(end.timeIntervalSince(start) / 60) > threshold ? duration : 0
}

extension View {
    @ViewBuilder
    func adaptiveLiquidGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(.white.opacity(0.25), lineWidth: 1))
        }
    }
}
