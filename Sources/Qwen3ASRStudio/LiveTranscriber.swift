import AVFoundation
import CoreMedia
import Foundation
import ScreenCaptureKit

enum LiveAudioSource: String, CaseIterable, Identifiable {
    case microphone = "麦克风"
    case system = "系统音频"
    var id: String { rawValue }
}

final class PCMChunker: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Int16] = []
    private let chunkSamples = 16_000 * 4
    var onChunk: @Sendable (URL) -> Void = { _ in }

    func append(_ values: UnsafePointer<Float>, count: Int, sampleRate: Double) {
        guard count > 0, sampleRate > 0 else { return }
        let step = sampleRate / 16_000
        var converted: [Int16] = []; converted.reserveCapacity(Int(Double(count) / step) + 1)
        var position = 0.0
        while Int(position) < count {
            let value = max(-1, min(1, values[Int(position)]))
            converted.append(Int16(value * Float(Int16.max)))
            position += step
        }
        lock.lock(); samples.append(contentsOf: converted)
        var chunks: [[Int16]] = []
        while samples.count >= chunkSamples { chunks.append(Array(samples.prefix(chunkSamples))); samples.removeFirst(chunkSamples) }
        lock.unlock()
        chunks.forEach(write)
    }
    func flush() {
        lock.lock(); let tail = samples; samples.removeAll(); lock.unlock()
        if !tail.isEmpty { write(tail) }
    }
    private func write(_ pcm: [Int16]) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qwen-live-\(UUID().uuidString).wav")
        var data = Data(); let byteCount = UInt32(pcm.count * 2)
        func ascii(_ s: String) { data.append(s.data(using: .ascii)!) }
        func u16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        func u32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        ascii("RIFF"); u32(36 + byteCount); ascii("WAVEfmt "); u32(16); u16(1); u16(1); u32(16_000); u32(32_000); u16(2); u16(16); ascii("data"); u32(byteCount)
        pcm.withUnsafeBytes { data.append(contentsOf: $0) }
        do { try data.write(to: url); onChunk(url) } catch { try? FileManager.default.removeItem(at: url) }
    }
}

final class SystemAudioOutput: NSObject, SCStreamOutput, @unchecked Sendable {
    let chunker: PCMChunker
    init(_ chunker: PCMChunker) { self.chunker = chunker }
    func stream(_ stream: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, buffer.isValid, let desc = buffer.formatDescription else { return }
        let format = AVAudioFormat(cmAudioFormatDescription: desc)
        var retained: CMBlockBuffer?
        var needed = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(buffer, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &retained)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: MemoryLayout<AudioBufferList>.alignment); defer { raw.deallocate() }
        let abl = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(buffer, bufferListSizeNeededOut: nil, bufferListOut: abl, bufferListSize: needed, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &retained) == noErr else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(abl)
        guard let first = buffers.first, let bytes = first.mData else { return }
        let count = Int(first.mDataByteSize) / MemoryLayout<Float>.size
        chunker.append(bytes.assumingMemoryBound(to: Float.self), count: count, sampleRate: format.sampleRate)
    }
}

@MainActor final class LiveTranscriber: ObservableObject {
    @Published var source: LiveAudioSource = .microphone
    @Published var isRunning = false
    @Published var isFinalizing = false
    @Published var text = ""
    @Published var draftText = ""
    @Published var refinementStatus = "上下文修补待机"
    @Published var status = "准备就绪"
    @Published var progress = 0.0
    private var engine: AVAudioEngine?
    private var stream: SCStream?
    private var systemOutput: SystemAudioOutput?
    private var worker: Task<Void, Never>?
    private var continuation: AsyncStream<URL>.Continuation?
    private let chunker = PCMChunker()
    private let refiner = LocalTextRefiner()
    private var lastStableRaw = ""
    private var refinementTask: Task<Void, Never>?

    private struct StreamReply: Decodable { var stream_id: String?; var text: String; var stable_text: String? }

    func start(settings: AppSettings) {
        guard !isRunning else { return }
        text = ""; draftText = ""; progress = 0; status = "正在启动…"
        var streamContinuation: AsyncStream<URL>.Continuation!
        let sequence = AsyncStream<URL> { streamContinuation = $0 }
        let outputContinuation = streamContinuation!
        self.continuation = outputContinuation
        // AsyncStream.Continuation is thread-safe. Yield directly so stop() can
        // enqueue the final partial frame before closing the sequence.
        chunker.onChunk = { url in outputContinuation.yield(url) }
        worker = Task { [weak self] in
            guard let self else { return }
            do {
                let id = try await self.startStream(settings)
                for await url in sequence {
                    guard !Task.isCancelled else { break }
                    self.status = "流式识别中…"; self.progress = 0.5
                    let reply = try await self.feedStream(id, wav: url, settings: settings)
                    let stable = reply.stable_text ?? ""
                    self.scheduleRefinement(stable)
                    self.draftText = reply.text.hasPrefix(stable) ? String(reply.text.dropFirst(stable.count)) : reply.text
                    self.status = self.draftText.isEmpty ? "正在监听…" : "正在确认尾句与标点…"
                    self.progress = 1
                    try? FileManager.default.removeItem(at: url)
                }
                if !Task.isCancelled {
                    self.status = "正在利用预留上下文完成最后一句…"
                    let final = try await self.finishStream(id, settings: settings)
                    self.draftText = ""
                    await self.refineFinal(final.text)
                    self.status = "收尾完成"; self.isFinalizing = false
                }
            } catch { self.status = "实时识别失败：\(error.localizedDescription)"; self.isFinalizing = false }
        }
        Task { do { if source == .microphone { try await startMicrophone() } else { try await startSystemAudio() }; isRunning = true; status = "正在监听…" } catch { status = error.localizedDescription; stop() } }
    }
    func stop() {
        engine?.inputNode.removeTap(onBus: 0); engine?.stop(); engine = nil
        if let stream { Task { try? await stream.stopCapture() } }; stream = nil; systemOutput = nil
        isFinalizing = true; status = "正在提交尾部音频…"
        chunker.flush() // synchronous yield; must happen before finish()
        continuation?.finish(); continuation = nil; isRunning = false
    }
    private func startMicrophone() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw AppError.recording("没有麦克风权限") }
        let engine = AVAudioEngine(), input = engine.inputNode, format = input.outputFormat(forBus: 0)
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [chunker] buffer, _ in
            guard let values = buffer.floatChannelData?[0] else { return }; chunker.append(values, count: Int(buffer.frameLength), sampleRate: format.sampleRate)
        }
        try engine.start(); self.engine = engine
    }
    private func startSystemAudio() async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw AppError.recording("找不到可捕获的显示器") }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let config = SCStreamConfiguration(); config.capturesAudio = true; config.excludesCurrentProcessAudio = true; config.width = 2; config.height = 2; config.minimumFrameInterval = CMTime(seconds: 1, preferredTimescale: 1)
        let output = SystemAudioOutput(chunker), stream = SCStream(filter: filter, configuration: config, delegate: nil)
        try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: DispatchQueue(label: "qwen.system.audio"))
        try await stream.startCapture(); self.systemOutput = output; self.stream = stream
    }
    private func request(_ path: String, method: String = "POST", settings: AppSettings, body: Data) async throws -> StreamReply {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:35673\(path)")!); request.httpMethod = method; request.httpBody = body; request.timeoutInterval = 120
        request.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue(path.hasSuffix("feed") ? "application/octet-stream" : "application/json", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw AppError.badResponse((response as? HTTPURLResponse)?.statusCode ?? 500, String(data: data, encoding: .utf8) ?? "实时服务错误") }
        return try JSONDecoder().decode(StreamReply.self, from: data)
    }
    private func startStream(_ settings: AppSettings) async throws -> String {
        let language: Any = settings.language == "auto" ? NSNull() : settings.language
        let body = try JSONSerialization.data(withJSONObject: ["context": settings.prompt, "language": language])
        guard let id = try await request("/stream/start", settings: settings, body: body).stream_id else { throw AppError.invalidData }; return id
    }
    private func feedStream(_ id: String, wav: URL, settings: AppSettings) async throws -> StreamReply {
        let data = try Data(contentsOf: wav); guard data.count > 44 else { throw AppError.invalidData }
        return try await request("/stream/\(id)/feed", settings: settings, body: Data(data.dropFirst(44)))
    }
    private func finishStream(_ id: String, settings: AppSettings) async throws -> StreamReply { try await request("/stream/\(id)/finish", settings: settings, body: Data("{}".utf8)) }
    private func scheduleRefinement(_ raw: String, immediate: Bool = false) {
        guard !raw.isEmpty, raw != lastStableRaw else { return }; lastStableRaw = raw
        refinementTask?.cancel(); refinementStatus = "等待 MiniCPM5 上下文修补…"
        refinementTask = Task { [weak self] in
            if !immediate { try? await Task.sleep(for: .milliseconds(800)) }
            guard let self, !Task.isCancelled, self.lastStableRaw == raw else { return }
            self.refinementStatus = "MiniCPM5 正在修补标点与断句…"
            do {
                let corrected = try await self.refiner.refine(raw)
                guard !Task.isCancelled, self.lastStableRaw == raw else { return }
                self.text = corrected; self.refinementStatus = "MiniCPM5 修补完成"
            } catch { self.text = raw; self.refinementStatus = "修补失败，保留 ASR 原文"
            }
        }
    }
    private func refineFinal(_ raw: String) async {
        guard !raw.isEmpty else { text = raw; refinementStatus = "没有可修补的文本"; return }
        refinementTask?.cancel(); lastStableRaw = raw; refinementStatus = "MiniCPM5 正在最终修补…"
        do { text = try await refiner.refine(raw); refinementStatus = "MiniCPM5 最终修补完成" }
        catch { text = raw; refinementStatus = "最终修补失败，已保留 ASR 原文" }
    }
}
