import Foundation

struct AppSettings: Codable, Equatable {
    var endpoint = "http://127.0.0.1:35673/v1/audio/transcriptions"
    var apiKey = "qwen3-asr-local"
    var model = "mlx-community/Qwen3-ASR-0.6B-4bit"
    var language = "auto"
    var prompt = ""
    var responseFormat = "json"
}

struct Segment: Codable, Identifiable, Hashable {
    var id = UUID()
    var start: Double
    var end: Double
    var text: String

    enum CodingKeys: String, CodingKey { case start, end, text }
    init(start: Double, end: Double, text: String) { self.start = start; self.end = end; self.text = text }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        start = try c.decodeIfPresent(Double.self, forKey: .start) ?? 0
        end = try c.decodeIfPresent(Double.self, forKey: .end) ?? start
        text = try c.decode(String.self, forKey: .text)
    }
}

struct Transcript: Codable, Identifiable, Hashable {
    var id = UUID()
    var createdAt = Date()
    var fileName: String
    var text: String
    var language: String?
    var duration: Double?
    var segments: [Segment]
}

struct APITranscript: Decodable {
    var text: String
    var language: String?
    var duration: Double?
    var segments: [Segment]?
}

enum AppError: LocalizedError {
    case invalidEndpoint, noAudio, badResponse(Int, String), invalidData, recording(String)
    var errorDescription: String? {
        switch self {
        case .invalidEndpoint: "服务地址无效"
        case .noAudio: "请先导入或录制音频"
        case let .badResponse(code, message): "服务返回错误（HTTP \(code)）：\(message)"
        case .invalidData: "无法解析服务响应，请确认接口兼容 OpenAI 音频转写格式"
        case let .recording(message): "录音失败：\(message)"
        }
    }
}
