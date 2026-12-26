// 🎙 The relay's voice-note routes (clawd-harness controller/voicenotes.py).
// Compiled into the phone app and the watch app.
import Foundation

struct Note: Codable, Identifiable {
    struct Choice: Codable, Hashable, Identifiable {
        let key: String, name: String
        var id: String { key }
    }
    let id: String
    let status: String              // queued | working | started | ask | empty | failed | dropped
    var kind: String?               // session | todo | question | reply
    var text: String?, raw: String?, error: String?, project: String?, path: String?, answer: String?
    var todos: [String]?
    var choices: [Choice]?

    var settled: Bool { status != "queued" && status != "working" }
    var words: String { (text?.isEmpty == false ? text : raw) ?? "" }

    /// One line saying what happened to it.
    var headline: String {
        switch status {
        case "started":
            if kind == "todo" { return "☑ Added to your todo list" }
            if let a = answer, !a.isEmpty { return a }
            if kind == "question" { return "❓ Looking it up" }
            if kind == "reply" { return "Sent" }
            return "→ \(project ?? "a new session")"
        case "ask": return "Which project?"
        case "empty": return "Didn't hear anything"
        case "failed": return "Voice note didn't start"
        default: return "Working on it…"
        }
    }
    var detail: String {
        if status == "failed" { return [error ?? "", words].filter { !$0.isEmpty }.joined(separator: "\n") }
        if kind == "todo", let t = todos, !t.isEmpty { return t.joined(separator: "\n") }
        return words
    }
}

struct NoteList: Codable { var waiting: [Note], recent: [Note], projects: [Note.Choice] }

/// The session a note started, as text (for the watch: it can't show the harness page).
struct NoteSession: Codable {
    struct Turn: Codable { let who: String, text: String }      // you | claude
    var title: String, project: String, status: String, tool: String
    var turns: [Turn]
}

enum NotesAPI {
    struct Failure: LocalizedError { let code: Int; let msg: String; var errorDescription: String? { msg } }

    static func request(_ method: String, _ path: String, query: [String: String] = [:]) -> URLRequest {
        var c = URLComponents(string: Secrets.relay + path)!
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var r = URLRequest(url: c.url!, timeoutInterval: 20)
        r.httpMethod = method
        r.setValue("Bearer " + Secrets.voiceToken, forHTTPHeaderField: "Authorization")
        return r
    }

    /// `to`: the note whose session this is a reply to.
    static func uploadRequest(_ id: String, to: String = "") -> URLRequest {
        var r = request("POST", "/notes/add", query: to.isEmpty ? ["id": id] : ["id": id, "to": to])
        r.setValue("audio/aac", forHTTPHeaderField: "Content-Type")
        return r
    }

    private static func decode<T: Decodable>(_ data: Data, _ resp: URLResponse) throws -> T {
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw Failure(code: code, msg: msg ?? "The harness said \(code)")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func upload(_ id: String, file: URL, to: String = "") async throws -> Note {
        let (d, r) = try await URLSession.shared.upload(for: uploadRequest(id, to: to), fromFile: file)
        return try decode(d, r)
    }
    static func one(_ id: String) async throws -> Note {
        let (d, r) = try await URLSession.shared.data(for: request("GET", "/notes/one", query: ["id": id]))
        return try decode(d, r)
    }
    static func session(_ id: String) async throws -> NoteSession {
        let (d, r) = try await URLSession.shared.data(for: request("GET", "/notes/session", query: ["id": id]))
        return try decode(d, r)
    }
    static func list() async throws -> NoteList {
        let (d, r) = try await URLSession.shared.data(for: request("GET", "/notes"))
        return try decode(d, r)
    }
    @discardableResult
    static func act(_ id: String, _ action: String, key: String = "") async throws -> Note {
        var q = request("POST", "/notes/act")
        q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        q.httpBody = try JSONEncoder().encode(["id": id, "action": action, "key": key])
        let (d, r) = try await URLSession.shared.data(for: q)
        return try decode(d, r)
    }

    /// Poll until the note has an outcome (usually 2–3 s after the upload).
    static func settle(_ id: String, within: TimeInterval = 60) async throws -> Note? {
        let end = Date().addingTimeInterval(within)
        var misses = 0
        while Date() < end {
            do {
                let n = try await one(id)
                if n.settled { return n }
                misses = 0
            } catch {
                misses += 1
                if misses > 4 { throw error }
            }
            try await Task.sleep(for: .milliseconds(600))
        }
        return nil
    }
}
