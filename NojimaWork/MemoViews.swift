import SwiftUI
import SwiftData
import PencilKit
import UIKit

private enum MemoEditorRoute: Identifiable {
    case customer(CustomerMemo)
    case free(FreeMemo)
    case dailyReport
    case templateEditor(MemoTemplate?)
    case templateManager

    var id: String {
        switch self {
        case .customer(let memo): return "customer-\(memo.id)"
        case .free(let memo): return "free-\(memo.id)"
        case .dailyReport: return "daily-report"
        case .templateEditor(let template): return "template-\(template?.id.uuidString ?? "new")"
        case .templateManager: return "template-manager"
        }
    }
}

struct MemoHomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \CustomerMemo.createdAt, order: .reverse) private var customerMemos: [CustomerMemo]
    @Query(sort: \FreeMemo.updatedAt, order: .reverse) private var freeMemos: [FreeMemo]
    @Query(sort: \MemoTemplate.title) private var memoTemplates: [MemoTemplate]
    @State private var mode = "お客様"
    @State private var searchText = ""
    @State private var activeEditor: MemoEditorRoute?
    let openSettings: () -> Void
    @Binding var shouldOpenDailyReport: Bool

    private var visibleCustomers: [CustomerMemo] {
        customerMemos.filter { memo in
            memo.archivedAt == nil && (searchText.isEmpty || memo.name.localizedCaseInsensitiveContains(searchText) || memo.content.localizedCaseInsensitiveContains(searchText) || memo.nextAction.localizedCaseInsensitiveContains(searchText))
        }
    }

    private var visibleFreeMemos: [FreeMemo] {
        freeMemos.filter { searchText.isEmpty || $0.title.localizedCaseInsensitiveContains(searchText) || $0.body.localizedCaseInsensitiveContains(searchText) }
            .sorted { lhs, rhs in lhs.pinned == rhs.pinned ? lhs.updatedAt > rhs.updatedAt : lhs.pinned }
    }

    var body: some View {
        VStack(spacing: 10) {
            Picker("メモ種類", selection: $mode) {
                Text("お客様").tag("お客様")
                Text("フリーメモ").tag("フリーメモ")
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 8)

            if mode == "お客様" {
                customerList
            } else {
                freeMemoList
            }
        }
        .navigationTitle("メモ")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "名前・内容を検索")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: openSettings) { Image(systemName: "gearshape.fill") }
                    .accessibilityLabel("設定")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if mode == "お客様" {
                    Button { activeEditor = .dailyReport } label: { Image(systemName: "doc.text.magnifyingglass") }
                        .accessibilityLabel("日報下書き")
                    Button { createCustomerMemo() } label: { Label("お客様", systemImage: "plus") }
                        .accessibilityLabel("お客様メモを追加")
                } else {
                    Menu {
                        Button("空のメモ", systemImage: "square.and.pencil") { createFreeMemo(title: "", body: "") }
                        ForEach(memoTemplates) { template in
                            Button(template.title) { createFreeMemo(title: template.title, body: template.body, templateID: template.id) }
                        }
                        Divider()
                        Button("テンプレートを管理", systemImage: "slider.horizontal.3") { activeEditor = .templateManager }
                        Button("テンプレートを追加", systemImage: "plus") { activeEditor = .templateEditor(nil) }
                    } label: {
                        Image(systemName: "plus.circle.fill").font(.title2)
                    }
                    .accessibilityLabel("フリーメモを追加")
                }
            }
        }
        .sheet(item: $activeEditor) { route in
            switch route {
            case .customer(let memo): CustomerMemoDetailView(memo: memo)
            case .free(let memo): FreeMemoDetailView(memo: memo)
            case .dailyReport: DailyReportDraftView()
            case .templateEditor(let template): MemoTemplateEditor(template: template)
            case .templateManager: MemoTemplateManagerView()
            }
        }
        .onAppear { presentDailyReportIfRequested() }
        .onChange(of: shouldOpenDailyReport) { _, _ in presentDailyReportIfRequested() }
    }

    private func presentDailyReportIfRequested() {
        guard shouldOpenDailyReport else { return }
        mode = "お客様"
        activeEditor = .dailyReport
        shouldOpenDailyReport = false
    }

    private var customerList: some View {
        List {
            if visibleCustomers.isEmpty {
                ContentUnavailableView("お客様メモはありません", systemImage: "person.crop.circle",
                                       description: Text("＋ボタンから名前なしでもすぐ作成できます。電話番号・住所の入力欄はありません。"))
            } else {
                ForEach(visibleCustomers) { memo in
                    Button { activeEditor = .customer(memo) } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text(memo.name.isEmpty ? "名前なし" : memo.name).font(.headline)
                                Text(memo.status).font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(statusColor(memo.status).opacity(0.12), in: Capsule())
                                    .foregroundStyle(statusColor(memo.status))
                                Spacer()
                                Text(memo.createdAt.formatted(date: .omitted, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(memo.nextAction.isEmpty ? (memo.content.isEmpty ? "内容を入力" : memo.content) : memo.nextAction)
                                .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            if let remindAt = memo.remindAt {
                                Label(remindAt.formatted(date: .omitted, time: .shortened), systemImage: "bell")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button { setStatus(memo, "完了") } label: { Label("完了", systemImage: "checkmark") }
                            .tint(.green)
                        Button { setStatus(memo, "お待ち") } label: { Label("待ち", systemImage: "hourglass") }
                            .tint(.orange)
                    }
                }
                .onDelete(perform: deleteCustomers)
            }
        }
        .listStyle(.insetGrouped)
    }

    private var freeMemoList: some View {
        List {
            if visibleFreeMemos.isEmpty {
                ContentUnavailableView("フリーメモはありません", systemImage: "note.text",
                                       description: Text("＋ボタンからメモや定型テンプレートを追加できます。"))
            } else {
                ForEach(visibleFreeMemos) { memo in
                    Button { activeEditor = .free(memo) } label: {
                        HStack(alignment: .top, spacing: 12) {
                            if memo.pinned { Image(systemName: "pin.fill").foregroundStyle(.orange) }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(memo.title.isEmpty ? "無題のメモ" : memo.title).font(.headline)
                                Text(memo.body.isEmpty ? "本文なし" : memo.body)
                                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                                Text(memo.updatedAt.formatted(date: .numeric, time: .shortened))
                                    .font(.caption2).foregroundStyle(.tertiary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(memo.pinned ? "解除" : "ピン留め", systemImage: "pin") { memo.pinned.toggle() }
                            .tint(.orange)
                    }
                }
                .onDelete(perform: deleteFreeMemos)
            }
        }
        .listStyle(.insetGrouped)
    }

    private func createCustomerMemo() {
        let memo = CustomerMemo()
        modelContext.insert(memo)
        activeEditor = .customer(memo)
    }

    private func createFreeMemo(title: String, body: String, templateID: UUID? = nil) {
        let memo = FreeMemo(title: title, body: body)
        memo.templateId = templateID
        modelContext.insert(memo)
        activeEditor = .free(memo)
    }

    private func setStatus(_ memo: CustomerMemo, _ status: String) {
        memo.status = status
        memo.completedAt = status == "完了" ? .now : nil
        if status == "完了" { LocalNotificationScheduler.cancelCustomerReminder(id: memo.id) }
    }

    private func deleteCustomers(at offsets: IndexSet) {
        for index in offsets { modelContext.delete(visibleCustomers[index]) }
    }

    private func deleteFreeMemos(at offsets: IndexSet) {
        for index in offsets { modelContext.delete(visibleFreeMemos[index]) }
    }

    private func statusColor(_ status: String) -> Color {
        switch status {
        case "商談中": return .blue
        case "お待ち": return .orange
        case "後日連絡": return .purple
        case "完了": return .green
        default: return .teal
        }
    }
}

private struct MemoTemplateManagerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \MemoTemplate.title) private var templates: [MemoTemplate]
    @State private var editingTemplate: MemoTemplate?
    @State private var showingEditor = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(templates) { template in
                    Button {
                        editingTemplate = template
                        showingEditor = true
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(template.title).font(.headline)
                            Text(template.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("削除", systemImage: "trash", role: .destructive) { modelContext.delete(template) }
                    }
                }
            }
            .navigationTitle("メモテンプレート")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { editingTemplate = nil; showingEditor = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showingEditor) { MemoTemplateEditor(template: editingTemplate) }
        }
    }
}

private struct MemoTemplateEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let template: MemoTemplate?
    @State private var title: String
    @State private var bodyText: String

    init(template: MemoTemplate?) {
        self.template = template
        _title = State(initialValue: template?.title ?? "")
        _bodyText = State(initialValue: template?.body ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("テンプレート名", text: $title)
                Section("本文") { TextEditor(text: $bodyText).frame(minHeight: 180) }
            }
            .navigationTitle(template == nil ? "テンプレート追加" : "テンプレート編集")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        if let template {
            template.title = title
            template.body = bodyText
        } else {
            modelContext.insert(MemoTemplate(title: title, body: bodyText))
        }
        try? modelContext.save()
        dismiss()
    }
}

private struct CustomerMemoDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Bindable var memo: CustomerMemo
    @Query(sort: \CalcColumn.order) private var columns: [CalcColumn]
    @Query private var calcRows: [CalcRow]
    @State private var hasReminder: Bool

    init(memo: CustomerMemo) {
        self.memo = memo
        _hasReminder = State(initialValue: memo.remindAt != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("お客様メモ") {
                    TextField("名前（任意）", text: $memo.name)
                    LabeledContent("来店時刻", value: memo.createdAt.formatted(date: .omitted, time: .shortened))
                    Picker("ステータス", selection: $memo.status) {
                        ForEach(["対応中", "商談中", "お待ち", "完了", "後日連絡"], id: \.self) { Text($0).tag($0) }
                    }
                    TextField("対応予定・相談内容", text: $memo.content, axis: .vertical).lineLimit(3...7)
                    TextField("次にやること", text: $memo.nextAction, axis: .vertical).lineLimit(2...4)
                }
                Section("リマインド") {
                    Toggle("時刻を設定", isOn: $hasReminder)
                    if hasReminder {
                        DatePicker("通知したい時刻", selection: Binding(
                            get: { memo.remindAt ?? .now },
                            set: { memo.remindAt = $0 }
                        ))
                    } else {
                        Text("Phase 1では画面内に時刻を記録します。端末通知はPhase 2です。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section("見積り電卓とのリンク") {
                    Picker("見積り列", selection: $memo.linkedCalcId) {
                        Text("リンクなし").tag(UUID?.none)
                        ForEach(columns) { column in Text(column.title).tag(Optional(column.id)) }
                    }
                    if let linkedCalcId = memo.linkedCalcId,
                       let column = columns.first(where: { $0.id == linkedCalcId }) {
                        let total = CalculatorMath.total(rows: calcRows, columnID: column.id)
                        LabeledContent("\(column.title) 合計", value: AppFormat.yen(total))
                    }
                }
                Section("Apple Pencilメモ") {
                    PencilCanvas(drawingData: $memo.handwritingData)
                        .frame(height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Button("手書きを消去", role: .destructive) { memo.handwritingData = nil }
                        .font(.subheadline)
                }
                Section {
                    Button("このお客様メモを削除", role: .destructive) {
                        LocalNotificationScheduler.cancelCustomerReminder(id: memo.id)
                        modelContext.delete(memo)
                        dismiss()
                    }
                }
            }
            .navigationTitle(memo.name.isEmpty ? "お客様メモ" : memo.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.fontWeight(.semibold) }
            }
            .onChange(of: memo.status) { _, newStatus in
                memo.completedAt = newStatus == "完了" ? (memo.completedAt ?? .now) : nil
            }
            .onChange(of: hasReminder) { _, enabled in
                if enabled { memo.remindAt = memo.remindAt ?? .now }
                else { memo.remindAt = nil }
            }
        }
    }

    private func save() {
        if memo.status == "完了", memo.completedAt == nil { memo.completedAt = .now }
        try? modelContext.save()
        if memo.status == "完了" {
            LocalNotificationScheduler.cancelCustomerReminder(id: memo.id)
        } else if hasReminder {
            Task {
                await LocalNotificationScheduler.scheduleCustomerReminder(
                    id: memo.id, date: memo.remindAt
                )
            }
        } else {
            LocalNotificationScheduler.cancelCustomerReminder(id: memo.id)
        }
        dismiss()
    }
}

private struct FreeMemoDetailView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Bindable var memo: FreeMemo

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("タイトル", text: $memo.title)
                    Toggle("ピン留め", isOn: $memo.pinned)
                }
                Section("本文") {
                    TextEditor(text: $memo.body).frame(minHeight: 260)
                }
                LabeledContent("最終更新", value: memo.updatedAt.formatted(date: .numeric, time: .shortened))
                Section {
                    Button("メモを削除", role: .destructive) {
                        modelContext.delete(memo)
                        dismiss()
                    }
                }
            }
            .navigationTitle("フリーメモ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("閉じる") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.fontWeight(.semibold) }
            }
            .onChange(of: memo.title) { _, _ in memo.updatedAt = .now }
            .onChange(of: memo.body) { _, _ in memo.updatedAt = .now }
        }
    }

    private func save() {
        memo.updatedAt = .now
        try? modelContext.save()
        dismiss()
    }
}

private struct DailyReportDraftView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \CustomerMemo.createdAt, order: .reverse) private var customers: [CustomerMemo]
    @Query(sort: \FreeMemo.updatedAt, order: .reverse) private var freeMemos: [FreeMemo]
    @Query(sort: \Shift.end, order: .reverse) private var shifts: [Shift]
    @Query private var paySettings: [PaySettings]
    @State private var didCopy = false

    private var todayCompleted: [CustomerMemo] {
        customers.filter { $0.status == "完了" && Calendar.current.isDateInToday($0.completedAt ?? $0.createdAt) }
    }
    private var todayFreeMemos: [FreeMemo] {
        freeMemos.filter { Calendar.current.isDateInToday($0.updatedAt) && !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
    private var draft: String {
        let customerLines = todayCompleted.map { memo in
            let content = memo.content.isEmpty ? memo.nextAction : memo.content
            return "・\(content.isEmpty ? "対応完了" : content)"
        }
        let freeMemoLines = todayFreeMemos.map { "・\($0.title.isEmpty ? $0.body : "\($0.title)：\($0.body)")" }
        let savedTemplate = paySettings.first?.dailyReportTemplate ?? ""
        let template = savedTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? DailyReportTemplateDefaults.value : savedTemplate
        return template
            .replacingOccurrences(of: "{{date}}", with: Date.now.formatted(.dateTime.year().month().day()))
            .replacingOccurrences(of: "{{count}}", with: String(todayCompleted.count))
            .replacingOccurrences(of: "{{customer_memos}}", with: customerLines.isEmpty ? "（なし）" : customerLines.joined(separator: "\n"))
            .replacingOccurrences(of: "{{free_memos}}", with: freeMemoLines.isEmpty ? "（なし）" : freeMemoLines.joined(separator: "\n"))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("完了したお客様メモと本日更新したフリーメモから作成します。")
                    .font(.subheadline).foregroundStyle(.secondary)
                ScrollView {
                    Text(draft).frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled).padding(14)
                }
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                Button {
                    UIPasteboard.general.string = draft
                    if let shift = shifts.first(where: { Calendar.current.isDateInToday($0.date) }) {
                        shift.reportWrittenAt = .now
                        try? modelContext.save()
                    }
                    didCopy = true
                } label: {
                    Label(didCopy ? "コピーしました" : "日報下書きをコピー", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                        .frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(16)
            .navigationTitle("日報下書き")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } } }
        }
    }
}

struct DailyReportTemplateEditor: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Bindable var settings: PaySettings
    @State private var templateDraft: String

    init(settings: PaySettings) {
        self.settings = settings
        _templateDraft = State(initialValue: settings.dailyReportTemplate)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("テンプレート") {
                    TextEditor(text: $templateDraft)
                        .frame(minHeight: 280)
                        .font(.body.monospaced())
                    Button("初期テンプレートに戻す", systemImage: "arrow.uturn.backward") {
                        templateDraft = DailyReportTemplateDefaults.value
                    }
                }
                Section("差し込み項目") {
                    tokenRow("{{date}}", description: "今日の日付")
                    tokenRow("{{count}}", description: "完了したお客様メモの件数")
                    tokenRow("{{customer_memos}}", description: "完了したお客様メモの内容")
                    tokenRow("{{free_memos}}", description: "今日更新したフリーメモ")
                    Text("項目名をテンプレート本文にそのまま記入すると、日報作成時に内容へ置き換わります。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("日報テンプレート")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.fontWeight(.semibold)
                }
            }
        }
    }

    private func tokenRow(_ token: String, description: String) -> some View {
        LabeledContent(description) {
            Text(token).font(.caption.monospaced()).textSelection(.enabled)
        }
    }

    private func save() {
        let trimmed = templateDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.dailyReportTemplate = trimmed.isEmpty ? DailyReportTemplateDefaults.value : templateDraft
        try? modelContext.save()
        dismiss()
    }
}

struct QuickMemoComposer: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @FocusState private var bodyFocused: Bool
    @State private var title = ""
    @State private var bodyText = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                TextField("タイトル（任意）", text: $title)
                    .font(.headline).padding(.horizontal, 16).padding(.vertical, 12)
                Divider()
                TextEditor(text: $bodyText)
                    .focused($bodyFocused)
                    .padding(8)
                    .overlay(alignment: .topLeading) {
                        if bodyText.isEmpty {
                            Text("すぐにメモを入力…").foregroundStyle(.tertiary).padding(.horizontal, 13).padding(.vertical, 16).allowsHitTesting(false)
                        }
                    }
            }
            .navigationTitle("クイックメモ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.disabled(bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { bodyFocused = true } }
        }
    }

    private func save() {
        let finalTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "クイックメモ \(Date.now.formatted(date: .omitted, time: .shortened))"
            : title
        modelContext.insert(FreeMemo(title: finalTitle, body: bodyText))
        try? modelContext.save()
        dismiss()
    }
}

private struct PencilCanvas: UIViewRepresentable {
    @Binding var drawingData: Data?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PKCanvasView {
        let canvas = PKCanvasView()
        canvas.delegate = context.coordinator
        canvas.drawingPolicy = .anyInput
        canvas.backgroundColor = .secondarySystemGroupedBackground
        canvas.tool = PKInkingTool(.pen, color: .label, width: 3)
        if let drawingData, let drawing = try? PKDrawing(data: drawingData) {
            canvas.drawing = drawing
            context.coordinator.lastData = drawingData
        }
        return canvas
    }

    func updateUIView(_ canvas: PKCanvasView, context: Context) {
        guard context.coordinator.lastData != drawingData else { return }
        if let drawingData, let drawing = try? PKDrawing(data: drawingData) { canvas.drawing = drawing }
        else { canvas.drawing = PKDrawing() }
        context.coordinator.lastData = drawingData
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate {
        var parent: PencilCanvas
        var lastData: Data?
        init(_ parent: PencilCanvas) { self.parent = parent }
        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            let data = canvasView.drawing.dataRepresentation()
            guard data != lastData else { return }
            lastData = data
            parent.drawingData = data
        }
    }
}
