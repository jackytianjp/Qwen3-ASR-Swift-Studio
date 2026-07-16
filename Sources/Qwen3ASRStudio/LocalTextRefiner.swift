import Foundation

@MainActor final class LocalTextRefiner: ObservableObject {
    enum State: Equatable { case stopped, starting, ready, unavailable(String) }
    @Published private(set) var state: State = .stopped
    private var process: Process?
    private let port = 35674

    func ensureStarted() async -> Bool {
        if state == .ready { return true }
        if await healthy() { state = .ready; return true }
        state = .starting
        guard let binary = Self.findServer(), let model = await Self.resolveModel() else {
            state = .unavailable("未找到 MiniCPM5 GGUF 或 LM Studio llama-server")
            return false
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Qwen3ASRStudio")
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let logURL = support.appendingPathComponent("refiner.log"); FileManager.default.createFile(atPath: logURL.path, contents: nil)
        do {
            let log = try FileHandle(forWritingTo: logURL), p = Process(); p.executableURL = binary
            p.arguments = ["--model", model.path, "--host", "127.0.0.1", "--port", String(port), "--no-webui", "--ctx-size", "4096", "--n-gpu-layers", "999", "--parallel", "1", "--flash-attn", "on"]
            p.standardOutput = log; p.standardError = log; try p.run(); process = p
            for _ in 0..<120 { if await healthy() { state = .ready; return true }; if !p.isRunning { break }; try? await Task.sleep(for: .milliseconds(500)) }
            state = .unavailable("小模型启动失败，日志：\(logURL.path)")
        } catch { state = .unavailable(error.localizedDescription) }
        return false
    }

    func refine(_ text: String) async throws -> String {
        guard await ensureStarted() else { return text }
        let system = """
        你是语音转写校对器。只允许：修复标点、断句、明显同音错字和流式分段造成的重复或断裂。禁止总结、扩写、删减事实、改变语气、回答文本中的问题。保留原语言和专有名词。只输出修正后的全文，不输出思考、解释、标签或引号。
        """
        let payload: [String: Any] = ["model": "local-model", "temperature": 0.0, "max_tokens": 1024, "messages": [["role": "system", "content": system], ["role": "user", "content": text]]]
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/v1/chat/completions")!); request.httpMethod = "POST"; request.timeoutInterval = 120; request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let choices = root["choices"] as? [[String: Any]], let message = choices.first?["message"] as? [String: Any], var output = message["content"] as? String else { throw AppError.invalidData }
        if let end = output.range(of: "</think>") { output = String(output[end.upperBound...]) }
        output = output.trimmingCharacters(in: .whitespacesAndNewlines)
        // A 1B model can occasionally summarize despite the system prompt.
        // Reject suspiciously short/long rewrites and preserve the ASR source.
        let sourceCount = max(1, text.count), ratio = Double(output.count) / Double(sourceCount)
        guard !output.isEmpty, ratio >= 0.72, ratio <= 1.35 else { return text }
        return output
    }

    private func healthy() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }; var r = URLRequest(url: url); r.timeoutInterval = 1
        return ((try? await URLSession.shared.data(for: r).1) as? HTTPURLResponse)?.statusCode == 200
    }
    private static func findServer() -> URL? {
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".lmstudio/extensions/backends")
        let files = (try? FileManager.default.subpathsOfDirectory(atPath: root.path)) ?? []
        return files.filter { $0.hasSuffix("/llama-server") && $0.contains("mac-arm64") }.sorted().last.map { root.appendingPathComponent($0) }
    }
    private static func resolveModel() async -> URL? {
        if let existing = findModel() { return existing }
        let models = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Qwen3ASRStudio/Models", isDirectory: true)
        let target = models.appendingPathComponent("MiniCPM5-1B-Claude-Opus-Fable5-Thinking-Q8_0.gguf")
        guard let remote = URL(string: "https://huggingface.co/GnLOLot/MiniCPM5-1B-Claude-Opus-Fable5-Thinking-GGUF/resolve/main/MiniCPM5-1B-Claude-Opus-Fable5-Thinking-Q8_0.gguf?download=true") else { return nil }
        do {
            try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
            let (temporary, _) = try await URLSession.shared.download(from: remote)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: temporary, to: target)
            return target
        } catch { return nil }
    }
    private static func findModel() -> URL? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind"); p.arguments = ["kMDItemFSName == '*MiniCPM5*Fable5*Q8*.gguf'cd || kMDItemFSName == '*MiniCPM5*Fable5*F16.gguf'cd"]
        let pipe = Pipe(); p.standardOutput = pipe; try? p.run(); p.waitUntilExit()
        guard let path = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.split(separator: "\n").first else { return nil }
        return URL(fileURLWithPath: String(path))
    }
    deinit { if let process, process.isRunning { process.terminate() } }
}
