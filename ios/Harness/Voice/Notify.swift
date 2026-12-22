// 🎙 Where a voice note went, as a notification: tap opens the session; "which
// project?" carries the guesses as buttons.
import UIKit
import UserNotifications

enum Notify {
    static let center = UNUserNotificationCenter.current()
    /// The simulator can't tap "Allow", so its test runs ask quietly (-voiceTest 0: only that).
    static var options: UNAuthorizationOptions {
        UserDefaults.standard.object(forKey: "voiceTest") != nil ? [.alert, .sound, .provisional] : [.alert, .sound]
    }

    static func post(id: String, title: String, body: String, category: String = "", info: [String: String] = [:]) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        c.categoryIdentifier = category
        c.userInfo = info
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: nil)) { e in
            WebView.Coordinator.log("voice notify \(id.prefix(8)) \(title.prefix(40)) \(e.map { "\($0)" } ?? "ok")")
        }
    }

    static func cantRecord(_ why: String) {
        post(id: "voice-cant-record", title: "Voice note", body: why, info: ["do": "record"])
    }

    static func result(_ n: Note) {
        var info = ["note": n.id, "do": "sheet"]
        var cat = ""
        switch n.status {
        case "started":
            cat = "voice.started"
            if let p = n.path { info["do"] = "open"; info["path"] = p }
        case "ask":
            cat = "voice.ask." + n.id
            let picks = (n.choices ?? []).prefix(3).map { UNNotificationAction(identifier: "pick:" + $0.key, title: $0.name) }
            register(cat, picks + [UNNotificationAction(identifier: "sheet", title: "Another project…", options: .foreground)])
        default: break
        }
        let (title, body, i) = (n.headline, n.detail, info)
        // the category has to be registered before the notification that uses it
        center.getNotificationCategories { _ in post(id: n.id, title: title, body: body, category: cat, info: i) }
    }

    private static var asks: [UNNotificationCategory] = []
    static func setUp() { register(nil, []) }
    private static func register(_ id: String?, _ actions: [UNNotificationAction]) {
        if let id { asks = asks.suffix(9) + [UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: [])] }
        let moved = UNNotificationCategory(identifier: "voice.started", actions: [
            UNNotificationAction(identifier: "sheet", title: "Wrong place, move it", options: .foreground)], intentIdentifiers: [])
        center.setNotificationCategories(Set(asks + [moved]))
    }
}

extension HarnessAppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    @MainActor
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse) async {
        let info = r.notification.request.content.userInfo as? [String: String] ?? [:]
        let act = r.actionIdentifier
        if act == UNNotificationDismissActionIdentifier { return }
        if act.hasPrefix("pick:"), let id = info["note"] {
            let bg = Background("voice pick")
            defer { bg.end() }
            do {
                try await NotesAPI.act(id, "pick", key: String(act.dropFirst(5)))
                await VoiceNote.shared.follow(id)
            } catch {
                Notify.post(id: id, title: "Didn't go through", body: error.localizedDescription,
                            info: ["note": id, "do": "sheet"])
            }
            return
        }
        switch act == "sheet" ? "sheet" : info["do"] {
        case "open": if let p = info["path"] { Router.shared.open(p) }
        case "record": await VoiceNote.shared.start()
        case "sheet": Router.shared.showNotes(focus: info["note"])
        default: break
        }
    }
}
