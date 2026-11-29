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
    @State private var selectedColumnID: UUID?
    let openSettings: () -> Void

    private var sheet: CalcSheet? {
        if let selectedSheetID, let selected = sheets.first(where: { $0.id == selectedSheetID }) { return selected }
        return sheets.first
    }
    private var columns: [CalcColumn] {
        guard let sheet else { return [] }
        return allColumns.filter { $0.sheetId == sheet.id }.sorted { $0.order < $1.order }
    }
    private var selectedColumn: CalcColumn? {
        if let selectedColumnID, let column = columns.first(where: { $0.id == selectedColumnID }) { return column }
        return columns.first
    }
    private var difference: Int? {
        guard let compareA, let compareB, compareA != compareB,
              let a = columns.first(where: { $0.id == compareA }),
              let b = columns.first(where: { $0.id == compareB }) else { return nil }
        return displayedTotal(b) - displayedTotal(a)
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                controls
                if let selectedColumn {
                    if geometry.size.width >= 900 {
                        landscapeWorkspace(for: selectedColumn)
                    } else {
                        portraitWorkspace(for: selectedColumn)
                    }
                } else {
                    ContentUnavailableView("見積り案を準備しています", systemImage: "calculator")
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
                    Button("案を追加", systemImage: "rectangle.split.2x1") { addColumn() }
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
        .onChange(of: columns.map(\.id)) { _, ids in
            if let selectedColumnID {
                if !ids.contains(selectedColumnID) { self.selectedColumnID = ids.first }
            } else {
                selectedColumnID = ids.first
            }
            resetComparisons()
        }
        .onChange(of: sheets.count) { _, _ in
            if selectedSheetID == nil { selectedSheetID = sheets.first?.id }
        }
        .onChange(of: sheet?.id) { _, _ in
            selectedColumnID = columns.first?.id
            resetComparisons()
        }
    }

    private func landscapeWorkspace(for column: CalcColumn) -> some View {
        ScrollView(.vertical) {
            HStack(alignment: .top, spacing: 14) {
                proposalSidebar
                    .frame(width: 190)
                VStack(spacing: 14) {
                    selectedColumnCard(column)
                    differenceCard
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                actionPanel(for: column, compact: false)
                    .frame(width: 230)
            }
            .padding(16)
            .frame(maxWidth: 1500)
            .frame(maxWidth: .infinity)
        }
    }

    private func portraitWorkspace(for column: CalcColumn) -> some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                proposalGrid
                selectedColumnCard(column)
                differenceCard
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actionPanel(for: column, compact: true)
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)
        }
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
                            Button {
                                if let selectedColumn { addPreset(preset, to: selectedColumn) }
                            } label: {
                                Text("\(preset.label)　\(AppFormat.yen(preset.amount))")
                                    .font(.caption.weight(.medium)).padding(.horizontal, 11).padding(.vertical, 8)
                                    .adaptiveLiquidGlass(in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(selectedColumn == nil)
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
        .padding(8)
        .adaptiveLiquidGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 12).padding(.top, 8)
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

    private var proposalSidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("見積り案", systemImage: "square.stack.3d.up.fill")
                .font(.headline)
                .padding(.horizontal, 4)
            ForEach(columns) { column in proposalButton(column) }
            if columns.count < 6 {
                Button { addColumn() } label: {
                    Label("案を追加", systemImage: "plus")
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var proposalGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("案を選択", systemImage: "square.stack.3d.up.fill")
                .font(.headline)
                .padding(.horizontal, 2)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(columns) { column in proposalButton(column) }
                if columns.count < 6 {
                    Button { addColumn() } label: {
                        Label("案を追加", systemImage: "plus")
                            .frame(maxWidth: .infinity, minHeight: 72)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func proposalButton(_ column: CalcColumn) -> some View {
        let isSelected = selectedColumn?.id == column.id
        return Button { selectedColumnID = column.id } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(column.title.isEmpty ? "無題の案" : column.title)
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.blue) }
                }
                Text(AppFormat.yen(displayedTotal(column)))
                    .font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
                Text("\(rows.filter { $0.columnId == column.id }.count)項目")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .padding(12)
            .adaptiveLiquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(isSelected ? Color.blue.opacity(0.8) : Color.clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func selectedColumnCard(_ column: CalcColumn) -> some View {
        let columnRows = rows.filter { $0.columnId == column.id }.sorted { $0.order < $1.order }
        let total = displayedTotal(column)
        let pointRate = paySettings.first?.pointRatePercent ?? 0
        let feeRate = paySettings.first?.installmentFeeRatePercent ?? 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("案の名前", text: Binding(get: { column.title }, set: { column.title = $0 }))
                    .font(.title3.bold())
                    .textFieldStyle(.roundedBorder)
                Text("選択中")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Color.blue.opacity(0.12), in: Capsule())
                    .foregroundStyle(.blue)
            }
            Divider()
            if columnRows.isEmpty {
                ContentUnavailableView("項目がありません", systemImage: "list.bullet.rectangle",
                                       description: Text("右側（縦画面では下側）の操作から行を追加できます。"))
                    .frame(minHeight: 140)
            } else {
                VStack(spacing: 0) {
                    ForEach(columnRows) { row in
                        rowLine(row, column: column, columnRows: columnRows)
                        if row.id != columnRows.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 4)
            }
            Divider()
            HStack {
                Text("小計").foregroundStyle(.secondary)
                Spacer()
                Text(AppFormat.yen(CalculatorMath.subtotal(rows: rows, columnID: column.id)))
                    .monospacedDigit()
            }
            HStack(alignment: .firstTextBaseline) {
                Text(taxIncluded ? "税込合計" : "合計").font(.headline)
                Spacer()
                Text(AppFormat.yen(total))
                    .font(.title2.bold().monospacedDigit()).minimumScaleFactor(0.7).lineLimit(1)
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                metric("ポイント目安", "\(total * pointRate / 100) pt（\(pointRate)%設定）")
                metric("分割 \(installmentCount)回", AppFormat.yen((total * (100 + feeRate) / 100) / installmentCount))
                metric("月あたり・\(termMonths)か月", AppFormat.yen(total / termMonths))
                metric("1日あたり", AppFormat.yen(total / (termMonths * 30)))
            }
            Text("分割額は設定率による概算です。実際の手数料とは異なる場合があります。項目をタップして編集できます。")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .adaptiveLiquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(uiColor: .secondarySystemGroupedBackground).opacity(0.55),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func actionPanel(for column: CalcColumn, compact: Bool) -> some View {
        Group {
            if compact {
                HStack(spacing: 8) {
                    addRowButton(for: column, compact: true)
                    amountDiscountButton(for: column, compact: true)
                    otherActionsMenu(for: column, compact: true)
                }
                .padding(10)
                .adaptiveLiquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Label("操作：\(column.title)", systemImage: "slider.horizontal.3")
                        .font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                    addRowButton(for: column, compact: false)
                    amountDiscountButton(for: column, compact: false)
                    Text("すばやく値引き").font(.caption).foregroundStyle(.secondary).padding(.top, 3)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        ForEach([5, 10, 15, 20], id: \.self) { percent in
                            Button("\(percent)%引") { addPercentDiscount(percent, to: column) }
                                .frame(maxWidth: .infinity, minHeight: 42)
                                .buttonStyle(.bordered)
                                .disabled(CalculatorMath.subtotal(rows: rows, columnID: column.id) <= 0)
                        }
                    }
                    otherActionsMenu(for: column, compact: false)
                }
                .padding(14)
                .adaptiveLiquidGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
    }

    private func addRowButton(for column: CalcColumn, compact: Bool) -> some View {
        Button { activeRoute = .editRow(column.id, nil) } label: {
            Label("行を追加", systemImage: "plus")
                .frame(maxWidth: .infinity, minHeight: compact ? 48 : 52)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .buttonStyle(.borderedProminent)
    }

    private func amountDiscountButton(for column: CalcColumn, compact: Bool) -> some View {
        Button { addAmountDiscount(to: column) } label: {
            Label("円引き", systemImage: "minus")
                .frame(maxWidth: .infinity, minHeight: compact ? 48 : 52)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .buttonStyle(.bordered)
    }

    private func otherActionsMenu(for column: CalcColumn, compact: Bool) -> some View {
        Menu {
            Section("値引き") {
                ForEach([5, 10, 15, 20], id: \.self) { percent in
                    Button("\(percent)%引きを追加") { addPercentDiscount(percent, to: column) }
                        .disabled(CalculatorMath.subtotal(rows: rows, columnID: column.id) <= 0)
                }
            }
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
            if columns.count < 6 {
                Button("別の案を追加", systemImage: "plus.square.on.square") { addColumn() }
            }
            if columns.count > 1 {
                Button("この案を削除", systemImage: "trash", role: .destructive) { deleteColumn(column) }
            }
        } label: {
            Label(compact ? "その他" : "その他の操作", systemImage: "ellipsis.circle")
                .frame(maxWidth: .infinity, minHeight: compact ? 48 : 44)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .buttonStyle(.bordered)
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
                let firstColumn = CalcColumn(sheetId: sheet.id, title: "A案", order: 0)
                modelContext.insert(firstColumn)
                modelContext.insert(CalcColumn(sheetId: sheet.id, title: "B案", order: 1))
                selectedColumnID = firstColumn.id
            } else if selectedColumnID == nil {
                selectedColumnID = columns.first?.id
            }
            return
        }
        let newSheet = CalcSheet(title: "接客見積り")
        let firstColumn = CalcColumn(sheetId: newSheet.id, title: "A案", order: 0)
        modelContext.insert(newSheet)
        selectedSheetID = newSheet.id
        modelContext.insert(firstColumn)
        modelContext.insert(CalcColumn(sheetId: newSheet.id, title: "B案", order: 1))
        selectedColumnID = firstColumn.id
        try? modelContext.save()
    }

    private func createSheet() {
        let newSheet = CalcSheet(title: "見積り \(Date.now.formatted(date: .numeric, time: .shortened))")
        let firstColumn = CalcColumn(sheetId: newSheet.id, title: "A案", order: 0)
        modelContext.insert(newSheet)
        modelContext.insert(firstColumn)
        modelContext.insert(CalcColumn(sheetId: newSheet.id, title: "B案", order: 1))
        selectedSheetID = newSheet.id
        selectedColumnID = firstColumn.id
        try? modelContext.save()
    }

    private func addColumn() {
        guard let sheet, columns.count < 6 else { return }
        let column = CalcColumn(sheetId: sheet.id, title: "案\(columns.count + 1)", order: columns.count)
        modelContext.insert(column)
        selectedColumnID = column.id
        try? modelContext.save()
    }

    private func deleteColumn(_ column: CalcColumn) {
        if selectedColumnID == column.id {
            selectedColumnID = columns.first(where: { $0.id != column.id })?.id
        }
        rows.filter { $0.columnId == column.id }.forEach { modelContext.delete($0) }
        customers.filter { $0.linkedCalcId == column.id }.forEach { $0.linkedCalcId = nil }
        modelContext.delete(column)
        try? modelContext.save()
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
