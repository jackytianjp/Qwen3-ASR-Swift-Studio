import Foundation

@MainActor final class LocalServiceManager: ObservableObject {
    enum State: Equatable {
        case starting, installing, ready, failed(String), stopped
        var label: String {
            switch self { case .starting: "正在启动本地服务…"; case .installing: "首次初始化推理引擎…"; case .ready: "本地服务已就绪 · 35673"; case let .failed(s): "服务异常：\(s)"; case .stopped: "服务已停止" }
        }
        var ready: Bool { self == .ready }
    }
    @Published private(set) var state: State = .starting
    private var process: Process?
    private var monitorTask: Task<Void, Never>?
    private let port = 35673

    func start() {
        guard process == nil else { return }
        state = .starting
        monitorTask = Task { await launchAndMonitor() }
    }
    func restart() { stop(); start() }
    func stop() {
        monitorTask?.cancel(); monitorTask = nil
        if let process, process.isRunning { process.terminate() }
        process = nil; state = .stopped
    }

    private func launchAndMonitor() async {
        if await isHealthy() { state = .ready; return }
        let installedScript = Bundle.main.resourceURL?.appendingPathComponent("bootstrap.zsh")
        let developmentScript = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Sources/Qwen3ASRStudio/Resources/bootstrap.zsh")
        guard let script = [installedScript, developmentScript].compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { state = .failed("应用资源不完整"); return }
        do {
            let support = try Self.supportDirectory()
            let logURL = support.appendingPathComponent("service.log")
            FileManager.default.createFile(atPath: logURL.path, contents: nil)
            let log = try FileHandle(forWritingTo: logURL)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = [script.path, support.path, String(port)]
            process.standardOutput = log; process.standardError = log
            process.terminationHandler = { [weak self] process in
                Task { @MainActor in
                    guard let self, !Task.isCancelled, !self.state.ready else { return }
                    self.state = .failed("进程退出（代码 \(process.terminationStatus)），日志：\(logURL.path)")
                }
            }
            try process.run(); self.process = process; state = .installing
            for _ in 0..<600 {
                if Task.isCancelled { return }
                if await isHealthy() { state = .ready; return }
                if !process.isRunning { return }
                try? await Task.sleep(for: .seconds(1))
            }
            state = .failed("启动超时，请查看 \(logURL.path)")
        } catch { state = .failed(error.localizedDescription) }
    }
    private func isHealthy() async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return false }
        var request = URLRequest(url: url); request.timeoutInterval = 1
        request.setValue("Bearer qwen3-asr-local", forHTTPHeaderField: "Authorization")
        guard let (_, response) = try? await URLSession.shared.data(for: request), let http = response as? HTTPURLResponse else { return false }
        return (200..<500).contains(http.statusCode)
    }
    private static func supportDirectory() throws -> URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Qwen3ASRStudio", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
    deinit { if let process, process.isRunning { process.terminate() } }
}
