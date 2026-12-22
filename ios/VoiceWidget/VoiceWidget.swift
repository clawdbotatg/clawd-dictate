// 🎙 What a voice note looks like outside the app: the Live Activity (Lock Screen +
// Dynamic Island) and a button for Control Center / the Lock Screen.
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct ClawdVoiceBundle: WidgetBundle {
    var body: some Widget {
        VoiceNoteLive()
        VoiceNoteControl()
    }
}

struct VoiceNoteControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.clawd.dictate.harness.voice.note") {
            ControlWidgetButton(action: VoiceNoteIntent()) {
                Label("Voice note", systemImage: "mic.fill")
            }
        }
        .displayName("Voice note")
        .description("Record a note for the harness.")
    }
}

struct VoiceNoteLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VoiceNoteActivity.self) { ctx in
            HStack(spacing: 12) {
                Mark(phase: ctx.state.phase).font(.title2)
                Status(ctx: ctx).font(.headline).lineLimit(3)
                Spacer(minLength: 0)
                if ctx.state.phase == .recording { StopButton() }
            }
            .padding()
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Mark(phase: ctx.state.phase).font(.title2) }
                DynamicIslandExpandedRegion(.center) { Status(ctx: ctx).font(.headline).lineLimit(3) }
                DynamicIslandExpandedRegion(.trailing) {
                    if ctx.state.phase == .recording { StopButton() }
                }
            } compactLeading: {
                Mark(phase: ctx.state.phase)
            } compactTrailing: {
                if ctx.state.phase == .recording { Clock(started: ctx.attributes.started).frame(width: 44) }
            } minimal: {
                Mark(phase: ctx.state.phase)
            }
        }
    }
}

private struct Mark: View {
    let phase: VoiceNoteActivity.ContentState.Phase
    var body: some View {
        switch phase {
        case .recording: Image(systemName: "mic.fill").foregroundStyle(.red)
        case .sending: Image(systemName: "arrow.up.circle.fill").foregroundStyle(.yellow)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }
}

private struct Clock: View {
    let started: Date
    var body: some View {
        Text(timerInterval: started...started.addingTimeInterval(3600), countsDown: false)
            .monospacedDigit().foregroundStyle(.red)
    }
}

private struct Status: View {
    let ctx: ActivityViewContext<VoiceNoteActivity>
    var body: some View {
        switch ctx.state.phase {
        case .recording: Clock(started: ctx.attributes.started)
        case .sending: Text("Sending…").foregroundStyle(.white)
        case .done: Text(ctx.state.text).foregroundStyle(.white)
        }
    }
}

private struct StopButton: View {
    var body: some View {
        Button(intent: StopVoiceNoteIntent()) { Image(systemName: "stop.fill") }.tint(.red)
    }
}
