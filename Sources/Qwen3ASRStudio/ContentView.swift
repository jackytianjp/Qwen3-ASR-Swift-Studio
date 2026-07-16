import AppKit
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(selection: $store.selectedID) {
                    Section("转写历史") {
                        ForEach(store.history) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.fileName).fontWeight(.medium).lineLimit(1)
                                Text(item.createdAt, style: .relative).font(.caption).foregroundStyle(.secondary)
                            }.tag(item.id)
                        }
                    }
                }
                HStack {
                    Button(role: .destructive, action: store.deleteSelected) { Image(systemName: "trash") }.disabled(store.selected == nil)
                    Spacer()
                    Text("\(store.history.count) 条").font(.caption).foregroundStyle(.secondary)
                }.padding(10)
            }.navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            VStack(spacing: 0) {
                actionBar
                Divider()
                if let item = store.selected { transcriptView(item) } else { emptyView }
                Divider()
                statusBar
            }
        }
        .alert("发生错误", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("好") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "未知错误") }
        .sheet(isPresented: $store.showsLiveTranscription) { LiveTranscriptionView().environmentObject(store) }
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button(action: store.importAudio) { Label("导入音频", systemImage: "waveform.badge.plus") }
            Button(action: store.toggleRecording) { Label(store.isRecording ? "停止录音" : "录音", systemImage: store.isRecording ? "stop.circle.fill" : "mic.circle") }.tint(store.isRecording ? .red : .accentColor)
            Button { store.showsLiveTranscription = true } label: { Label("实时转写", systemImage: "captions.bubble") }
            if let url = store.audioURL { Text(url.lastPathComponent).lineLimit(1).foregroundStyle(.secondary) }
            Spacer()
            Button(action: store.transcribe) { Label("开始转写", systemImage: "sparkles") }.buttonStyle(.borderedProminent).disabled(store.audioURL == nil || store.isBusy || store.isRecording || !store.localService.state.ready)
        }.padding(12)
    }

    private func transcriptView(_ item: Transcript) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading) {
                    Text(item.fileName).font(.title2).bold()
                    HStack { if let l = item.language { Text("语言：\(l)") }; if let d = item.duration { Text(String(format: "时长：%.1f 秒", d)) } }.font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu("导出") { Button("纯文本 (.txt)") { store.export("txt") }; Button("字幕 (.srt)") { store.export("srt") }; Button("完整数据 (.json)") { store.export("json") } }
            }.padding()
            Divider()
            ScrollView {
                if item.segments.isEmpty { Text(item.text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(20) }
                else { LazyVStack(alignment: .leading, spacing: 14) { ForEach(item.segments) { segment in HStack(alignment: .top) { Text(time(segment.start)).monospacedDigit().foregroundStyle(.secondary).frame(width: 64, alignment: .trailing); Text(segment.text).textSelection(.enabled); Spacer() } } }.padding(20) }
            }
        }
    }

    private var emptyView: some View {
        ContentUnavailableView("准备转写", systemImage: "waveform", description: Text("导入音频或点击录音，然后连接 Qwen3-ASR 服务开始转写。\n支持 WAV、MP3、M4A、FLAC、OGG 和视频文件。"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private var statusBar: some View { VStack(spacing: 3) { if store.isBusy { HStack(spacing: 8) { ProgressView(value: store.transcriptionProgress, total: 1).progressViewStyle(.linear); Text(String(format: "%.1f%%", store.transcriptionProgress * 100)).monospacedDigit().frame(width: 48, alignment: .trailing) } }; HStack { if !store.localService.state.ready { ProgressView().controlSize(.small) }; Text(store.progressText); Spacer(); Text(store.localService.state.label).foregroundStyle(store.localService.state.ready ? .green : .secondary); if case .failed = store.localService.state { Button("重试") { store.localService.restart() }.buttonStyle(.plain) } } }.font(.caption).padding(.horizontal, 12).padding(.vertical, 5).frame(minHeight: store.isBusy ? 52 : 30) }
    private func time(_ seconds: Double) -> String { String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}

struct LiveTranscriptionView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        LiveTranscriptionPanel(live: store.live, settings: store.settings, serviceReady: store.localService.state.ready)
    }
}

private struct LiveTranscriptionPanel: View {
    @ObservedObject var live: LiveTranscriber
    let settings: AppSettings
    let serviceReady: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("实时转写").font(.title2).bold()
                Spacer()
                Picker("音频来源", selection: $live.source) { ForEach(LiveAudioSource.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).frame(width: 230).disabled(live.isRunning)
                Button(live.isRunning ? "停止" : (live.isFinalizing ? "正在收尾…" : "开始")) { live.isRunning ? live.stop() : live.start(settings: settings) }.buttonStyle(.borderedProminent).tint(live.isRunning ? .red : .accentColor).disabled(!serviceReady || live.isFinalizing)
            }.padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(live.text.isEmpty && live.draftText.isEmpty ? "识别到的文字会实时显示在这里…" : live.text).foregroundStyle(live.text.isEmpty ? .secondary : .primary).textSelection(.enabled)
                    if !live.draftText.isEmpty { Text(live.draftText).foregroundStyle(.secondary).italic().textSelection(.enabled); Text("临时尾句，正在等待上下文确认").font(.caption2).foregroundStyle(.tertiary) }
                }.frame(maxWidth: .infinity, alignment: .topLeading).padding(20)
            }.background(.background)
            Divider()
            HStack {
                if live.isRunning || live.isFinalizing { ProgressView().controlSize(.small) }
                Text(live.status).foregroundStyle(.secondary)
                Text("· \(live.refinementStatus)").foregroundStyle(.secondary)
                Spacer()
                Button("清空") { live.text = ""; live.draftText = "" }.disabled(live.text.isEmpty && live.draftText.isEmpty)
                Button("复制") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(live.text + live.draftText, forType: .string) }.disabled(live.text.isEmpty && live.draftText.isEmpty)
                Button("完成") { if live.isRunning { live.stop() } else { dismiss() } }.disabled(live.isFinalizing)
            }.font(.caption).padding(12)
        }.frame(minWidth: 760, minHeight: 520)
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        Form {
            Section("Qwen3-ASR 服务") {
                LabeledContent("本地地址", value: "127.0.0.1:35673")
                LabeledContent("状态", value: store.localService.state.label)
                TextField("模型", text: $store.settings.model)
                Button("重启本地服务") { store.localService.restart() }
            }
            Section("识别选项") {
                Picker("语言", selection: $store.settings.language) { Text("自动检测").tag("auto"); Text("中文").tag("zh"); Text("英语").tag("en"); Text("日语").tag("ja"); Text("韩语").tag("ko") }
                TextField("上下文提示词（可选）", text: $store.settings.prompt, axis: .vertical).lineLimit(3)
                Picker("响应格式", selection: $store.settings.responseFormat) { Text("快速 JSON（推荐）").tag("json"); Text("精确时间轴（较慢，需额外模型）").tag("verbose_json") }
            }
            Text("服务由应用自动管理并只监听本机。首次启动会初始化 MLX 推理运行时；首次转写会下载所选模型，之后使用本机缓存。").font(.caption).foregroundStyle(.secondary)
        }.formStyle(.grouped).padding()
    }
}
