// ⌚ The session a note started: what was said, live while it works, and a button to
// talk back to it.
import SwiftUI

struct SessionScreen: View {
    let note: String
    @State private var s: NoteSession?
    @State private var error = ""
    @ObservedObject private var rec = Recorder.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let s {
                        ForEach(Array(s.turns.enumerated()), id: \.offset) { i, t in
                            if t.who == "you" {
                                Text(t.text).font(.footnote).padding(8)
                                    .background(.blue.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            } else { Text(Self.markdown(t.text)).id(i) }
                        }
                        if s.status == "working" {
                            HStack { ProgressView().fixedSize(); Text(s.tool.isEmpty ? "Working…" : s.tool).lineLimit(1) }
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if s.status == "blocked" {
                            Text("It needs a choice from you. Answer it in the harness.").font(.footnote).foregroundStyle(.yellow)
                        }
                    } else if error.isEmpty { ProgressView().frame(maxWidth: .infinity) }
                    if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.secondary) }
                    Color.clear.frame(height: 1).id("end")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
            // a new answer starts at its top, not its last line
            .onChange(of: s?.turns.count) { _, _ in
                guard let t = s?.turns, let last = t.indices.last else { return }
                if t[last].who == "claude" { scroll.scrollTo(last, anchor: .top) } else { scroll.scrollTo("end", anchor: .bottom) }
            }
        }
        .navigationTitle(s?.project ?? "")
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button { Task { await rec.start(replyTo: note) } } label: { Label("Reply", systemImage: "mic.fill") }
                    .tint(.red)
                    .handGestureShortcut(.primaryAction)
                    .disabled(s == nil || s?.status == "blocked")
            }
        }
        .task(id: "\(phase) \(rec.showing)") {             // again right after a reply
            while phase == .active && !Task.isCancelled {
                do { s = try await NotesAPI.session(note); error = "" }
                catch is CancellationError { return }
                catch { self.error = error.localizedDescription }
                try? await Task.sleep(for: .seconds(s?.status == "working" ? 2 : 5))
            }
        }
    }

    private static func markdown(_ t: String) -> AttributedString {
        (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(t)
    }
}
