import SwiftUI
import SwiftData

@main
struct NojimaWorkApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: [
            Shift.self,
            PaySettings.self,
            CustomerMemo.self,
            FreeMemo.self,
            MemoTemplate.self,
            CalcSheet.self,
            CalcColumn.self,
            CalcRow.self,
            Phrase.self,
            PresetAmount.self,
            ShiftTemplate.self,
            CalendarSyncTombstone.self
        ])
    }
}
