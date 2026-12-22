// 🎙 One voice note: record → file → relay → tell him where it went.
//
// Runs in the app's process but usually with no UI: the Action Button launches the
// app in the background. Rules:
//   - the recording is a file from the first second and is deleted only once the
//     relay has it (AAC/ADTS: a file cut off by a crash still plays);
//   - the file's name is the note's id, so sending it twice is one note;
//   - no signal → a background URLSession sends it whenever there is one.
import ActivityKit
import AppIntents
import AVFoundation
import UIKit

struct VoiceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: VoiceNoteIntent(), phrases: ["Voice note in \(.applicationName)"],
                    shortTitle: "Voice note", systemImageName: "mic.fill")
    }
}

@MainActor
final class VoiceNote: NSObject, ObservableObject, AVAudioRecorderDelegate {
    static let shared = VoiceNote()
    static let maxLength: TimeInterval = 600
    private static let tooShort: TimeInterval = 0.8      // a slip of the thumb

    /// What the full-screen view shows (VoiceScreen).
    enum Screen {
        case hidden, recording(Date), sending, result(Note), message(String)
    }
    @Published var screen: Screen = .hidden
    @Published var live = LiveText()
    var isRecording: Bool { recorder != nil }
    var onScreen: Bool { UIApplication.shared.applicationState == .active }

    private var recorder: AVAudioRecorder?
    private var id = ""
    private var began = Date()
    private var activity: Activity<VoiceNoteActivity>?
    private var observers: [NSObjectProtocol] = []
    private var tested = false

    nonisolated static let outbox: URL = {
        let dir = URL.applicationSupportDirectory.appending(path: "voice-notes")
        // readable while locked: the whole point is recording from a locked phone
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        return dir
    }()
    nonisolated static func file(_ id: String) -> URL { outbox.appending(path: id + ".aac") }
    private func log(_ s: String) { WebView.Coordinator.log("voice " + s) }

    // MARK: record

    func toggle() async {
        if recorder == nil { await start() } else { stop() }
    }

    func start() async {
        guard recorder == nil else { return }
        await endStaleActivities()
        guard AVAudioApplication.shared.recordPermission == .granted else {
            log("no mic permission")
            return Notify.cantRecord("Open clawd harness once and allow the microphone.")
        }
        id = UUID().uuidString.lowercased()
        let began = Date()
        self.began = began
        do {
            activity = try Activity.request(attributes: VoiceNoteActivity(started: began),
                                            content: .init(state: .init(phase: .recording), staleDate: nil))
        } catch { log("live activity: \(error)") }       // the recording may still work; iOS decides
        do {
            let s = AVAudioSession.sharedInstance()
            // Mixable on purpose: iOS refuses a background app that would interrupt
            // others. Ducking also keeps music down while he talks.
            try s.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .allowBluetoothA2DP, .defaultToSpeaker])
            try? s.setAllowHapticsAndSystemSoundsDuringRecording(true)
            try s.setActive(true)
            let r = try AVAudioRecorder(url: Self.file(id), settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000,
                AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 48_000])
            r.delegate = self
            guard r.record(forDuration: Self.maxLength) else { throw NotesAPI.Failure(code: 0, msg: "the recorder wouldn't start") }
            recorder = r
        } catch {
            log("start failed: \(error) state=\(UIApplication.shared.applicationState.rawValue)")
            try? FileManager.default.removeItem(at: Self.file(id))
            await finishActivity("Couldn't start the mic")
            if onScreen { return screen = .message("Couldn't start the mic.") }
            return Notify.cantRecord("Couldn't start the mic. Tap to record.")
        }
        AudioServicesPlaySystemSound(1519)               // a tick: talk now
        screen = .recording(began)
        UIApplication.shared.isIdleTimerDisabled = true
        live = LiveText()
        live.start()                                     // only for show: the note is the recorded file
        log("recording \(id.prefix(8)) after \(Int(Date().timeIntervalSince(began) * 1000)) ms, state=\(UIApplication.shared.applicationState.rawValue)")
        observers = [NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
                guard (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in VoiceNote.shared.stop() }      // a call came in: send what we have
            }]
    }

    func stop() {
        guard let r = recorder else {                    // the app was killed mid-note: clear the leftover banner
            Task { await endStaleActivities() }
            return
        }
        if !r.isRecording { log("the recorder had already stopped") }
        recorder = nil
        r.delegate = nil
        r.stop()
        finish()
    }

    /// The view's ✕ while recording: nothing is sent.
    func cancel() {
        recorder?.delegate = nil
        recorder?.stop()
        guard recorder != nil else { return screen = .hidden }
        recorder = nil
        finish(cancelled: true)
    }

    /// Hit the length cap, or the encoder died: send what there is.
    nonisolated func audioRecorderDidFinishRecording(_ r: AVAudioRecorder, successfully ok: Bool) {
        Task { @MainActor in
            guard self.recorder === r else { return }
            self.recorder = nil
            self.finish()
        }
    }

    /// The length is the clock's, never the recorder's: `currentTime` reads 0 once iOS
    /// has stopped it (a call), and a note deleted on that is his words lost.
    private func finish(cancelled: Bool = false) {
        let length = Date().timeIntervalSince(began)
        let drop = cancelled || length < Self.tooShort
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        let note = id
        live.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        screen = drop ? .hidden : .sending
        AudioServicesPlaySystemSound(1519)
        // Ask for time BEFORE letting go of the audio session, or iOS suspends us here.
        let bg = Background("voice note")
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: Self.file(note).path)[.size] as? Int) ?? 0
        log("\(cancelled ? "cancelled" : "stopped") \(note.prefix(8)) \(String(format: "%.1f", length)) s, \(bytes) bytes")
        Task {
            defer { bg.end() }
            if drop {
                try? FileManager.default.removeItem(at: Self.file(note))
                return await finishActivity(nil)
            }
            await activity?.update(.init(state: .init(phase: .sending), staleDate: nil))
            await send(note)
        }
    }

    // MARK: send

    private func send(_ note: String) async {
        do {
            _ = try await NotesAPI.upload(note, file: Self.file(note))
            try? FileManager.default.removeItem(at: Self.file(note))
        } catch {
            log("upload \(note.prefix(8)): \(error)")
            Outbox.shared.sendLater(note)
            show(.message("Saved. It sends when you have a connection.")) {
                Notify.post(id: note, title: "Voice note saved", body: "It sends when you have a connection.")
            }
            return await finishActivity("Saved. Sends when you're online.")
        }
        await follow(note)
    }

    /// Wait for the outcome and show it. If iOS cuts us off first, the server
    /// sends it to Telegram a minute later (it only hears "seen" from here).
    func follow(_ note: String) async {
        do {
            guard let n = try await NotesAPI.settle(note) else {
                show(.message("Sent. It's taking a while, so the result comes as a notification.")) {}
                return await finishActivity("Sent")
            }
            log("\(note.prefix(8)) \(n.status) \(n.project ?? "")")
            show(.result(n)) { Notify.result(n) }
            await finishActivity(n.headline)
            _ = try? await NotesAPI.act(note, "seen")
        } catch {
            log("follow \(note.prefix(8)): \(error)")
            show(.message("Sent. Couldn't get the result, so it comes as a notification.")) {}
            await finishActivity("Sent")
        }
    }

    /// On screen if he's looking at the app, else as a notification. A new
    /// recording on the screen is never replaced by an older note's result.
    private func show(_ s: Screen, orNotify notify: () -> Void) {
        if onScreen && !isRecording { screen = s } else {
            if !isRecording { screen = .hidden }
            notify()
        }
    }

    // MARK: the Live Activity

    private func finishActivity(_ text: String?) async {
        guard let a = activity else { return }
        activity = nil
        await a.end(.init(state: .init(phase: .done, text: text ?? ""), staleDate: nil),
                    dismissalPolicy: text == nil ? .immediate : .after(Date().addingTimeInterval(8)))
    }

    func endStaleActivities() async {
        guard recorder == nil else { return }
        for a in Activity<VoiceNoteActivity>.activities where a.id != activity?.id {
            await a.end(nil, dismissalPolicy: .immediate)
        }
    }
}

/// A slice of background time that always gets given back.
@MainActor
final class Background {
    private var task: UIBackgroundTaskIdentifier = .invalid
    init(_ name: String) {
        task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }
    func end() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}

/// Recordings the relay doesn't have yet. iOS itself sends these when there is a
/// connection, even with the app closed.
final class Outbox: NSObject, URLSessionTaskDelegate {
    static let shared = Outbox()
    static let sessionID = "com.clawd.dictate.harness.voice-outbox"
    var wake: (() -> Void)?                              // iOS's "done" callback when it launched us for this
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        c.isDiscretionary = false
        c.sessionSendsLaunchEvents = true
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    func resume() { _ = session }

    func sendLater(_ id: String) {
        let t = session.uploadTask(with: NotesAPI.uploadRequest(id), fromFile: VoiceNote.file(id))
        t.taskDescription = id
        t.resume()
    }

    /// Anything left behind (app killed mid-note, a refused upload) and not already queued.
    @MainActor func sweep(except live: String) {
        session.getAllTasks { tasks in
            let queued = Set(tasks.compactMap(\.taskDescription))
            let files = (try? FileManager.default.contentsOfDirectory(at: VoiceNote.outbox, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for f in files where f.pathExtension == "aac" {
                let id = f.deletingPathExtension().lastPathComponent
                let age = -((try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSinceNow ?? 0)
                if id != live && !queued.contains(id) && age > 60 { self.sendLater(id) }
            }
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        let code = (task.response as? HTTPURLResponse)?.statusCode ?? 0
        WebView.Coordinator.log("voice outbox \(id.prefix(8)) \(code) \(error.map { "\($0)" } ?? "")")
        guard error == nil, (200..<300).contains(code) else { return }      // stays; the next sweep retries it
        try? FileManager.default.removeItem(at: VoiceNote.file(id))
        Task { @MainActor in
            let bg = Background("voice outbox")
            await VoiceNote.shared.follow(id)
            bg.end()
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession s: URLSession) {
        wake?()
        wake = nil
    }
}

extension VoiceNote {
    /// The app came to the front.
    func appActive() {
        #if DEBUG
        // `simctl launch … -voiceTest 3`: press, wait 3 s, press (no Action Button there)
        let t = UserDefaults.standard.double(forKey: "voiceTest")
        if t > 0 && !tested { tested = true
            Task { await toggle(); try? await Task.sleep(for: .seconds(t)); await toggle() } }
        #endif
        Outbox.shared.sweep(except: recorder == nil ? "" : id)
        Task { await endStaleActivities() }
    }
}
