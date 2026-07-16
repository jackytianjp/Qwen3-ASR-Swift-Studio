import AVFoundation
import Foundation

@MainActor final class AudioRecorder: NSObject, AVAudioRecorderDelegate {
    private var recorder: AVAudioRecorder?
    var isRecording: Bool { recorder?.isRecording == true }

    func start() async throws -> URL {
        let allowed = await AVCaptureDevice.requestAccess(for: .audio)
        guard allowed else { throw AppError.recording("未获得麦克风权限，请在系统设置 > 隐私与安全性 > 麦克风中允许访问") }
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Qwen3ASRStudio", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("recording-\(Int(Date().timeIntervalSince1970)).wav")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.delegate = self
        recorder.prepareToRecord()
        guard recorder.record() else { throw AppError.recording("录音设备无法启动") }
        self.recorder = recorder
        return url
    }

    func stop() { recorder?.stop(); recorder = nil }
}
