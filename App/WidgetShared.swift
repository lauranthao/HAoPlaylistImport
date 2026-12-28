import Foundation

/// Snapshot shared between the app and the home-screen
/// widget through the App Group. The widget never talks to
/// Apple Music itself; it shows the last state the app
/// wrote (now playing, library counts, recent songs).
/// A self-signed install may strip the App Group
/// entitlement — then the widget shows its empty state and
/// the app says so plainly instead of faking data.
struct WidgetSnapshot: Codable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var isPlaying: Bool = false
    var songCount: Int = 0
    var albumCount: Int = 0
    var artistCount: Int = 0
    var playlistCount: Int = 0
    var recentTitles: [String] = []
    var updatedAt: Date = .distantPast
}

enum WidgetShared {
    static let groupID = "group.com.haostudio.playlistimport"
    private static let key = "widgetSnapshot"

    static var defaults: UserDefaults? {
        UserDefaults(suiteName: groupID)
    }

    /// True when the App Group container is reachable,
    /// i.e. the entitlement survived signing.
    static var groupAvailable: Bool {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: groupID) != nil
    }

    static func load() -> WidgetSnapshot {
        guard let data = defaults?.data(forKey: key),
              let snapshot = try? JSONDecoder().decode(
                WidgetSnapshot.self, from: data)
        else { return WidgetSnapshot() }
        return snapshot
    }

    static func save(_ snapshot: WidgetSnapshot) {
        var copy = snapshot
        copy.updatedAt = Date()
        if let data = try? JSONEncoder().encode(copy) {
            defaults?.set(data, forKey: key)
        }
    }

    static var coverURL: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("widget-cover.jpg")
    }

    static func saveCover(_ data: Data?) {
        guard let url = coverURL else { return }
        if let data {
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
