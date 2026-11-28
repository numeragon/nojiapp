import SwiftUI
import SwiftData

private enum SettingsInput: Hashable {
    case hourlyWage, breakThreshold, breakDuration, transport, monthlyGoal
    case pointRate, installmentFeeRate, geminiModel, geminiKey
}

struct SettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Bindable var settings: PaySettings
    let calendarSyncMessage: String?
    @State private var hourlyWageDraft = ""
    @State private var breakThresholdDraft = ""
    @State private var breakDurationDraft = ""
    @State private var geminiKeyDraft = ""
    @State private var hasGeminiKey = false
    @State private var geminiKeyMessage: String?
    @State private var saveError: String?
    @FocusState private var focusedInput: SettingsInput?

    private let dayOptions = Array(1...31)

    init(settings: PaySettings, calendarSyncMessage: String? = nil) {
        self.settings = settings
        self.calendarSyncMessage = calendarSyncMessage
        _hourlyWageDraft = State(initialValue: settings.hourlyWage.map(String.init) ?? "")
        _breakThresholdDraft = State(initialValue: settings.breakThresholdMinutes.map(String.init) ?? "")
        _breakDurationDraft = State(initialValue: settings.breakDurationMinutes.map(String.init) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                if !settings.isInitialSetupComplete {
                    Section {
                        Label("初回設定が必要です", systemImage: "exclamationmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.orange)
                        Text("時給・休憩ルール・締め日・給料日・交通費・割増のON/OFFを設定してください。未設定の間は給与見込みを表示しません。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("給与") {
                    HStack {
                        Text("時給")
                        Spacer()
                        TextField("未入力", text: $hourlyWageDraft)
                            .keyboardType(.numberPad)
                            .focused($focusedInput, equals: .hourlyWage)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 150)
                        Text("円")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .contain)

                    Picker("端数処理", selection: $settings.roundingMode) {
                        Text("なし").tag("none")
                        Text("15分切り捨て").tag("floor15")
                        Text("15分四捨五入").tag("round15")
                    }
                }

                Section {
                    HStack {
                        Text("休憩開始の勤務時間")
                        Spacer()
                        TextField("例: 360", text: $breakThresholdDraft)
                            .keyboardType(.numberPad)
                            .focused($focusedInput, equals: .breakThreshold)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 100)
                        Text("分超")
                            .foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("休憩時間")
                        Spacer()
                        TextField("例: 45", text: $breakDurationDraft)
                            .keyboardType(.numberPad)
                            .focused($focusedInput, equals: .breakDuration)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 100)
                        Text("分")
                            .foregroundStyle(.secondary)
                    }
                    Text("例: 6時間を超えたら45分。シフトごとに休憩時間を変更できます。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("休憩ルール")
                }

                Section("締め日・給料日") {
                    dayPicker("締め日", selection: $settings.closingDay)
                    dayPicker("給料日", selection: $settings.payday)
                }

                Section("交通費") {
                    Picker("方式", selection: $settings.transportMode) {
                        Text("選択してください").tag(String?.none)
                        Text("なし").tag(Optional("none"))
                        Text("出勤日ごと").tag(Optional("perDay"))
                        Text("月額固定").tag(Optional("monthly"))
                    }
                    if settings.transportMode == "perDay" {
                        optionalAmountRow("1日あたり", keyPath: \.transportPerDay)
                    } else if settings.transportMode == "monthly" {
                        optionalAmountRow("月額", keyPath: \.monthlyTransport)
                    }
                }

                Section("割増") {
                    optionalBooleanPicker("1日8時間超の割増", selection: $settings.overtimeEnabled)
                    optionalBooleanPicker("22:00以降の深夜割増", selection: $settings.lateNightEnabled)
                    Text("どちらも時給の25%として見込み計算します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("プライバシー") {
                    Toggle("Touch ID／端末パスコードでロック", isOn: $settings.appLockEnabled)
                    Text("対応するiPadではTouch IDを使用します。Touch IDが使えない場合は端末パスコードで認証します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Stepper("お客様メモの保存：\(settings.customerMemoRetentionDays)日", value: $settings.customerMemoRetentionDays, in: 1...90)
                    Text("完了から24時間後にアーカイブし、設定日数後に削除します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("カレンダー同期") {
                    Toggle("「バイト先」カレンダーと自動同期", isOn: $settings.calendarAutoSyncEnabled)
                    Text("シフトの追加・編集・削除はカレンダーアプリへ反映されます。カレンダー側の変更も、アプリ起動中は自動で取り込み、アプリ復帰時にも確認します。")
                        .font(.caption).foregroundStyle(.secondary)
                    if let lastSyncedAt = settings.calendarLastSyncedAt {
                        LabeledContent("最終同期", value: lastSyncedAt.formatted(date: .abbreviated, time: .shortened))
                    } else {
                        Text("初回同期時にカレンダーへのアクセス許可が必要です。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let calendarSyncMessage {
                        Label(calendarSyncMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }

                Section("目標") {
                    HStack {
                        Text("月の給与目標")
                        Spacer()
                        TextField("任意", text: optionalInteger(\.monthlyGoal))
                            .keyboardType(.numberPad)
                            .focused($focusedInput, equals: .monthlyGoal)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 130)
                        Text("円")
                            .foregroundStyle(.secondary)
                    }
                }

                Section("電卓") {
                    HStack {
                        Text("ポイント付与率")
                        Spacer()
                        TextField("0", value: $settings.pointRatePercent, format: .number)
                            .keyboardType(.numberPad).focused($focusedInput, equals: .pointRate).multilineTextAlignment(.trailing).frame(maxWidth: 100)
                        Text("%").foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("分割手数料の試算率")
                        Spacer()
                        TextField("0", value: $settings.installmentFeeRatePercent, format: .number)
                            .keyboardType(.numberPad).focused($focusedInput, equals: .installmentFeeRate).multilineTextAlignment(.trailing).frame(maxWidth: 100)
                        Text("%").foregroundStyle(.secondary)
                    }
                    Text("分割払いは概算です。実際の手数料・支払額は契約条件で異なります。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("端末内通知") {
                    Toggle("当日朝のシフト通知", isOn: $settings.morningNotificationsEnabled)
                    if settings.morningNotificationsEnabled {
                        DatePicker("通知時刻", selection: timeBinding(\.morningNotificationMinute), displayedComponents: .hourAndMinute)
                    }
                    Toggle("平日の学校出発リマインド", isOn: $settings.weekdayDepartureReminderEnabled)
                    if settings.weekdayDepartureReminderEnabled {
                        DatePicker("通知時刻", selection: timeBinding(\.weekdayDepartureReminderMinute), displayedComponents: .hourAndMinute)
                    }
                    Toggle("前日夜の通知", isOn: $settings.previousNightNotificationsEnabled)
                    if settings.previousNightNotificationsEnabled {
                        DatePicker("通知時刻", selection: timeBinding(\.previousNightNotificationMinute), displayedComponents: .hourAndMinute)
                    }
                    TextField("天気メモ（任意）", text: $settings.weatherNote)
                    Text("通知はこの端末内だけで予約します。シフト画面の「通知を設定／更新」から予約してください。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Gemini API（任意）") {
                    TextField("モデル名", text: $settings.geminiModel)
                        .focused($focusedInput, equals: .geminiModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("新しいAPIキー", text: $geminiKeyDraft)
                        .focused($focusedInput, equals: .geminiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Label(hasGeminiKey ? "Keychainに保存済み" : "APIキー未設定", systemImage: hasGeminiKey ? "checkmark.shield.fill" : "key")
                            .font(.caption).foregroundStyle(hasGeminiKey ? Color.green : Color.gray)
                        Spacer()
                        if hasGeminiKey {
                            Button("削除", role: .destructive) {
                                KeychainVault.delete()
                                hasGeminiKey = false
                                geminiKeyMessage = "Keychainから削除しました。"
                            }
                        }
                    }
                    Button("APIキーをKeychainに保存") {
                        do {
                            try KeychainVault.save(geminiKeyDraft)
                            geminiKeyDraft = ""
                            hasGeminiKey = true
                            geminiKeyMessage = "端末のKeychainに保存しました。"
                        } catch {
                            geminiKeyMessage = error.localizedDescription
                        }
                    }
                    .disabled(geminiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if let geminiKeyMessage {
                        Text(geminiKeyMessage).font(.caption).foregroundStyle(.secondary)
                    }
                    Text("キーはコードや通常設定には保存しません。接客中に録音した音声は送らず、文字起こしのみ提案生成時に送信します。")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section {
                    setupRow("時給", isComplete: (parseInteger(hourlyWageDraft) ?? 0) > 0)
                    setupRow("休憩ルール", isComplete: (parseInteger(breakThresholdDraft) ?? 0) > 0 && parseInteger(breakDurationDraft) != nil)
                    setupRow("締め日・給料日", isComplete: settings.closingDay != nil && settings.payday != nil)
                    setupRow("交通費", isComplete: settings.transportMode == "none" || (settings.transportMode == "perDay" && settings.transportPerDay != nil) || (settings.transportMode == "monthly" && settings.monthlyTransport != nil))
                    setupRow("割増のON/OFF", isComplete: settings.overtimeEnabled != nil && settings.lateNightEnabled != nil)
                    if let saveError {
                        Text(saveError).font(.caption).foregroundStyle(.red)
                    }
                } header: {
                    Text("初回設定の確認")
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .task { hasGeminiKey = KeychainVault.hasKey }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if settings.isInitialSetupComplete {
                        Button("閉じる") {
                            focusedInput = nil
                            if persistDrafts() { dismiss() }
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        focusedInput = nil
                        if persistDrafts(), settings.isInitialSetupComplete { dismiss() }
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完了") { focusedInput = nil }
                }
            }
        }
    }

    private func optionalInteger(_ keyPath: ReferenceWritableKeyPath<PaySettings, Int?>) -> Binding<String> {
        Binding(
            get: { settings[keyPath: keyPath].map(String.init) ?? "" },
            set: { newValue in
                let digits = newValue.filter(\.isNumber)
                settings[keyPath: keyPath] = digits.isEmpty ? nil : Int(digits)
            }
        )
    }

    private func parseInteger(_ text: String) -> Int? {
        let digits = text.filter(\.isNumber)
        return digits.isEmpty ? nil : Int(digits)
    }

    private func persistDrafts() -> Bool {
        settings.hourlyWage = parseInteger(hourlyWageDraft)
        settings.breakThresholdMinutes = parseInteger(breakThresholdDraft)
        settings.breakDurationMinutes = parseInteger(breakDurationDraft)
        do {
            try modelContext.save()
            saveError = nil
            return true
        } catch {
            saveError = "設定を保存できませんでした。もう一度お試しください。"
            return false
        }
    }

    private func dayPicker(_ title: String, selection: Binding<Int?>) -> some View {
        Picker(title, selection: selection) {
            Text("未設定").tag(Int?.none)
            ForEach(dayOptions, id: \.self) { day in
                Text("毎月\(day)日").tag(Optional(day))
            }
        }
    }

    private func optionalAmountRow(_ title: String, keyPath: ReferenceWritableKeyPath<PaySettings, Int?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("未入力", text: optionalInteger(keyPath))
                .keyboardType(.numberPad)
                .focused($focusedInput, equals: .transport)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 130)
            Text("円")
                .foregroundStyle(.secondary)
        }
    }

    private func optionalBooleanPicker(_ title: String, selection: Binding<Bool?>) -> some View {
        Picker(title, selection: selection) {
            Text("未設定").tag(Bool?.none)
            Text("ON").tag(Optional(true))
            Text("OFF").tag(Optional(false))
        }
    }

    private func timeBinding(_ keyPath: ReferenceWritableKeyPath<PaySettings, Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(settings[keyPath: keyPath] * 60))
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                settings[keyPath: keyPath] = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            }
        )
    }

    private func setupRow(_ title: String, isComplete: Bool) -> some View {
        Label(title, systemImage: isComplete ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(isComplete ? Color.green : Color.gray)
    }
}
