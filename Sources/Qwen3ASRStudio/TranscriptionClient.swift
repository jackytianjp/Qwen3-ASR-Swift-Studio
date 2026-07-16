import Foundation

struct TranscriptionClient {
    var session: URLSession = .shared

    func transcribe(file: URL, settings: AppSettings, progress: @MainActor @escaping (Double) -> Void) async throws -> APITranscript {
        guard let endpoint = URL(string: settings.endpoint), ["http", "https"].contains(endpoint.scheme?.lowercased() ?? "") else { throw AppError.invalidEndpoint }
        let boundary = "QwenBoundary-\(UUID().uuidString)"
        guard let base = URL(string: "/transcribe", relativeTo: endpoint)?.absoluteURL else { throw AppError.invalidEndpoint }
        var request = URLRequest(url: base)
        request.httpMethod = "POST"
        request.timeoutInterval = 3600
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        if !settings.apiKey.isEmpty { request.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization") }
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        if settings.responseFormat == "verbose_json" { field("timestamps", "true") }
        if settings.language != "auto", !settings.language.isEmpty { field("language", settings.language) }
        if !settings.prompt.isEmpty { field("prompt", settings.prompt) }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"\(file.lastPathComponent)\"\r\nContent-Type: \(Self.mimeType(file.pathExtension))\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        request.httpBody = body
        await progress(0.0)
        let (responseData, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw AppError.invalidData }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONSerialization.jsonObject(with: responseData) as? [String: Any]).flatMap { $0["error"] as? [String: Any] }?["message"] as? String ?? String(data: responseData.prefix(1000), encoding: .utf8) ?? "未知错误"
            throw AppError.badResponse(http.statusCode, message)
        }
        struct Submission: Decodable { var job_id: String }
        guard let submission = try? JSONDecoder().decode(Submission.self, from: responseData) else { throw AppError.invalidData }
        await progress(0.01)
        struct JobResponse: Decodable { var status: String; var progress: Double?; var result: APITranscript?; var error: String? }
        let jobURL = URL(string: "/jobs/\(submission.job_id)", relativeTo: endpoint)!.absoluteURL
        while !Task.isCancelled {
            var poll = URLRequest(url: jobURL); poll.timeoutInterval = 10
            if !settings.apiKey.isEmpty { poll.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization") }
            let (data, response) = try await session.data(for: poll)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), let job = try? JSONDecoder().decode(JobResponse.self, from: data) else { throw AppError.invalidData }
            await progress(min(1, max(0.01, job.progress ?? 0.01)))
            if job.status == "completed", let result = job.result { await progress(1); return result }
            if job.status == "failed" { throw AppError.badResponse(500, job.error ?? "转写任务失败") }
            try await Task.sleep(for: .milliseconds(250))
        }
        throw CancellationError()
    }

    static func mimeType(_ ext: String) -> String {
        switch ext.lowercased() { case "wav": "audio/wav"; case "mp3": "audio/mpeg"; case "m4a": "audio/mp4"; case "flac": "audio/flac"; case "ogg", "opus": "audio/ogg"; case "mp4", "mov": "video/mp4"; default: "application/octet-stream" }
    }
}
