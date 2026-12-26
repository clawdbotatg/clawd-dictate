// ⌚ Recording → sending → what came of it.
import SwiftUI

struct RecordScreen: View {
    @ObservedObject var rec: Recorder
    var body: some View {
        NavigationStack {
            switch rec.screen {
            case .recording(let began):
                VStack(spacing: 8) {
                    Text(timerInterval: began...began.addingTimeInterval(3600), countsDown: false)
                        .font(.title2).monospacedDigit()
                    Button { rec.stop() } label: {
                        ZStack {
                            Circle().fill(.red.opacity(0.3)).scaleEffect(0.75 + rec.level * 0.25)
                                .animation(.easeOut(duration: 0.1), value: rec.level)
                            Circle().fill(.red).scaleEffect(0.72)
                            Image(systemName: "arrow.up").font(.system(size: 38, weight: .bold))
                        }
                    }
                    .buttonStyle(.plain)
                    .handGestureShortcut(.primaryAction)
                    .accessibilityLabel("Send")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark") { rec.cancel() }
                    }
                }
            case .sending:
                VStack(spacing: 12) { ProgressView(); Text("Sending…").foregroundStyle(.secondary) }
            case .message(let m):
                ScrollView {
                    Text(m).frame(maxWidth: .infinity, alignment: .leading)
                    Button("Done") { rec.screen = nil }.padding(.top, 8)
                }
            case .result(let n):
                ScrollView { Outcome(n: n) }
            case nil: EmptyView()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .presentationBackground(.black)
    }
}

/// The answer, big; then the ways on from it.
struct Outcome: View {
    let n: Note
    @ObservedObject private var rec = Recorder.shared
    @State private var error = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(n.headline).font(.title3.bold())
            Text(n.detail).font(.footnote).foregroundStyle(.secondary)
            if !error.isEmpty { Text(error).font(.footnote).foregroundStyle(.red) }
            if n.status == "ask" {
                ForEach(n.choices ?? []) { c in Button(c.name) { pick(c.key) }.tint(.blue) }
            }
            if n.status == "started" && n.path != nil {
                Button("Open session") { rec.path = [n.id]; rec.screen = nil }.tint(.blue)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
    private func pick(_ key: String) {
        Task {
            do {
                try await NotesAPI.act(n.id, "pick", key: key)
                rec.screen = .sending
                await rec.follow(n.id)
            } catch { self.error = error.localizedDescription }
        }
    }
}
