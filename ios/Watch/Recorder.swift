// ⌚ One recording: file → relay → outcome. Same rules as the phone's VoiceNote:
//   - a file from the first second, deleted only once the relay has it;
//   - the file's name is the note's id (`<id>.aac`, or `<id>~<note>.aac` for a reply
//     to that note's session), so sending it twice is one note;
//   - no signal → a background URLSession sends it later.
// The words don't appear live: watchOS only allows a web socket in a few kinds of
// app, so they come back with the result.
import AVFoundation
import WatchKit

@MainActor
final class Recorder: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let shared = Recorder()
    static let maxLength: TimeInterval = 600
    private static let tooShort: TimeInterval = 0.8

    enum Screen { case recording(Date), sending, result(Note), message(String) }
    @Published var screen: Screen?
    @Published var level: Double = 0
    /// The open session (a note's id). Sessions always open UNDER the recording screen,
    /// never on it, so a reply's recording is on top.
    @Published var path: [String] = []
    var showing: Bool { screen != nil }
    private(set) var file: URL?
    private var recorder: AVAudioRecorder?
    private var began = Date()
    private var starting = false
    private var watch: NSObjectProtocol?

    nonisolated static let outbox: URL = {
        let dir = URL.applicationSupportDirectory.appending(path: "voice-notes")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return dir
    }()

    func start(replyTo: String = "") async {
        guard recorder == nil, !starting else { return }
        starting = true
        defer { starting = false }
        guard await AVAudioApplication.requestRecordPermission() else {
            return screen = .message("Allow the microphone: watch Settings → Privacy & Security → Microphone.")
        }
        let id = UUID().uuidString.lowercased()
        let f = Self.outbox.appending(path: (replyTo.isEmpty ? id : id + "~" + replyTo) + ".aac")
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.duckOthers])
            try s.setActive(true)
            let r = try AVAudioRecorder(url: f, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000])
            r.delegate = self
            r.isMeteringEnabled = true
            guard r.record(forDuration: Self.maxLength) else { throw NotesAPI.Failure(code: 0, msg: "the recorder wouldn't start") }
            recorder = r
        } catch {
            print("start failed: \(error)")
            try? FileManager.default.removeItem(at: f)
            return screen = .message("Couldn't start the mic.")
        }
        file = f
        began = Date()
        screen = .recording(began)
        WKInterfaceDevice.current().play(.start)         // talk now
        watch = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
                guard (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in Recorder.shared.stop() }        // a call came in: send what we have
            }
        Task {
            while let r = recorder {
                r.updateMeters()
                level = max(0, min(1, (Double(r.averagePower(forChannel: 0)) + 50) / 50))
                try? await Task.sleep(for: .milliseconds(100))
            }
            level = 0
        }
    }

    func stop() {
        guard let r = recorder else { return }
        recorder = nil
        r.delegate = nil
        r.stop()
        finish()
    }

    func cancel() {
        guard let r = recorder else { return screen = nil }
        recorder = nil
        r.delegate = nil
        r.stop()
        finish(cancelled: true)
    }

    /// The cover was swiped away: a recording is his words, so it is sent, not dropped.
    func dismiss() {
        if recorder != nil { stop() }
        screen = nil
    }

    /// Hit the length cap, or the system stopped it: send what there is.
    nonisolated func audioRecorderDidFinishRecording(_ r: AVAudioRecorder, successfully ok: Bool) {
        Task { @MainActor in
            guard self.recorder === r else { return }
            self.recorder = nil
            self.finish()
        }
    }

    private func finish(cancelled: Bool = false) {
        if let watch { NotificationCenter.default.removeObserver(watch) }
        watch = nil
        guard let f = file else { return }
        let drop = cancelled || Date().timeIntervalSince(began) < Self.tooShort      // clock time, never currentTime
        WKInterfaceDevice.current().play(.stop)
        screen = drop ? nil : .sending
        Task {
            // Ask for time before letting go of the audio session, or a lowered wrist suspends us.
            await Awake.during("voice note") {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                if drop { try? FileManager.default.removeItem(at: f) } else { await self.send(f) }
            }
            if self.file == f { self.file = nil }
        }
    }

    private func send(_ f: URL) async {
        let (id, to) = Self.ids(f)
        do {
            _ = try await NotesAPI.upload(id, file: f, to: to)
            try? FileManager.default.removeItem(at: f)
        } catch {
            print("upload: \(error)")
            WatchOutbox.shared.sendLater(f)
            show(.message("Saved. It sends when you have a connection."))
            return
        }
        await follow(id)
    }

    /// Wait for the outcome. Not marked "seen" unless it was really on screen, so
    /// Telegram still tells him when he has lowered his wrist and left.
    func follow(_ id: String) async {
        do {
            guard let n = try await NotesAPI.settle(id) else {
                show(.message("Sent. It's taking a while; look in the list."))
                return
            }
            if show(.result(n)) {
                WKInterfaceDevice.current().play(n.status == "started" ? .success : .notification)
                // a reply that went through: back to the session, which shows it
                if n.kind == "reply" && n.status == "started" { screen = nil }
                if WKApplication.shared().applicationState == .active { _ = try? await NotesAPI.act(id, "seen") }
            }
        } catch { show(.message("Sent. Couldn't get the result; look in the list.")) }
    }

    /// Only onto the "Sending…" screen: never over a new recording, never reopening a closed one.
    @discardableResult private func show(_ s: Screen) -> Bool {
        guard case .sending? = screen else { return false }
        screen = s
        return true
    }

    nonisolated static func ids(_ f: URL) -> (id: String, to: String) {
        let p = f.deletingPathExtension().lastPathComponent.split(separator: "~").map(String.init)
        return (p[0], p.count > 1 ? p[1] : "")
    }

    func appActive() {
        WatchOutbox.shared.sweep(except: file)
        #if DEBUG
        // `simctl launch … -openNote <id>`: straight to that note's session
        if let id = UserDefaults.standard.string(forKey: "openNote"), path.isEmpty { path = [id] }
        // `simctl launch … -voiceTest 3`: press, wait 3 s, press
        let t = UserDefaults.standard.double(forKey: "voiceTest")
        if t > 0 { UserDefaults.standard.removeObject(forKey: "voiceTest")
            guard !tested else { return }
            tested = true
            Task { await start(replyTo: UserDefaults.standard.string(forKey: "openNote") ?? ""); try? await Task.sleep(for: .seconds(t)); stop() } }
        #endif
    }
    private var tested = false
}

/// Keeps the app running through a short piece of work after the wrist goes down.
enum Awake {
    @MainActor static func during(_ why: String, _ work: @escaping @MainActor () async -> Void) async {
        let done = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: why) { expired in
            if expired { done.signal() } else { done.wait() }        // holds the time until the work is done
        }
        await work()
        done.signal()
    }
}

/// Recordings the relay doesn't have yet; watchOS sends them when it can.
final class WatchOutbox: NSObject, URLSessionTaskDelegate {
    static let shared = WatchOutbox()
    static let sessionID = "com.clawd.dictate.harness.watch-outbox"
    var wake: (() -> Void)?
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        c.isDiscretionary = false
        c.sessionSendsLaunchEvents = true
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    func resume() { _ = session }

    func sendLater(_ f: URL) {
        let (id, to) = Recorder.ids(f)
        let t = session.uploadTask(with: NotesAPI.uploadRequest(id, to: to), fromFile: f)
        t.taskDescription = f.lastPathComponent
        t.resume()
    }

    /// Anything left behind by a killed app or a refused upload.
    func sweep(except live: URL?) {
        session.getAllTasks { tasks in
            let queued = Set(tasks.compactMap(\.taskDescription))
            let files = (try? FileManager.default.contentsOfDirectory(at: Recorder.outbox, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for f in files where f.pathExtension == "aac" {
                let age = -((try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSinceNow ?? 0)
                if f.lastPathComponent != live?.lastPathComponent && !queued.contains(f.lastPathComponent) && age > 60 { self.sendLater(f) }
            }
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let code = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        guard let name = task.taskDescription, error == nil, (200..<300).contains(code) else { return }   // stays for the next sweep
        try? FileManager.default.removeItem(at: Recorder.outbox.appending(path: name))
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) {
        wake?()
        wake = nil
    }
}
