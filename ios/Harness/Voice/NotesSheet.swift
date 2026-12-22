// 🎙 The picker: notes waiting for "which project?", and the last few that
// started, in case one went to the wrong place.
import SwiftUI

@MainActor
final class Router: ObservableObject {
    static let shared = Router()
    @Published var notesShown = false
    @Published var focus: String?
    private var offered: Set<String> = []                // shown once; dismissing it is an answer
    /// A session to open. The web view takes it when it is ready (a cold launch
    /// gets here before the page exists).
    @Published var path: String?

    func open(_ p: String) { notesShown = false; path = p }
    func showNotes(focus id: String?) { focus = id; notesShown = true }

    func offerWaiting() async {
        guard !notesShown, let l = try? await NotesAPI.list() else { return }
        let new = l.waiting.filter { !offered.contains($0.id) }
        offered.formUnion(new.map(\.id))
        if !new.isEmpty { showNotes(focus: nil) }
    }
}

struct NotesSheet: View {
    @State private var list: NoteList?
    @State private var error: String?
    @State private var busy = false
    let focus: String?

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red) }
                if let l = list {
                    let waiting = l.waiting.sorted { a, _ in a.id == focus }
                    if !waiting.isEmpty {
                        Section("Waiting for you") {
                            ForEach(waiting) { n in
                                VStack(alignment: .leading, spacing: 10) {
                                    if let e = n.error { Text(e).font(.footnote).foregroundStyle(.orange) }
                                    Text(n.words)
                                    ForEach(n.choices ?? []) { c in
                                        Button(c.name) { pick(n, c.key) }.buttonStyle(.borderedProminent)
                                    }
                                    HStack {
                                        NavigationLink("Another project…") { ProjectList(all: l.projects) { pick(n, $0) } }
                                        Button("Throw away", role: .destructive) { act(n, "drop") }.buttonStyle(.borderless)
                                    }.font(.subheadline)
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                    if !l.recent.isEmpty {
                        Section("Sent. Tap to move one") {
                            ForEach(l.recent.sorted { a, _ in a.id == focus }) { n in
                                NavigationLink { ProjectList(all: l.projects) { pick(n, $0) } } label: {
                                    VStack(alignment: .leading) {
                                        Text("→ " + (n.project ?? "?")).font(.headline)
                                        Text(n.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                                    }
                                }
                            }
                        }
                    }
                    if l.waiting.isEmpty && l.recent.isEmpty { Text("No voice notes yet.") }
                } else if error == nil { ProgressView() }
            }
            .disabled(busy)
            .navigationTitle("Voice notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { Router.shared.notesShown = false } }
            .task { await load() }
            .refreshable { await load() }
        }
        .preferredColorScheme(.dark)
    }

    private func load() async {
        do { list = try await NotesAPI.list(); error = nil } catch { self.error = error.localizedDescription }
    }
    private func pick(_ n: Note, _ key: String) { act(n, "pick", key: key) }
    private func act(_ n: Note, _ action: String, key: String = "") {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await NotesAPI.act(n.id, action, key: key)
                if action == "pick" {
                    Router.shared.notesShown = false
                    await VoiceNote.shared.follow(n.id)
                } else { await load() }
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ProjectList: View {
    let all: [Note.Choice]
    let done: (String) -> Void
    @State private var q = ""
    var body: some View {
        List(all.filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }) { p in
            Button(p.name) { done(p.key) }
        }
        .searchable(text: $q, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle("Send it to")
    }
}
