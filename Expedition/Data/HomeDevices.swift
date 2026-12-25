import Foundation

/// A router, network drive or similar that's been opened before. Shown on the start page.
struct HomeDevice: Codable, Identifiable, Equatable {
    /// Just the front door, like "http://10.0.0.5:8123/". The rest of the address can hold sign-in details.
    let address: String
    var name: String
    var id: String { address }
    /// "10.0.0.5:8123", used until the page gives its name.
    var place: String { address.replacing("http://", with: "").replacing("https://", with: "").replacing("/", with: "") }

    init?(url: URL, title: String) {
        guard let host = url.host(), host.isPrivateNetworkHost, let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme) else { return nil }
        let place = url.port.map { "\(host):\($0)" } ?? host
        address = "\(scheme)://\(place)/"
        name = title.isEmpty ? place : title
    }
}

enum HomeDevices {
    static let limit = 8

    /// nil means nothing has ever been saved, which is different from an empty list.
    static func load() -> [HomeDevice]? {
        UserDefaults.standard.data(forKey: SettingsKey.homeDevices)
            .flatMap { try? JSONDecoder().decode([HomeDevice].self, from: $0) }
    }

    static func save(_ devices: [HomeDevice]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(devices), forKey: SettingsKey.homeDevices)
    }
}
