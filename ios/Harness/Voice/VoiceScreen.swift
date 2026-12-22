// 🎙 The voice note, full screen over the harness page: his words as he says
// them, then what came of it. Tap anywhere to send.
import SwiftUI

struct VoiceScreen: View {
    @ObservedObject var voice: VoiceNote

    var body: some View {
        switch voice.screen {
        case .hidden: EmptyView()
        case .recording(let began): Recording(live: voice.live, began: began).cover()
        case .sending:
            VStack(alignment: .leading, spacing: 24) {
                Words(text: voice.live.text, dim: true)
                HStack(spacing: 12) { ProgressView(); Text("Sending…").foregroundStyle(.secondary) }.font(.title3)
            }.cover()
        case .message(let m):
            VStack(alignment: .leading, spacing: 24) {
                Text(m).font(.title2)
                Spacer()
                Big("Done", .gray) { voice.screen = .hidden }
            }.cover()
        case .result(let n): Result(n: n) { voice.screen = .hidden }.cover()
        }
    }
}

private struct Recording: View {
    @ObservedObject var live: LiveText
    let began: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                Circle().fill(.red).frame(width: 18, height: 18)
                    .scaleEffect(1 + CGFloat(live.level) * 0.9)
                    .animation(.easeOut(duration: 0.12), value: live.level)
                Text(timerInterval: began...began.addingTimeInterval(3600), countsDown: false).monospacedDigit()
                Spacer()
                Button("Cancel") { VoiceNote.shared.cancel() }.foregroundStyle(.secondary)
            }.font(.title3)
            Words(text: live.text.isEmpty ? "Listening…" : live.text, dim: live.text.isEmpty)
            Big("Send", .red) { VoiceNote.shared.stop() }
        }
        .contentShape(Rectangle())
        .onTapGesture { VoiceNote.shared.stop() }
    }
}

private struct Result: View {
    let n: Note
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(n.headline).font(.largeTitle.bold())
                    Text(n.detail).font(.title3).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            if n.status == "ask" {
                ForEach(n.choices ?? []) { c in Big(c.name, .blue) { pick(c.key) } }
            }
            if n.status == "started", let p = n.path {
                Big("Open session", .blue) { close(); Router.shared.open(p) }
            }
            HStack {
                if n.status != "empty" {
                    Button(n.status == "started" ? "Wrong place" : "Another project…") {
                        close(); Router.shared.showNotes(focus: n.id)
                    }
                }
                Spacer()
                Button("Done", action: close).bold()
            }.font(.title3).padding(.vertical, 8)
        }
    }
    private func pick(_ key: String) {
        VoiceNote.shared.screen = .sending
        Task {
            do {
                try await NotesAPI.act(n.id, "pick", key: key)
                await VoiceNote.shared.follow(n.id)
            } catch { VoiceNote.shared.screen = .message(error.localizedDescription) }
        }
    }
}

private struct Words: View {
    let text: String, dim: Bool
    var body: some View {
        ScrollView {
            Text(text).font(.title).foregroundStyle(dim ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct Big: View {
    let title: String, color: Color, act: () -> Void
    init(_ t: String, _ c: Color, _ a: @escaping () -> Void) { title = t; color = c; act = a }
    var body: some View {
        Button(action: act) {
            Text(title).font(.title3.bold()).frame(maxWidth: .infinity).padding(.vertical, 16)
                .background(color, in: RoundedRectangle(cornerRadius: 16)).foregroundStyle(.white)
        }
    }
}

private extension View {
    func cover() -> some View {
        padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.black.ignoresSafeArea())
    }
}
