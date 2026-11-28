import SwiftUI
import SwiftData
import UIKit

private enum CalculatorRoute: Identifiable {
    case editRow(UUID, CalcRow?)
    case newAmountDiscount(UUID)
    case preset
    case display(CalcColumn)
    case basic

    var id: String {
        switch self {
        case .editRow(let id, let row): return "row-\(id)-\(row?.id.uuidString ?? "new")"
        case .newAmountDiscount(let id): return "discount-\(id)"
        case .preset: return "preset"
        case .display(let column): return "display-\(column.id.uuidString)"
        case .basic: return "basic"
        }
    }
}

struct CalculatorHomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CalcSheet.createdAt) private var sheets: [CalcSheet]
    @Query(sort: \CalcColumn.order) private var allColumns: [CalcColumn]
    @Query(sort: \CalcRow.order) private var rows: [CalcRow]
    @Query(sort: \PresetAmount.label) private var presets: [PresetAmount]
    @Query(sort: \CustomerMemo.createdAt, order: .reverse) private var customers: [CustomerMemo]
    @Query private var paySettings: [PaySettings]
    @State private var activeRoute: CalculatorRoute?
    @State private var taxIncluded = true
    @State private var taxRate = 10
    @State private var installmentCount = 3
    @State private var termMonths = 12
    @State private var compareA: UUID?
    @State private var compareB: UUID?
    @State private var selectedSheetID: UUID?
    let openSettings: () -> Void

    private var sheet: CalcSheet? {
        if let selectedSheetID, let selected = sheets.first(where: { $0.id == selectedSheetID }) { return selected }
        return sheets.first
    }
    private var columns: [CalcColumn] {
        guard let sheet else { return [] }
        return allColumns.filter { $0.sheetId == sheet.id }.sorted { $0.order < $1.order }
    }
    private var difference: Int? {
        guard let compareA, let compareB, compareA != compareB,
              let a = columns.first(where: { $0.id == compareA }),
              let b = columns.first(where: { $0.id == compareB }) else { return nil }
        return displayedTotal(b) - displayedTotal(a)
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 0) {
                controls
                if columns.isEmpty {
                    ContentUnavailableView("見積り列を準備しています", systemImage: "calculator")
                } else {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(columns) { column in columnCard(column).frame(width: 300) }
                            if columns.count < 6 { addColumnButton }
                        }
                        .padding(16)
                    }
                    differenceCard
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(sheet?.title ?? "接客電卓")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: openSettings) { Image(systemName: "gearshape.fill") }
                    .accessibilityLabel("設定")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Menu("見積りを切り替え") {
                        ForEach(sheets) { estimate in
                            Button(estimate.title) { selectedSheetID = estimate.id }
                        }
                    }
                    Button("新しい見積り", systemImage: "doc.badge.plus") { createSheet() }
                    Button("プリセットを登録", systemImage: "plus.circle") { activeRoute = .preset }
                    Button("列を追加", systemImage: "rectangle.split.2x1") { addColumn() }
                        .disabled(columns.count >= 6)
                    Button("普通の電卓", systemImage: "function") { activeRoute = .basic }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .task { ensureSheet() }
        .sheet(item: $activeRoute) { route in
            switch route {
            case .editRow(let columnID, let row):
                CalculatorRowEditor(columnID: columnID, row: row, nextOrder: nextOrder(for: columnID), initialKind: "通常")
            case .newAmountDiscount(let columnID):
                CalculatorRowEditor(columnID: columnID, row: nil, nextOrder: nextOrder(for: columnID), initialKind: "値引額")
            case .preset:
                PresetAmountEditor()
            case .display(let column):
                CustomerDisplayView(column: column, rows: rows, taxIncluded: taxIncluded, taxRate: taxRate,
                                    pointRate: paySettings.first?.pointRatePercent ?? 0)
            case .basic:
                BasicCalculatorView()
            }
        }
        .onChange(of: columns.count) { _, _ in
            resetComparisons()
        }
        .onChange(of: sheets.count) { _, _ in
            if selectedSheetID == nil { selectedSheetID = sheets.first?.id }
        }
        .onChange(of: sheet?.id) { _, _ in resetComparisons() }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    taxControls
                    Spacer(minLength: 8)
                    presetButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    taxControls
                    presetButton
                }
            }
            if !presets.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(presets) { preset in
                            Menu {
                                ForEach(columns) { column in
                                    Button("\(column.title)へ追加") { addPreset(preset, to: column) }
                                }
                            } label: {
                                Text("\(preset.label)　\(AppFormat.yen(preset.amount))")
                                    .font(.caption.weight(.medium)).padding(.horizontal, 11).padding(.vertical, 8)
                                    .background(.background, in: Capsule())
                            }
                        }
                    }
                }
            }
            HStack {
                Picker("分割回数", selection: $installmentCount) {
                    ForEach([3, 6, 12, 24], id: \.self) { Text("\($0)回").tag($0) }
                }
                .pickerStyle(.segmented)
                Stepper("換算 \(termMonths)か月", value: $termMonths, in: 1...120)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
        .background(Color(uiColor: .secondarySystemGroupedBackground))
    }

    private var taxControls: some View {
        HStack(spacing: 8) {
            Toggle("税込表示", isOn: $taxIncluded).labelsHidden()
            Text("税込表示").font(.subheadline)
            Picker("税率", selection: $taxRate) {
                Text("10%").tag(10)
                Text("軽減8%").tag(8)
            }
            .pickerStyle(.segmented).frame(maxWidth: 230)
        }
    }

    private var presetButton: some View {
        Button { activeRoute = .preset } label: { Label("金額プリセット", systemImage: "bookmark") }
            .buttonStyle(.bordered)
    }

    private func columnCard(_ column: CalcColumn) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("列名", text: Binding(get: { column.title }, set: { column.title = $0 }))
                    .font(.headline)
                    .textFieldStyle(.roundedBorder)
                Menu {
                    Button("お客様に見せる", systemImage: "eye") { activeRoute = .display(column) }
                    ShareLink(item: CalculatorMath.summaryText(column: column, rows: rows)) {
                        Label("計算結果を共有", systemImage: "square.and.arrow.up")
                    }
                    Menu("お客様メモへリンク") {
                        if customers.isEmpty {
                            Text("お客様メモがありません")
                        } else {
                            ForEach(customers.filter { $0.archivedAt == nil }) { customer in
                                Button(customer.name.isEmpty ? "名前なし" : customer.name) {
                                    customer.linkedCalcId = column.id
                                    sheet?.linkedCustomerId = customer.id
                                }
                            }
                        }
                    }
                    if columns.count > 1 {
                        Button("列を削除", systemImage: "trash", role: .destructive) { deleteColumn(column) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }

            VStack(spacing: 0) {
                let columnRows = rows.filter { $0.columnId == column.id }.sorted { $0.order < $1.order }
                if columnRows.isEmpty {
                    Text("金額行がありません")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 90)
                } else {
                    ForEach(columnRows) { row in
                        rowLine(row, column: column, columnRows: columnRows)
                        if row.id != columnRows.last?.id { Divider() }
                    }
                }
            }

            HStack(spacing: 7) {
                ForEach([5, 10, 15, 20], id: \.self) { percent in
                    Button("\(percent)%引") { addPercentDiscount(percent, to: column) }
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .buttonStyle(.bordered)
                        .disabled(CalculatorMath.subtotal(rows: rows, columnID: column.id) <= 0)
                }
            }
            HStack(spacing: 8) {
                Button { activeRoute = .editRow(column.id, nil) } label: {
                    Label("行を追加", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent)
                Button { addAmountDiscount(to: column) } label: {
                    Label("円引き", systemImage: "minus")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.bordered)
            }

            Divider()
            HStack { Text("小計").foregroundStyle(.secondary); Spacer(); Text(AppFormat.yen(CalculatorMath.subtotal(rows: rows, columnID: column.id))) }
                .font(.subheadline)
            HStack(alignment: .firstTextBaseline) {
                Text(taxIncluded ? "税込合計" : "合計").font(.headline)
                Spacer()
                Text(AppFormat.yen(displayedTotal(column)))
                    .font(.title2.bold().monospacedDigit()).minimumScaleFactor(0.7).lineLimit(1)
            }
            .padding(.top, 2)
            let total = displayedTotal(column)
            let pointRate = paySettings.first?.pointRatePercent ?? 0
            let feeRate = paySettings.first?.installmentFeeRatePercent ?? 0
            HStack {
                Text("ポイント目安")
                Spacer()
                Text("\(total * pointRate / 100) pt（\(pointRate)%設定）")
                    .monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
            HStack {
                Text("分割 \(installmentCount)回の1回分")
                Spacer()
                Text(AppFormat.yen((total * (100 + feeRate) / 100) / installmentCount))
                    .font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            .font(.caption)
            HStack {
                Text("月あたり（\(termMonths)か月）")
                Spacer()
                Text(AppFormat.yen(total / termMonths))
                Text("1日あたり")
                Text(AppFormat.yen(total / (termMonths * 30)))
            }
            .font(.caption).foregroundStyle(.secondary)
            Text("分割額は設定率による概算です。実際の手数料とは異なる場合があります。")
                .font(.caption2).foregroundStyle(.tertiary)
            Button { activeRoute = .display(column) } label: {
                Label("お客様に見せる", systemImage: "eye.fill")
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .background(.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func rowLine(_ row: CalcRow, column: CalcColumn, columnRows: [CalcRow]) -> some View {
        Button { activeRoute = .editRow(column.id, row) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.label.isEmpty ? row.kind : row.label)
                        .font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                    if !row.note.isEmpty { Text(row.note).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 4)
                Text(rowDisplay(row, column: column))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(row.kind == "値引%" || row.kind == "値引額" ? Color.red : Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("上へ移動", systemImage: "arrow.up") { moveRow(row, in: columnRows, direction: -1) }
                .disabled(row.order == columnRows.first?.order)
            Button("下へ移動", systemImage: "arrow.down") { moveRow(row, in: columnRows, direction: 1) }
                .disabled(row.order == columnRows.last?.order)
            Button("削除", systemImage: "trash", role: .destructive) { modelContext.delete(row) }
        }
    }

    private var addColumnButton: some View {
        Button { addColumn() } label: {
            VStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.largeTitle)
                Text("列を追加").font(.headline)
                Text("最大6列").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 240)
            .padding(20)
            .background(.background, in: RoundedRectangle(cornerRadius: 18))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var differenceCard: some View {
        if columns.count >= 2 {
            VStack(alignment: .leading, spacing: 10) {
                Label("案の差額", systemImage: "arrow.left.arrow.right").font(.headline)
                HStack {
                    Picker("比較元", selection: $compareA) {
                        ForEach(columns) { Text($0.title).tag(Optional($0.id)) }
                    }
                    Text("→").foregroundStyle(.secondary)
                    Picker("比較先", selection: $compareB) {
                        ForEach(columns) { Text($0.title).tag(Optional($0.id)) }
                    }
                }
                if let difference {
                    Text("差額　\(difference >= 0 ? "+" : "−")\(AppFormat.yen(abs(difference)))")
                        .font(.title3.bold().monospacedDigit())
                }
            }
            .padding(16)
            .frame(maxWidth: 600, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 16).padding(.bottom, 16)
        }
    }

    private func displayedTotal(_ column: CalcColumn) -> Int {
        let total = CalculatorMath.total(rows: rows, columnID: column.id)
        return taxIncluded ? (total * (100 + taxRate) / 100) : total
    }

    private func rowDisplay(_ row: CalcRow, column: CalcColumn) -> String {
        if row.kind == "値引%" { return "−\(AppFormat.yen(CalculatorMath.subtotal(rows: rows, columnID: column.id) * row.amount / 100)) (\(row.amount)%)" }
        if row.kind == "値引額" { return "−\(AppFormat.yen(row.amount * max(1, row.quantity)))" }
        return AppFormat.yen(row.amount * max(1, row.quantity))
    }

    private func nextOrder(for columnID: UUID) -> Int {
        (rows.filter { $0.columnId == columnID }.map(\.order).max() ?? -1) + 1
    }

    private func resetComparisons() {
        if !columns.contains(where: { $0.id == compareA }) { compareA = columns.first?.id }
        if !columns.contains(where: { $0.id == compareB }) { compareB = columns.dropFirst().first?.id }
        if compareA == compareB { compareB = columns.first(where: { $0.id != compareA })?.id }
    }

    private func ensureSheet() {
        guard sheets.isEmpty else {
            if selectedSheetID == nil { selectedSheetID = sheets.first?.id }
            if let sheet, !allColumns.contains(where: { $0.sheetId == sheet.id }) {
                modelContext.insert(CalcColumn(sheetId: sheet.id, title: "A案", order: 0))
                modelContext.insert(CalcColumn(sheetId: sheet.id, title: "B案", order: 1))
            }
            return
        }
        let newSheet = CalcSheet(title: "接客見積り")
        modelContext.insert(newSheet)
        selectedSheetID = newSheet.id
        modelContext.insert(CalcColumn(sheetId: newSheet.id, title: "A案", order: 0))
        modelContext.insert(CalcColumn(sheetId: newSheet.id, title: "B案", order: 1))
        try? modelContext.save()
    }

    private func createSheet() {
        let newSheet = CalcSheet(title: "見積り \(Date.now.formatted(date: .numeric, time: .shortened))")
        modelContext.insert(newSheet)
        modelContext.insert(CalcColumn(sheetId: newSheet.id, title: "A案", order: 0))
        modelContext.insert(CalcColumn(sheetId: newSheet.id, title: "B案", order: 1))
        selectedSheetID = newSheet.id
        try? modelContext.save()
    }

    private func addColumn() {
        guard let sheet, columns.count < 6 else { return }
        modelContext.insert(CalcColumn(sheetId: sheet.id, title: "案\(columns.count + 1)", order: columns.count))
    }

    private func deleteColumn(_ column: CalcColumn) {
        rows.filter { $0.columnId == column.id }.forEach { modelContext.delete($0) }
        customers.filter { $0.linkedCalcId == column.id }.forEach { $0.linkedCalcId = nil }
        modelContext.delete(column)
    }

    private func addPercentDiscount(_ percent: Int, to column: CalcColumn) {
        let row = CalcRow(columnId: column.id, label: "\(percent)%引き", amount: percent,
                          kind: "値引%", order: nextOrder(for: column.id))
        modelContext.insert(row)
    }

    private func addAmountDiscount(to column: CalcColumn) {
        activeRoute = .newAmountDiscount(column.id)
    }

    private func addPreset(_ preset: PresetAmount, to column: CalcColumn) {
        modelContext.insert(CalcRow(columnId: column.id, label: preset.label, amount: preset.amount,
                                    order: nextOrder(for: column.id)))
    }

    private func moveRow(_ row: CalcRow, in columnRows: [CalcRow], direction: Int) {
        guard let index = columnRows.firstIndex(where: { $0.id == row.id }) else { return }
        let target = index + direction
        guard columnRows.indices.contains(target) else { return }
        let other = columnRows[target]
        let previousOrder = row.order
        row.order = other.order
        other.order = previousOrder
    }
}

private struct CalculatorRowEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let columnID: UUID
    let row: CalcRow?
    let nextOrder: Int
    let initialKind: String
    @State private var label: String
    @State private var amount: Int
    @State private var quantity: Int
    @State private var kind: String
    @State private var note: String

    init(columnID: UUID, row: CalcRow?, nextOrder: Int, initialKind: String) {
        self.columnID = columnID
        self.row = row
        self.nextOrder = nextOrder
        self.initialKind = initialKind
        _label = State(initialValue: row?.label ?? "")
        _amount = State(initialValue: row?.amount ?? 0)
        _quantity = State(initialValue: row?.quantity ?? 1)
        _kind = State(initialValue: row?.kind ?? initialKind)
        _note = State(initialValue: row?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("品名・内容", text: $label)
                Picker("行の種類", selection: $kind) {
                    ForEach(["通常", "値引%", "値引額", "手数料"], id: \.self) { Text($0).tag($0) }
                }
                HStack {
                    Text(kind == "値引%" ? "割引率" : "金額")
                    Spacer()
                    TextField(kind == "値引%" ? "%" : "円", value: $amount, format: .number)
                        .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 140)
                    Text(kind == "値引%" ? "%" : "円").foregroundStyle(.secondary)
                }
                Stepper("数量：\(quantity)", value: $quantity, in: 1...99)
                TextField("メモ", text: $note, axis: .vertical).lineLimit(2...4)
                if let row {
                    Section {
                        Button("この行を削除", role: .destructive) { modelContext.delete(row); dismiss() }
                    }
                }
            }
            .navigationTitle(row == nil ? "金額行を追加" : "行を編集")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.fontWeight(.semibold) }
            }
        }
    }

    private func save() {
        if let row {
            row.label = label
            row.amount = max(0, amount)
            row.quantity = max(1, quantity)
            row.kind = kind
            row.note = note
        } else {
            modelContext.insert(CalcRow(columnId: columnID, label: label, amount: max(0, amount),
                                        quantity: max(1, quantity), kind: kind, order: nextOrder, note: note))
        }
        try? modelContext.save()
        dismiss()
    }
}

private struct PresetAmountEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PresetAmount.label) private var presets: [PresetAmount]
    @State private var label = ""
    @State private var amount = 0

    var body: some View {
        NavigationStack {
            Form {
                Section("プリセット登録") {
                    TextField("名前（配送・設置など）", text: $label)
                    HStack {
                        Text("金額")
                        Spacer()
                        TextField("円", value: $amount, format: .number)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 150)
                        Text("円").foregroundStyle(.secondary)
                    }
                    Button("プリセットを追加") {
                        modelContext.insert(PresetAmount(label: label, amount: max(0, amount)))
                        label = ""
                        amount = 0
                    }
                    .disabled(label.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Section("登録済み") {
                    if presets.isEmpty { Text("まだ登録されていません").foregroundStyle(.secondary) }
                    ForEach(presets) { preset in
                        HStack {
                            Text(preset.label)
                            Spacer()
                            Text(AppFormat.yen(preset.amount)).foregroundStyle(.secondary)
                            Button(role: .destructive) { modelContext.delete(preset) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .navigationTitle("金額プリセット")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } } }
        }
    }
}

private struct CustomerDisplayView: View {
    @Environment(\.dismiss) private var dismiss
    let column: CalcColumn
    let rows: [CalcRow]
    let taxIncluded: Bool
    let taxRate: Int
    let pointRate: Int
    private var columnRows: [CalcRow] { rows.filter { $0.columnId == column.id }.sorted { $0.order < $1.order } }
    private var subtotal: Int { CalculatorMath.subtotal(rows: rows, columnID: column.id) }
    private var total: Int {
        let value = CalculatorMath.total(rows: rows, columnID: column.id)
        return taxIncluded ? value * (100 + taxRate) / 100 : value
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Text(column.title).font(.title2.weight(.medium)).foregroundStyle(.secondary)
                VStack(spacing: 10) {
                    ForEach(columnRows) { row in
                        HStack {
                            Text(row.label.isEmpty ? row.kind : row.label)
                            Spacer()
                            Text(row.kind == "値引%" ? "−\(AppFormat.yen(subtotal * row.amount / 100))" :
                                 row.kind == "値引額" ? "−\(AppFormat.yen(row.amount * max(1, row.quantity)))" :
                                 AppFormat.yen(row.amount * max(1, row.quantity)))
                                .monospacedDigit()
                        }
                        .font(.title3)
                    }
                }
                Divider()
                VStack(spacing: 8) {
                    Text(taxIncluded ? "税込合計" : "合計").font(.title3).foregroundStyle(.secondary)
                    Text(AppFormat.yen(total))
                        .font(.system(size: 54, weight: .bold, design: .rounded).monospacedDigit())
                        .minimumScaleFactor(0.6).lineLimit(1)
                }
                if pointRate > 0 {
                    Text("ポイント目安　\(total * pointRate / 100) pt")
                        .font(.title3).foregroundStyle(.secondary)
                }
                if taxIncluded { Text("消費税率 \(taxRate)%での概算表示").font(.caption).foregroundStyle(.tertiary) }
                Spacer()
            }
            .padding(28)
            .frame(maxWidth: 800)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: .systemBackground))
            .navigationTitle("お客様表示")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } } }
        }
    }
}

private struct BasicCalculatorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var displayValue = 0
    @State private var entry = "0"
    @State private var storedValue: Int?
    @State private var operation: String?
    @State private var startsNewEntry = true
    @State private var memory = 0
    @State private var grandTotal = 0
    @State private var history: [String] = []

    private let keys = [["C", "±", "%", "÷"], ["7", "8", "9", "×"], ["4", "5", "6", "−"], ["1", "2", "3", "+"], ["0", "00", "GT", "="]]

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack {
                    Text("GT \(AppFormat.yen(grandTotal))")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("AC") { clearAll() }
                    HStack(spacing: 12) {
                        Button("M+") { memory += displayValue }
                        Button("M−") { memory -= displayValue }
                        Button("MR") { displayValue = memory; entry = String(memory); startsNewEntry = true }
                        Button("MC") { memory = 0 }
                    }
                    .font(.caption.weight(.semibold))
                }
                Text(displayValue.formatted(.number.locale(Locale(identifier: "ja_JP"))))
                    .font(.system(size: 48, weight: .light, design: .rounded).monospacedDigit())
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.vertical, 8)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(keys, id: \.self) { row in
                        ForEach(row, id: \.self) { key in keyButton(key) }
                    }
                }
                HStack {
                    Button("税抜→税込10%") { displayValue = displayValue * 110 / 100; entry = String(displayValue); startsNewEntry = true }
                    Button("税抜→税込8%") { displayValue = displayValue * 108 / 100; entry = String(displayValue); startsNewEntry = true }
                    Button("GT") { displayValue = grandTotal; entry = String(displayValue); startsNewEntry = true }
                }
                .buttonStyle(.bordered).font(.caption)
                Divider()
                HStack {
                    Text("計算履歴").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button("履歴消去") { history.removeAll() }.font(.caption)
                }
                ScrollView {
                    VStack(alignment: .trailing, spacing: 6) {
                    ForEach(history.indices.reversed(), id: \.self) { index in
                        Text(history[index]).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
                .frame(maxHeight: 110)
            }
            .padding(18)
            .navigationTitle("普通の電卓")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } } }
        }
    }

    private func keyButton(_ key: String) -> some View {
        Button { press(key) } label: {
            Text(key).font(.title2.weight(.medium).monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 58)
                .background(key == "=" || ["÷", "×", "−", "+"].contains(key) ? Color.blue : Color(uiColor: .secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(key == "=" || ["÷", "×", "−", "+"].contains(key) ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private func press(_ key: String) {
        if key == "C" { displayValue = 0; entry = "0"; startsNewEntry = true; return }
        if key == "GT" { displayValue = grandTotal; entry = String(displayValue); startsNewEntry = true; return }
        if key == "±" { displayValue = -displayValue; entry = String(displayValue); startsNewEntry = true; return }
        if key == "%" { displayValue /= 100; entry = String(displayValue); startsNewEntry = true; return }
        if ["+", "−", "×", "÷"].contains(key) {
            if let storedValue, let operation, !startsNewEntry { calculate(stored: storedValue, operation: operation, current: displayValue) }
            storedValue = displayValue
            operation = key
            startsNewEntry = true
            return
        }
        if key == "=" {
            if let storedValue, let operation {
                let old = storedValue
                let right = displayValue
                calculate(stored: storedValue, operation: operation, current: displayValue)
                history.append("\(old) \(operation) \(right) = \(displayValue)")
                grandTotal += displayValue
                self.storedValue = nil
                self.operation = nil
                startsNewEntry = true
            }
            return
        }
        guard key.allSatisfy(\.isNumber) else { return }
        if startsNewEntry { entry = key == "00" ? "0" : key; startsNewEntry = false }
        else if entry.count < 12 { entry = entry == "0" ? key : entry + key }
        displayValue = Int(entry) ?? 0
    }

    private func calculate(stored: Int, operation: String, current: Int) {
        switch operation {
        case "+": displayValue = stored + current
        case "−": displayValue = stored - current
        case "×": displayValue = stored * current
        case "÷": displayValue = current == 0 ? 0 : stored / current
        default: break
        }
        entry = String(displayValue)
    }

    private func clearAll() {
        displayValue = 0
        entry = "0"
        storedValue = nil
        operation = nil
        startsNewEntry = true
        memory = 0
        grandTotal = 0
    }
}
