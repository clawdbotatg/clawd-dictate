// ⌚ The harness on the watch: press, talk, read the answer, dig into the session.
//
// watchOS has no web view, so this is NOT the harness page: it is the voice-note
// routes (NotesAPI, shared with the phone app) plus a native read-and-reply screen
// for the session a note started. It talks to the relay itself, phone or no phone.
import SwiftUI

@main
struct ClawdWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) private var delegate
    @Environment(\.scenePhase) private var phase
    @ObservedObject private var rec = Recorder.shared
    var body: some Scene {
        WindowGroup {
            NavigationStack(path: $rec.path) {
                Home().navigationDestination(for: String.self) { SessionScreen(note: $0) }
            }
                .fullScreenCover(isPresented: Binding(get: { rec.showing }, set: { if !$0 { rec.dismiss() } })) {
                    RecordScreen(rec: rec)
                }
                .onOpenURL { if $0.host() == "record" { Task { await rec.start() } } }   // the watch-face button
                .onChange(of: phase, initial: true) { _, now in
                    if now == .active { rec.appActive() }
                }
        }
    }
}

final class WatchDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() { WatchOutbox.shared.resume() }
    func handle(_ tasks: Set<WKRefreshBackgroundTask>) {
        for t in tasks {
            if let u = t as? WKURLSessionRefreshBackgroundTask, u.sessionIdentifier == WatchOutbox.sessionID {
                WatchOutbox.shared.wake = { u.setTaskCompletedWithSnapshot(false) }
                WatchOutbox.shared.resume()
            } else { t.setTaskCompletedWithSnapshot(false) }
        }
    }
}

/// The big button, then the last few notes.
struct Home: View {
    @State private var notes: [Note] = []
    @State private var error = ""
    @ObservedObject private var rec = Recorder.shared
    var body: some View {
        List {
            Button { Task { await rec.start() } } label: {
                Label("Talk", systemImage: "mic.fill").font(.title3.bold())
                    .frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .listRowBackground(RoundedRectangle(cornerRadius: 16).fill(.red))
            .handGestureShortcut(.primaryAction)         // double tap (finger to thumb)
            if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.secondary) }
            ForEach(notes) { n in
                Button {
                    if n.status == "started" && n.path != nil { rec.path = [n.id] } else { rec.screen = .result(n) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(n.words).lineLimit(2)
                        Text(n.status == "started" ? (n.project ?? "") : n.headline)
                            .font(.footnote).foregroundStyle(n.status == "started" ? Color.secondary : .yellow)
                    }
                }
            }
        }
        .navigationTitle("clawd")
        .task(id: rec.showing) {
            guard !rec.showing else { return }
            do { let l = try await NotesAPI.list(); notes = l.waiting + l.recent; error = "" }
            catch { self.error = "Can't reach the harness." }
        }
    }
}
