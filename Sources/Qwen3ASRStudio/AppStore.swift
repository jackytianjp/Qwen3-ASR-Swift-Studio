import AppKit
import Foundation
import UniformTypeIdentifiers

@MainActor final class AppStore: ObservableObject {
    @Published var settings: AppSettings { didSet { saveSettings() } }
    @Published var audioURL: URL?
    @Published var history: [Transcript] = [] { didSet { saveHistory() } }
    @Published var selectedID: Transcript.ID?
    @Published var isBusy = false
    @Published var transcriptionProgress = 0.0
    @Published var progressText = "就绪"
    @Published var errorMessage: String?
    @Published var isRecording = false
    let localService = LocalServiceManager()
    let live = LiveTranscriber()
    @Published var showsLiveTranscription = false
    private let recorder = AudioRecorder()
    private let defaults = UserDefaults.standard

    init() {
        settings = (defaults.data(forKey: "settings").flatMap { try? JSONDecoder().decode(AppSettings.self, from: $0) }) ?? AppSettings()
        settings.endpoint = "http://127.0.0.1:35673/v1/audio/transcriptions"
        settings.apiKey = "qwen3-asr-local"
        // Fast desktop defaults. verbose_json loads the separate forced-aligner
        // model and is intentionally opt-in from Settings.
        if settings.model == "Qwen/Qwen3-ASR-0.6B" { settings.model = "mlx-community/Qwen3-ASR-0.6B-4bit" }
        if settings.responseFormat == "verbose_json" { settings.responseFormat = "json" }
        history = (defaults.data(forKey: "history").flatMap { try? JSONDecoder().decode([Transcript].self, from: $0) }) ?? []
        selectedID = history.first?.id
        localService.start()
    }
    var selected: Transcript? { history.first { $0.id == selectedID } }
    func saveSettings() { if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: "settings") } }
    func saveHistory() { if let data = try? JSONEncoder().encode(Array(history.prefix(100))) { defaults.set(data, forKey: "history") } }

    func importAudio() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.audio, .movie, UTType(filenameExtension: "flac")!]
        if panel.runModal() == .OK { audioURL = panel.url; progressText = "已选择 \(panel.url?.lastPathComponent ?? "音频")" }
    }
    func toggleRecording() {
        if isRecording { recorder.stop(); isRecording = false; progressText = "录音完成，可以开始转写"; return }
        Task { do { audioURL = try await recorder.start(); isRecording = true; progressText = "正在录音…" } catch { show(error) } }
    }
    func transcribe() {
        guard let audioURL else { show(AppError.noAudio); return }
        guard localService.state.ready else { show(AppError.recording("本地服务尚未就绪，请等待底部状态变为已就绪")); return }
        isBusy = true; transcriptionProgress = 0; progressText = "正在上传并转写…"; errorMessage = nil
        let settings = settings
        Task {
            defer { isBusy = false }
            do {
                let result = try await TranscriptionClient().transcribe(file: audioURL, settings: settings) { [weak self] value in
                    self?.transcriptionProgress = value
                    self?.progressText = String(format: "正在转写 %.1f%%", value * 100)
                }
                let item = Transcript(fileName: audioURL.lastPathComponent, text: result.text, language: result.language, duration: result.duration, segments: result.segments ?? [])
                history.insert(item, at: 0); selectedID = item.id; transcriptionProgress = 1; progressText = "转写完成 100.0%"
            } catch { show(error); progressText = "转写失败" }
        }
    }
    func deleteSelected() { history.removeAll { $0.id == selectedID }; selectedID = history.first?.id }
    func clearHistory() { history.removeAll(); selectedID = nil }
    func export(_ format: String) {
        guard let selected else { return }
        let panel = NSSavePanel(); panel.nameFieldStringValue = selected.fileName + "." + format
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let output: String
            if format == "srt" { output = Self.srt(selected) }
            else if format == "json" { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; try encoder.encode(selected).write(to: url); return }
            else { output = selected.text }
            try output.write(to: url, atomically: true, encoding: .utf8)
        } catch { show(error) }
    }
    func show(_ error: Error) { errorMessage = error.localizedDescription }
    static func srt(_ transcript: Transcript) -> String {
        let segments = transcript.segments.isEmpty ? [Segment(start: 0, end: transcript.duration ?? 0, text: transcript.text)] : transcript.segments
        return segments.enumerated().map { i, s in "\(i + 1)\n\(timestamp(s.start)) --> \(timestamp(s.end))\n\(s.text.trimmingCharacters(in: .whitespacesAndNewlines))\n" }.joined(separator: "\n")
    }
    static func timestamp(_ seconds: Double) -> String {
        let ms = max(0, Int((seconds * 1000).rounded())); return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, (ms / 60_000) % 60, (ms / 1000) % 60, ms % 1000)
    }
}
