// 🎙 The words on screen while he talks. For show only: it listens beside the
// recorder and streams to Deepgram; the note itself is the recorded file, which
// the server transcribes again with every project name. Any failure here just
// means no live words.
import AVFoundation

@MainActor
final class LiveText: ObservableObject {
    @Published private(set) var text = ""
    @Published private(set) var level: Float = 0         // 0…1, for the pulse
    private var done = ""
    private let engine = AVAudioEngine()
    private var socket: URLSessionWebSocketTask?
    private var running = false

    func start() {
        guard !running, let out = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true) else { return }
        let input = engine.inputNode, from = input.outputFormat(forBus: 0)
        guard from.sampleRate > 0, let conv = AVAudioConverter(from: from, to: out) else { return }
        var c = URLComponents(string: "wss://api.deepgram.com/v1/listen")!
        c.queryItems = ["model": "nova-3", "language": "en", "encoding": "linear16", "sample_rate": "16000",
                        "channels": "1", "smart_format": "true", "interim_results": "true", "endpointing": "300"]
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        var r = URLRequest(url: c.url!)
        r.setValue("Token " + Secrets.deepgramKey, forHTTPHeaderField: "Authorization")
        let ws = URLSession.shared.webSocketTask(with: r)
        socket = ws
        ws.resume()                                      // sends queue up until it is open: no lost first words
        input.installTap(onBus: 0, bufferSize: 2048, format: from) { [weak self] buf, _ in
            guard let pcm = Self.convert(buf, conv, out), let ch = pcm.int16ChannelData else { return }
            let n = Int(pcm.frameLength)
            var peak: Int32 = 0
            for i in 0..<n { peak = max(peak, abs(Int32(ch[0][i]))) }
            ws.send(.data(Data(bytes: ch[0], count: n * 2))) { _ in }
            let loud = min(1, Float(peak) / 12_000)
            Task { @MainActor in self?.level = loud }
        }
        do { try engine.start() } catch {
            WebView.Coordinator.log("voice live text: \(error)")
            input.removeTap(onBus: 0)
            ws.cancel()
            return
        }
        running = true
        receive(ws)
    }

    private nonisolated static func convert(_ buf: AVAudioPCMBuffer, _ conv: AVAudioConverter, _ out: AVAudioFormat) -> AVAudioPCMBuffer? {
        let cap = AVAudioFrameCount(Double(buf.frameLength) * out.sampleRate / buf.format.sampleRate) + 32
        guard let dst = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: cap) else { return nil }
        var fed = false, err: NSError?
        conv.convert(to: dst, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buf
        }
        return err == nil && dst.frameLength > 0 ? dst : nil
    }

    private struct Reply: Decodable {
        struct Channel: Decodable { struct Alt: Decodable { let transcript: String }; let alternatives: [Alt] }
        let channel: Channel?, is_final: Bool?
    }

    private func receive(_ ws: URLSessionWebSocketTask) {
        Task { [weak self] in
            while let m = try? await ws.receive() {
                guard let self else { return }
                guard case .string(let s) = m, let r = try? JSONDecoder().decode(Reply.self, from: Data(s.utf8)),
                      let t = r.channel?.alternatives.first?.transcript, !t.isEmpty else { continue }
                let all = self.done.isEmpty ? t : self.done + " " + t
                self.text = all
                if r.is_final == true { self.done = all }
            }
        }
    }

    /// The mic goes; the socket gets a moment to finish the last words.
    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        level = 0
        let ws = socket
        socket = nil
        ws?.send(.string(#"{"type":"CloseStream"}"#)) { _ in }
        Task { try? await Task.sleep(for: .seconds(3)); ws?.cancel(with: .normalClosure, reason: nil) }
    }
}
