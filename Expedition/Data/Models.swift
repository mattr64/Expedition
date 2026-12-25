import Foundation
import SwiftData

@Model
final class Bookmark {
    var title: String
    var urlString: String
    var created: Date

    init(title: String, urlString: String, created: Date = .now) {
        self.title = title
        self.urlString = urlString
        self.created = created
    }
}

@Model
final class HistoryEntry {
    var title: String
    var urlString: String
    var visited: Date

    init(title: String, urlString: String, visited: Date = .now) {
        self.title = title
        self.urlString = urlString
        self.visited = visited
    }
}

/// Per-site preferences (currently: whether the content blocker runs).
@Model
final class SiteSetting {
    @Attribute(.unique) var host: String
    var blockerEnabled: Bool

    init(host: String, blockerEnabled: Bool) {
        self.host = host
        self.blockerEnabled = blockerEnabled
    }
}

enum Persistence {
    static func makeContainer() -> ModelContainer {
        let schema = Schema([Bookmark.self, HistoryEntry.self, SiteSetting.self])
        do {
            return try ModelContainer(for: schema)
        } catch {
            // Fall back to memory so the browser still opens if the store is damaged.
            return try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        }
    }
}
