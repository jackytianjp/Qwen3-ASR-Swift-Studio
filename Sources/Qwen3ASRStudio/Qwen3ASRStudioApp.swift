import SwiftUI

@main
struct Qwen3ASRStudioApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup("Qwen3-ASR Studio") {
            ContentView().environmentObject(store)
                .frame(minWidth: 940, minHeight: 640)
        }
        .defaultSize(width: 1180, height: 760)
        Settings { SettingsView().environmentObject(store).frame(width: 560, height: 400) }
        .commands {
            CommandGroup(after: .newItem) {
                Button("导入音频…") { store.importAudio() }.keyboardShortcut("o")
                Button("开始/停止录音") { store.toggleRecording() }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}
