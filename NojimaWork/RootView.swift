import SwiftUI
import SwiftData
import LocalAuthentication
import EventKit

private enum AppTab: Hashable {
    case today, shifts, memos, calculator, salesAI
}

private enum RootSheet: String, Identifiable, Equatable {
    case settings, quickMemo, dailyReportTemplate
    var id: String { rawValue }
}

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var paySettings: [PaySettings]
    @Query private var shiftTemplates: [ShiftTemplate]
    @Query private var customerMemos: [CustomerMemo]
    @Query private var phrases: [Phrase]
    @Query private var memoTemplates: [MemoTemplate]
    @Query private var shifts: [Shift]
    @Query private var calendarTombstones: [CalendarSyncTombstone]

    @State private var selectedTab: AppTab = .today
    @State private var activeSheet: RootSheet?
    @State private var isLocked = false
    @State private var isAuthenticating = false
    @State private var hasBootstrapped = false
    @State private var lockMessage: String?
    @State private var shiftShowsPayroll = false
    @State private var shouldOpenDailyReport = false
    @State private var isCalendarSyncing = false
    @State private var calendarSyncError: String?
    @StateObject private var speechCapture = SpeechCaptureService()
    @AppStorage("didSeedShiftTemplates") private var didSeedShiftTemplates = false
    @AppStorage("didSeedOfflinePhrases") private var didSeedOfflinePhrases = false
    @AppStorage("didSeedMemoTemplates") private var didSeedMemoTemplates = false

    private var settings: PaySettings? { paySettings.first }
    private var widgetSignature: String {
        let shiftData = shifts.sorted { $0.date < $1.date }.map {
            "\($0.id)-\($0.date.timeIntervalSince1970)-\($0.start.timeIntervalSince1970)-\($0.end.timeIntervalSince1970)-\($0.breakMinutes)-\($0.actualStart?.timeIntervalSince1970 ?? 0)-\($0.actualEnd?.timeIntervalSince1970 ?? 0)"
        }.joined(separator: "|")
        return "\(settings?.hourlyWage ?? 0)-\(settings?.closingDay ?? 0)-\(settings?.transportMode ?? "")-\(settings?.transportPerDay ?? 0)-\(settings?.monthlyTransport ?? 0)-\(settings?.overtimeEnabled ?? false)-\(settings?.lateNightEnabled ?? false)-\(settings?.roundingMode ?? "")-\(settings?.breakThresholdMinutes ?? 0)-\(settings?.breakDurationMinutes ?? 0)-\(shiftData)"
    }
    private var calendarSyncSignature: String {
        shifts.sorted { $0.id.uuidString < $1.id.uuidString }.map {
            "\($0.id)-\($0.date.timeIntervalSince1970)-\($0.start.timeIntervalSince1970)-\($0.end.timeIntervalSince1970)-\($0.breakMinutes)-\($0.kind)-\($0.note)"
        }.joined(separator: "|") + "-t\(calendarTombstones.count)"
    }

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                NavigationStack {
                    DashboardView(
                        openSettings: { activeSheet = .settings },
                        openPayroll: {
                            shiftShowsPayroll = true
                            selectedTab = .shifts
                        },
                        openShiftCalendar: {
                            shiftShowsPayroll = false
                            selectedTab = .shifts
                        },
                        openDailyReport: {
                            selectedTab = .memos
                            shouldOpenDailyReport = true
                        },
                        openDailyReportTemplate: {
                            activeSheet = .dailyReportTemplate
                        }
                    )
                }
                .tabItem { Label("今日", systemImage: "sun.max.fill") }
                .tag(AppTab.today)

                NavigationStack {
                    ShiftHomeView(openSettings: { activeSheet = .settings }, showsPayroll: $shiftShowsPayroll)
                }
                .tabItem { Label("シフト", systemImage: "calendar") }
                .tag(AppTab.shifts)

                NavigationStack {
                    MemoHomeView(openSettings: { activeSheet = .settings }, shouldOpenDailyReport: $shouldOpenDailyReport)
                }
                .tabItem { Label("メモ", systemImage: "note.text") }
                .tag(AppTab.memos)

                NavigationStack {
                    CalculatorHomeView(openSettings: { activeSheet = .settings })
                }
                .tabItem { Label("電卓", systemImage: "calculator") }
                .tag(AppTab.calculator)

                NavigationStack {
                    AIHomeView(speech: speechCapture, openSettings: { activeSheet = .settings })
                }
                .tabItem { Label("AI接客", systemImage: "sparkles") }
                .tag(AppTab.salesAI)
            }
            .tint(Color(red: 0.20, green: 0.38, blue: 0.82))

            if !isLocked {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Group {
                            if speechCapture.isRecording {
                                Button { speechCapture.stop() } label: {
                                    Label("\(speechCapture.recordingPurpose?.title ?? "音声")録音中・停止", systemImage: "stop.circle.fill")
                                        .font(.headline)
                                        .frame(minHeight: 56)
                                        .padding(.horizontal, 18)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.primary)
                                .adaptiveLiquidGlass(in: Capsule())
                                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                            } else {
                                Button { activeSheet = .quickMemo } label: {
                                    Label("クイックメモ", systemImage: "square.and.pencil")
                                        .font(.headline)
                                        .frame(minHeight: 56)
                                        .padding(.horizontal, 18)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.primary)
                                .adaptiveLiquidGlass(in: Capsule())
                                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                            }
                        }
                        .padding(.trailing, 22)
                        .padding(.bottom, 82)
                    }
                }
                .allowsHitTesting(true)
            }

            if isLocked {
                AppLockView(message: lockMessage, unlock: {
                    Task { await authenticateAndUnlock() }
                }, openSettings: { activeSheet = .settings })
                .transition(.opacity)
                .zIndex(1)
            }
        }
        .task {
            guard !hasBootstrapped else { return }
            if paySettings.isEmpty {
                modelContext.insert(PaySettings())
                try? modelContext.save()
                activeSheet = .settings
            } else if settings?.isInitialSetupComplete == false {
                activeSheet = .settings
            } else if settings?.appLockEnabled == true {
                await authenticateAndUnlock()
            }
            seedShiftTemplatesIfNeeded()
            seedPhrasesIfNeeded()
            seedMemoTemplatesIfNeeded()
            archiveExpiredCustomerMemos()
            WidgetDataStore.refresh(shifts: shifts, settings: settings)
            hasBootstrapped = true
            if settings?.isInitialSetupComplete == true, settings?.calendarAutoSyncEnabled == true {
                await synchronizeCalendar()
            }
        }
        .task(id: hasBootstrapped) {
            guard hasBootstrapped else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60 * 60 * 1_000_000_000)
                guard !Task.isCancelled else { break }
                archiveExpiredCustomerMemos()
            }
        }
        .sheet(item: $activeSheet) { route in
            switch route {
            case .settings:
                if let settings {
                    SettingsView(settings: settings, calendarSyncMessage: calendarSyncError)
                        .presentationDetents([.large])
                        .presentationDragIndicator(settings.isInitialSetupComplete ? .visible : .hidden)
                        .interactiveDismissDisabled(!settings.isInitialSetupComplete)
                }
            case .quickMemo:
                QuickMemoComposer()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            case .dailyReportTemplate:
                if let settings {
                    DailyReportTemplateEditor(settings: settings)
                        .presentationDetents([.large])
                        .presentationDragIndicator(.visible)
                }
            }
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            if hasBootstrapped, settings?.appLockEnabled == true {
                if newPhase == .background {
                    isLocked = true
                } else if newPhase == .active, oldPhase == .background {
                    Task { await authenticateAndUnlock() }
                }
            }
            if hasBootstrapped, newPhase == .active, settings?.isInitialSetupComplete == true,
               settings?.calendarAutoSyncEnabled == true {
                Task { await synchronizeCalendar() }
            }
        }
        .onChange(of: settings?.isInitialSetupComplete) { _, isComplete in
            guard hasBootstrapped, isComplete == true, settings?.calendarAutoSyncEnabled == true else { return }
            Task { await synchronizeCalendar() }
        }
        .onChange(of: settings?.appLockEnabled) { _, enabled in
            if enabled == false { isLocked = false }
        }
        .onChange(of: widgetSignature) { _, _ in
            WidgetDataStore.refresh(shifts: shifts, settings: settings)
        }
        .task(id: "\(hasBootstrapped)-\(settings?.isInitialSetupComplete ?? false)-\(settings?.calendarAutoSyncEnabled ?? false)-\(calendarSyncSignature)") {
            guard hasBootstrapped, settings?.isInitialSetupComplete == true,
                  settings?.calendarAutoSyncEnabled == true else { return }
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            await synchronizeCalendar()
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in
            guard hasBootstrapped, settings?.isInitialSetupComplete == true,
                  settings?.calendarAutoSyncEnabled == true else { return }
            Task { await synchronizeCalendar() }
        }
    }

    @MainActor
    private func authenticateAndUnlock() async {
        guard !isAuthenticating else { return }
        guard settings?.appLockEnabled == true else {
            isLocked = false
            return
        }
        isAuthenticating = true
        defer { isAuthenticating = false }
        isLocked = true
        lockMessage = nil
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            lockMessage = "Touch IDまたは端末パスコードを設定してください。設定画面からロックをOFFにできます。"
            return
        }
        do {
            if try await context.evaluatePolicy(.deviceOwnerAuthentication,
                                               localizedReason: "ノジマワークの個人メモを保護します") {
                isLocked = false
                lockMessage = nil
            }
        } catch {
            lockMessage = "認証できませんでした。もう一度お試しください。"
        }
    }

    @MainActor
    private func synchronizeCalendar() async {
        guard !isCalendarSyncing, settings?.isInitialSetupComplete == true,
              settings?.calendarAutoSyncEnabled == true else { return }
        isCalendarSyncing = true
        defer { isCalendarSyncing = false }
        do {
            _ = try await CalendarSyncService.synchronize(shifts: shifts, tombstones: calendarTombstones,
                                                         settings: settings, modelContext: modelContext)
            settings?.calendarLastSyncedAt = .now
            calendarSyncError = nil
            try modelContext.save()
        } catch CalendarSyncService.CalendarSyncError.syncInProgress {
            return
        } catch {
            calendarSyncError = error.localizedDescription
        }
    }

    private func seedShiftTemplatesIfNeeded() {
        guard !didSeedShiftTemplates else { return }
        if !shiftTemplates.isEmpty { didSeedShiftTemplates = true; return }
        let initial: [(String, Int, Int, Int)] = [
            ("月曜", 2, 15 * 60, 20 * 60 + 30),
            ("水曜", 4, 15 * 60, 20 * 60 + 30),
            ("木曜", 5, 15 * 60, 20 * 60 + 30),
            ("土曜", 7, 11 * 60, 20 * 60 + 30),
            ("日曜", 1, 9 * 60 + 30, 19 * 60)
        ]
        initial.forEach { modelContext.insert(ShiftTemplate(title: $0.0, weekday: $0.1, startMinute: $0.2, endMinute: $0.3)) }
        try? modelContext.save()
        didSeedShiftTemplates = true
    }

    private func seedPhrasesIfNeeded() {
        guard !didSeedOfflinePhrases else { return }
        if !phrases.isEmpty { didSeedOfflinePhrases = true; return }
        let initial = [
            ("希望の確認", "お使いになる人数やサイズ感を伺ってもよろしいですか？"),
            ("価格の相談", "ご希望に近づける方法があるか確認してまいります。"),
            ("在庫の確認", "在庫状況を確認してご案内します。"),
            ("納期の確認", "お届け時期を確認してご案内します。")
        ]
        for (index, item) in initial.enumerated() {
            modelContext.insert(Phrase(scene: item.0, text: item.1, order: index))
        }
        try? modelContext.save()
        didSeedOfflinePhrases = true
    }

    private func seedMemoTemplatesIfNeeded() {
        guard !didSeedMemoTemplates else { return }
        if !memoTemplates.isEmpty { didSeedMemoTemplates = true; return }
        let initial = [
            ("電話対応", "【電話対応】\n日時：\n内容：\n対応：\n引き継ぎ："),
            ("引き継ぎ", "【引き継ぎ】\nお客様・案件：\n状況：\n次の対応："),
            ("日報の下書き", "【日報下書き】\n対応件数：\n主な対応：\n共有事項：")
        ]
        for item in initial { modelContext.insert(MemoTemplate(title: item.0, body: item.1)) }
        try? modelContext.save()
        didSeedMemoTemplates = true
    }

    private func archiveExpiredCustomerMemos() {
        let now = Date.now
        let retention = max(1, settings?.customerMemoRetentionDays ?? 7)
        for memo in customerMemos {
            if memo.status == "完了", memo.archivedAt == nil,
               let completedAt = memo.completedAt,
               completedAt.addingTimeInterval(24 * 60 * 60) <= now {
                LocalNotificationScheduler.cancelCustomerReminder(id: memo.id)
                memo.archivedAt = now
            }
            if let archivedAt = memo.archivedAt,
               archivedAt.addingTimeInterval(Double(retention) * 24 * 60 * 60) <= now {
                LocalNotificationScheduler.cancelCustomerReminder(id: memo.id)
                modelContext.delete(memo)
            }
        }
        try? modelContext.save()
    }
}

private struct AppLockView: View {
    let message: String?
    let unlock: () -> Void
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "touchid")
                .font(.system(size: 62))
                .foregroundStyle(.tint)
            Text("ノジマワーク").font(.largeTitle.bold())
            Text("Touch IDまたは端末パスコードでロックを解除")
                .font(.title3).multilineTextAlignment(.center)
            if let message {
                Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button(action: unlock) {
                Label("Touch IDでロック解除", systemImage: "lock.open.fill")
                    .frame(maxWidth: 360, minHeight: 56)
            }
            .buttonStyle(.borderedProminent)
            Button("設定を開く", action: openSettings).font(.subheadline)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .ignoresSafeArea()
    }
}
