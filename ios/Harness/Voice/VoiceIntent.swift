// 🎙 The voice note button, as iOS sees it. Compiled into the app AND its widget
// extension: both must know the types, only the app does the work (perform() of
// an AudioRecordingIntent / LiveActivityIntent runs in the app's process, which
// iOS launches in the background if it isn't running).
import ActivityKit
import AppIntents

/// Press: start recording. Press again: stop and send. What the Action Button runs.
struct VoiceNoteIntent: AudioRecordingIntent, LiveActivityIntent {
    static var title: LocalizedStringResource = "Voice note"
    static var description = IntentDescription("Records a note and sends it to the right project. Run it again to stop.")

    /// The mic starts in the background, right away; then the app comes up to show the
    /// words. On a locked phone that second half may not happen, and the note is
    /// already recording either way.
    static var supportedModes: IntentModes { [.background, .foreground(.dynamic)] }

    @MainActor func perform() async throws -> some IntentResult {
        #if !VOICE_WIDGET
        await VoiceNote.shared.toggle()
        if VoiceNote.shared.isRecording && !VoiceNote.shared.onScreen {
            do { try await continueInForeground(alwaysConfirm: false) }
            catch { WebView.Coordinator.log("voice not brought to front: \(error)") }
        }
        #endif
        return .result()
    }
}

/// The Live Activity's stop button: never starts a recording.
struct StopVoiceNoteIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop voice note"
    static var isDiscoverable: Bool = false

    @MainActor func perform() async throws -> some IntentResult {
        #if !VOICE_WIDGET
        VoiceNote.shared.stop()
        #endif
        return .result()
    }
}

/// iOS stops a background recording that shows no Live Activity.
struct VoiceNoteActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable { case recording, sending, done }
        var phase: Phase
        var text = ""
    }
    var started: Date
}
