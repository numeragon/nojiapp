import SwiftUI
import SwiftData

struct AIHomeView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Phrase.order) private var phrases: [Phrase]
    @ObservedObject var speech: SpeechCaptureService
    @State private var selectedPage = "AI接客"
    @State private var selectedPhrase: Phrase?
    @State private var showingPhraseEditor = false
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Picker("AI画面", selection: $selectedPage) {
                Text("AI接客").tag("AI接客")
                Text("フレーズ集").tag("フレーズ集")
                Text("AIメモ").tag("AIメモ")
            }
            .pickerStyle(.segmented)
            .disabled(speech.isRecording)
            .padding(.horizontal).padding(.top, 8)
            if selectedPage == "AI接客" {
                AIConversationPanel(speech: speech)
            } else if selectedPage == "フレーズ集" {
                phraseBook
            } else {
                AIKnowledgeMemoView(speech: speech, openSettings: openSettings)
            }
        }
        .navigationTitle("AI接客")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: openSettings) { Image(systemName: "gearshape.fill") }
                    .accessibilityLabel("設定")
            }
            if selectedPage == "フレーズ集" {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { selectedPhrase = nil; showingPhraseEditor = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("フレーズ追加")
                }
            }
        }
        .sheet(isPresented: $showingPhraseEditor) { PhraseEditorV2(phrase: selectedPhrase) }
    }

    private var phraseBook: some View {
        List {
            Section("接客フレーズ") {
                ForEach(phrases) { phrase in
                    Button {
                        selectedPhrase = phrase
                        showingPhraseEditor = true
                    } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(phrase.scene).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(phrase.text).foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button("削除", systemImage: "trash", role: .destructive) { modelContext.delete(phrase) }
                    }
                }
                if phrases.isEmpty {
                    ContentUnavailableView("フレーズなし", systemImage: "text.quote", description: Text("＋からフレーズを登録できます。"))
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

private struct PhraseEditorV2: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    let phrase: Phrase?
    @State private var scene: String
    @State private var text: String

    init(phrase: Phrase?) {
        self.phrase = phrase
        _scene = State(initialValue: phrase?.scene ?? "")
        _text = State(initialValue: phrase?.text ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("場面", text: $scene)
                TextField("接客フレーズ", text: $text, axis: .vertical).lineLimit(3...6)
            }
            .navigationTitle(phrase == nil ? "フレーズ追加" : "フレーズ編集")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.disabled(scene.isEmpty || text.isEmpty) }
            }
        }
    }

    private func save() {
        if let phrase {
            phrase.scene = scene
            phrase.text = text
        } else {
            modelContext.insert(Phrase(scene: scene, text: text))
        }
        try? modelContext.save()
        dismiss()
    }
}

struct AIConversationPanel: View {
    @Query private var paySettings: [PaySettings]
    @Query(sort: \CustomerMemo.createdAt, order: .reverse) private var customerMemos: [CustomerMemo]
    @Query(sort: \CalcColumn.order) private var calcColumns: [CalcColumn]
    @Query private var calcRows: [CalcRow]
    @Query(sort: \Phrase.order) private var phrases: [Phrase]
    @ObservedObject var speech: SpeechCaptureService

    @State private var practiceMode = false
    @State private var showConsent = false
    @State private var selectedCustomerID: UUID?
    @State private var selectedColumnID: UUID?
    @State private var suggestions: [AISuggestion] = []
    @State private var isRequesting = false
    @State private var usingOfflinePhrases = false
    @State private var aiError: String?
    @State private var debounceTask: Task<Void, Never>?
    @State private var roleplayScenario = ""
    @State private var roleplayClerkLine = ""
    @State private var roleplayReply = ""
    @State private var roleplayBusy = false

    private var settings: PaySettings? { paySettings.first }
    private var activeCustomers: [CustomerMemo] { customerMemos.filter { $0.archivedAt == nil } }
    private var activeColumns: [CalcColumn] { calcColumns }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                privacyNotice

                HStack {
                    Toggle("練習モード", isOn: $practiceMode)
                    Spacer()
                    if speech.isRecording {
                        HStack(spacing: 7) {
                            Circle().fill(.red).frame(width: 11, height: 11)
                            Text("録音中").font(.headline).foregroundStyle(.red)
                        }
                        .accessibilityLabel("録音中")
                    }
                }

                contextSection

                if speech.isRecording {
                    Button(action: stopRecording) {
                        Label("録音を停止", systemImage: "stop.fill")
                            .font(.title2.bold())
                            .frame(maxWidth: .infinity, minHeight: 76)
                    }
                    .tint(.red)
                    .buttonStyle(.borderedProminent)
                } else {
                    Button { showConsent = true } label: {
                        Label("接客を聞き取る", systemImage: "mic.fill")
                            .font(.title2.bold())
                            .frame(maxWidth: .infinity, minHeight: 76)
                    }
                    .buttonStyle(.borderedProminent)
                }

                if isRequesting {
                    HStack { ProgressView(); Text("提案を準備しています…").foregroundStyle(.secondary) }
                }
                if usingOfflinePhrases {
                    Label("オフラインの定型フレーズを表示中", systemImage: "wifi.slash")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let aiError {
                    Text(aiError).font(.caption).foregroundStyle(.orange)
                }
                suggestionsSection

                if practiceMode {
                    practiceSection
                }

                if let error = speech.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline).foregroundStyle(.orange)
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(18)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .alert("音声認識を開始しますか？", isPresented: $showConsent) {
            Button("開始") { Task { await speech.start(purpose: .customerConversation) } }
            Button("キャンセル", role: .cancel) { }
        } message: {
            Text(consentText)
        }
        .onChange(of: speech.transcript) { _, newText in
            scheduleSuggestion(for: newText)
        }
    }

    private var privacyNotice: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("録音中はバックグラウンドでも継続", systemImage: "hand.raised.fill").font(.headline)
            Text("音声は端末上で認識し、録音ファイルは保存しません。ホーム画面に戻っても録音は続き、アプリを強制終了すると停止します。APIキーを保存している場合、文字起こし・選択したメモ本文・金額情報・練習入力を提案生成のためGoogle Geminiへ送信します。停止後は文字起こしを消去します。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 15))
    }

    private var consentText: String {
        if KeychainVault.hasKey {
            return "音声は端末上で文字起こしし、音声自体は保存しません。録音中はホーム画面に戻っても続き、強制終了すると停止します。提案生成時に文字起こしと選択情報がGeminiへ送信されます。練習モードの入力も送信されます。お客様へ説明し、同意を確認してから開始してください。"
        }
        return "音声は端末上で文字起こしし、音声も文字も保存・送信しません。録音中はホーム画面に戻っても続き、強制終了すると停止します。APIキー未設定のためオフラインフレーズだけを表示します。"
    }

    private var contextSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("提案に含める情報（任意）").font(.headline)
            Picker("お客様メモ", selection: $selectedCustomerID) {
                Text("選択しない").tag(UUID?.none)
                ForEach(activeCustomers) { memo in
                    Text(memo.name.isEmpty ? "名前なし・\(memo.createdAt.formatted(date: .omitted, time: .shortened))" : memo.name)
                        .tag(Optional(memo.id))
                }
            }
            Picker("見積り", selection: $selectedColumnID) {
                Text("選択しない").tag(UUID?.none)
                ForEach(activeColumns) { column in Text(column.title).tag(Optional(column.id)) }
            }
            Text("お客様の名前は送信しません。メモ本文を選択した場合は、その本文が提案の文脈としてGeminiへ送信されます。")
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(15)
        .background(.background, in: RoundedRectangle(cornerRadius: 15))
    }

    private var suggestionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("次に伝えるヒント", systemImage: "sparkles").font(.headline)
            if suggestions.isEmpty {
                Text("会話が一区切りすると、最大3件の短いヒントを表示します。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            } else {
                ForEach(suggestions) { suggestion in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(suggestion.tag)
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(tagColor(suggestion.tag).opacity(0.14), in: Capsule())
                            .foregroundStyle(tagColor(suggestion.tag))
                        Text(suggestion.text)
                            .font(.title3.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        if practiceMode, !suggestion.reason.isEmpty {
                            Text("理由：\(suggestion.reason)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(15)
                    .background(.background, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    private var practiceSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("練習モード", systemImage: "graduationcap.fill").font(.headline)
            Text("文字起こしと提案理由を画面に表示します。練習セッションも既定で保存しません。")
                .font(.caption).foregroundStyle(.secondary)
            if !speech.transcript.isEmpty {
                Text("文字起こし").font(.subheadline.weight(.semibold))
                Text(speech.transcript).font(.body).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            }
            Divider()
            Text("AIがお客様役になるロールプレイ").font(.subheadline.weight(.semibold))
            TextField("練習する場面（例：予算に合う冷蔵庫の相談）", text: $roleplayScenario, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder)
            TextField("店員役の発言（任意）", text: $roleplayClerkLine, axis: .vertical)
                .lineLimit(2...4).textFieldStyle(.roundedBorder)
            Button {
                Task { await generateRoleplayReply() }
            } label: {
                Label(roleplayBusy ? "返答を準備中…" : "お客様役の返答を生成", systemImage: "bubble.left.and.bubble.right")
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.bordered)
            .disabled(roleplayBusy || roleplayScenario.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if !roleplayReply.isEmpty {
                Text("お客様役：\(roleplayReply)")
                    .font(.title3).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14).background(.background, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(15)
        .background(.background, in: RoundedRectangle(cornerRadius: 15))
    }

    private func scheduleSuggestion(for text: String) {
        guard speech.isRecording, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        debounceTask?.cancel()
        debounceTask = Task {
            try? await Task.sleep(for: .milliseconds(1_500))
            guard !Task.isCancelled, speech.isRecording else { return }
            await requestSuggestions(transcript: text)
        }
    }

    private func requestSuggestions(transcript: String) async {
        guard !isRequesting else { return }
        isRequesting = true
        aiError = nil
        defer { isRequesting = false }

        guard let apiKey = KeychainVault.load() else {
            showOfflineSuggestions()
            return
        }
        let customerText = activeCustomers.first(where: { $0.id == selectedCustomerID })?.content ?? ""
        let calculatorText: String
        if let column = activeColumns.first(where: { $0.id == selectedColumnID }) {
            let lineCount = calcRows.filter { $0.columnId == column.id }.count
            let subtotal = CalculatorMath.subtotal(rows: calcRows, columnID: column.id)
            let total = CalculatorMath.total(rows: calcRows, columnID: column.id)
            calculatorText = "小計 \(subtotal)円、合計 \(total)円、金額行 \(lineCount)件"
        } else {
            calculatorText = ""
        }
        do {
            suggestions = try await GeminiClient.suggestions(
                apiKey: apiKey,
                model: settings?.geminiModel ?? "gemini-2.5-flash",
                transcript: transcript,
                customerMemo: customerText,
                calculatorSummary: calculatorText
            )
            usingOfflinePhrases = false
        } catch {
            aiError = "Geminiを利用できないため、オフラインフレーズに切り替えました。"
            showOfflineSuggestions()
        }
    }

    private func showOfflineSuggestions() {
        let currentText = speech.transcript
        let matched = phrases.filter { phrase in
            let key = phrase.scene + phrase.text
            return currentText.isEmpty || key.localizedCaseInsensitiveContains("価格") && currentText.contains("安") ||
                key.localizedCaseInsensitiveContains("在庫") && currentText.contains("在庫") ||
                key.localizedCaseInsensitiveContains("納期") && (currentText.contains("いつ") || currentText.contains("納期")) ||
                key.localizedCaseInsensitiveContains("希望")
        }
        let chosen = (matched.isEmpty ? phrases : matched).prefix(3)
        if chosen.isEmpty {
            suggestions = [
                AISuggestion(tag: "質問", text: "ご希望の使い方を伺ってもよろしいですか？", reason: "確認を促す定型フレーズ"),
                AISuggestion(tag: "注意", text: "在庫や納期を確認してご案内します。", reason: "事実を断定しない案内")
            ]
        } else {
            suggestions = chosen.map { phrase in
                let tag = phrase.scene.contains("価格") || phrase.scene.contains("納期") || phrase.scene.contains("在庫") ? "注意" :
                    phrase.scene.contains("希望") ? "質問" : "提案"
                return AISuggestion(tag: tag, text: String(phrase.text.prefix(30)), reason: "オフラインフレーズ")
            }
        }
        usingOfflinePhrases = true
    }

    private func generateRoleplayReply() async {
        roleplayBusy = true
        defer { roleplayBusy = false }
        let clerkLine = speech.transcript.split(separator: "\n").last.map(String.init) ?? roleplayClerkLine
        if let apiKey = KeychainVault.load() {
            do {
                roleplayReply = try await GeminiClient.customerRoleplayReply(
                    apiKey: apiKey,
                    model: settings?.geminiModel ?? "gemini-2.5-flash",
                    scenario: roleplayScenario,
                    clerkLine: clerkLine
                )
                return
            } catch {
                aiError = "AIに接続できないため、定型の練習返答を表示します。"
            }
        }
        roleplayReply = ["そうですね、使いやすさを重視したいです。", "予算に合う選び方を相談できますか？", "配送時期を確認してから決めたいです。"].randomElement() ?? "希望に合うものを相談したいです。"
    }

    private func stopRecording() {
        debounceTask?.cancel()
        speech.stop()
    }

    private func tagColor(_ tag: String) -> Color {
        switch tag {
        case "質問": return .blue
        case "注意": return .orange
        default: return .green
        }
    }
}

private struct AIKnowledgeMemoView: View {
    @Environment(\.modelContext) private var modelContext
    @Query private var paySettings: [PaySettings]
    @Query(sort: \FreeMemo.updatedAt, order: .reverse) private var freeMemos: [FreeMemo]
    @ObservedObject var speech: SpeechCaptureService
    let openSettings: () -> Void

    @State private var transcriptDraft = ""
    @State private var summaryTitle = ""
    @State private var summaryDraft = ""
    @State private var showingRecordingConsent = false
    @State private var isSummarizing = false
    @State private var errorMessage: String?
    @State private var savedMessage: String?

    private var settings: PaySettings? { paySettings.first }
    private var learningMemos: [FreeMemo] {
        Array(freeMemos.filter { $0.title.hasPrefix("学びメモ：") }.prefix(8))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Label("同僚から教わったことを整理", systemImage: "lightbulb.max.fill")
                        .font(.headline)
                    Text("録音は端末上で文字起こしし、音声ファイルは保存しません。「AIで要約」を押すと文字起こしだけをGeminiへ送り、要約は確認後に学びメモとして保存します。お客様の個人情報や機密情報は録音・入力しないでください。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .adaptiveLiquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                if speech.isRecording, speech.recordingPurpose == .learningMemo {
                    Button {
                        speech.stop()
                        transcriptDraft = speech.transcript
                    } label: {
                        Label("学びメモの録音を停止", systemImage: "stop.fill")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .tint(.red).buttonStyle(.borderedProminent)
                    Label("録音中 — アプリをバックグラウンドにしても続きます。強制終了すると停止します。",
                          systemImage: "waveform")
                        .font(.caption).foregroundStyle(.secondary)
                } else if !speech.isRecording {
                    Button { showingRecordingConsent = true } label: {
                        Label("教わった内容を録音", systemImage: "mic.fill")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 56)
                    }
                    .buttonStyle(.bordered)
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("文字起こし・入力内容").font(.headline)
                    TextEditor(text: $transcriptDraft)
                        .frame(minHeight: 180)
                        .padding(8)
                        .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(alignment: .topLeading) {
                            if transcriptDraft.isEmpty {
                                Text("録音すると文字起こしがここに表示されます。手入力や貼り付けもできます。")
                                    .font(.body).foregroundStyle(.tertiary)
                                    .padding(.horizontal, 13).padding(.vertical, 16)
                                    .allowsHitTesting(false)
                            }
                        }
                }

                if KeychainVault.hasKey {
                    Button {
                        Task { await summarize() }
                    } label: {
                        Label(isSummarizing ? "要約を作成中…" : "AIで要約", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSummarizing || speech.isRecording || transcriptDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else {
                    Button("設定でGemini APIキーを登録", systemImage: "gearshape", action: openSettings)
                        .buttonStyle(.bordered)
                    Text("AI要約には設定画面でGemini APIキーを登録してください。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if !summaryDraft.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("要約プレビュー", systemImage: "doc.text.magnifyingglass").font(.headline)
                        TextField("メモのタイトル", text: $summaryTitle)
                            .textFieldStyle(.roundedBorder)
                        TextEditor(text: $summaryDraft)
                            .frame(minHeight: 150)
                            .padding(8)
                            .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button("学びメモに保存", systemImage: "square.and.arrow.down") { saveSummary() }
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .buttonStyle(.borderedProminent)
                    }
                    .padding(15)
                    .adaptiveLiquidGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }

                if let savedMessage {
                    Label(savedMessage, systemImage: "checkmark.circle.fill")
                        .font(.subheadline).foregroundStyle(.green)
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline).foregroundStyle(.orange)
                }

                if !learningMemos.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("保存した学びメモ", systemImage: "books.vertical.fill").font(.headline)
                        ForEach(learningMemos) { memo in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(memo.title).font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text(memo.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                                Text(memo.body).font(.subheadline).foregroundStyle(.secondary).lineLimit(5)
                                ShareLink(item: "\(memo.title)\n\n\(memo.body)") {
                                    Label("共有", systemImage: "square.and.arrow.up")
                                        .font(.caption)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(13)
                            .adaptiveLiquidGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .alert("録音を開始しますか？", isPresented: $showingRecordingConsent) {
            Button("録音開始") {
                transcriptDraft = ""
                savedMessage = nil
                errorMessage = nil
                Task {
                    await speech.start(purpose: .learningMemo)
                    if let speechError = speech.errorMessage { errorMessage = speechError }
                }
            }
            Button("キャンセル", role: .cancel) { }
        } message: {
            Text("同僚の説明を録音し、端末内で文字起こしします。音声は保存しません。AI要約を実行すると文字起こしがGoogle Geminiへ送信されます。録音することを周囲に伝え、同意を得てください。")
        }
        .onAppear {
            if speech.recordingPurpose == .learningMemo { transcriptDraft = speech.transcript }
        }
        .onChange(of: speech.transcript) { _, transcript in
            if speech.recordingPurpose == .learningMemo { transcriptDraft = transcript }
        }
    }

    @MainActor
    private func summarize() async {
        guard let apiKey = KeychainVault.load() else {
            errorMessage = "Gemini APIキーが見つかりません。設定画面で登録してください。"
            return
        }
        isSummarizing = true
        errorMessage = nil
        savedMessage = nil
        defer { isSummarizing = false }
        do {
            let result = try await GeminiClient.summarizeStaffLearning(
                apiKey: apiKey,
                model: settings?.geminiModel ?? "gemini-2.5-flash",
                transcript: transcriptDraft
            )
            summaryTitle = result.title
            summaryDraft = result.summary
        } catch {
            errorMessage = "要約を作成できませんでした。ネットワークとGemini APIキーを確認してください。"
        }
    }

    private func saveSummary() {
        let title = summaryTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = summaryDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        modelContext.insert(FreeMemo(title: "学びメモ：\(title.isEmpty ? "教わったこと" : title)", body: body))
        do {
            try modelContext.save()
            savedMessage = "学びメモを保存しました。メモタブのフリーメモにも表示されます。"
            summaryTitle = ""
            summaryDraft = ""
            transcriptDraft = ""
            speech.stop(keepTranscript: false)
        } catch {
            errorMessage = "メモを保存できませんでした。もう一度お試しください。"
        }
    }
}
