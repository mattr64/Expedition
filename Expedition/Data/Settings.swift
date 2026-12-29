import UIKit

/// iPad behaves like an iPhone Duo that's always unfolded, except that its window can be made small.
@MainActor
enum Device {
    static let isPad = UIDevice.current.userInterfaceIdiom == .pad
}

enum SearchEngine: String, CaseIterable, Identifiable {
    case duckDuckGo, google, bing, brave, ecosia
    var id: String { rawValue }

    var name: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .google: "Google"
        case .bing: "Bing"
        case .brave: "Brave Search"
        case .ecosia: "Ecosia"
        }
    }

    func searchURL(for query: String) -> URL? {
        // Encode everything but plain letters and digits, so "C++" and "salt & vinegar" survive.
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let q = query.addingPercentEncoding(withAllowedCharacters: plain) ?? query
        let base: String = switch self {
        case .duckDuckGo: "https://duckduckgo.com/?q="
        case .google: "https://www.google.com/search?q="
        case .bing: "https://www.bing.com/search?q="
        case .brave: "https://search.brave.com/search?q="
        case .ecosia: "https://www.ecosia.org/search?q="
        }
        return URL(string: base + q)
    }
}

/// What happens to the system clock / status icons in the top corner.
enum StatusBarMode: String, CaseIterable, Identifiable {
    case inAddressBar, whileScrolling, shown
    var id: String { rawValue }
    var name: String {
        switch self {
        case .inAddressBar: "In Address Bar"
        case .whileScrolling: "Hide While Scrolling"
        case .shown: "Always Show"
        }
    }
}

/// How the phone is being held. Each one has its own desktop-site default.
/// On iPad, a narrow window counts as folded portrait and anything wider as unfolded.
enum ScreenMode: String {
    case foldedPortrait, foldedLandscape, unfolded
}

/// Every way a page can be shown. Each one has its own page zoom.
enum PageLayout: String, CaseIterable {
    case foldedPortrait, foldedLandscape, onePagePortrait, onePageLandscape, splitPortrait, splitLandscape

    enum Group: CaseIterable {
        case folded, onePage, split
        @MainActor var name: String {
            switch self {
            case .folded: Device.isPad ? "Small Window" : "Folded"
            case .onePage: "One Page"
            case .split: "Split View"
            }
        }
    }

    var group: Group {
        switch self {
        case .foldedPortrait, .foldedLandscape: .folded
        case .onePagePortrait, .onePageLandscape: .onePage
        case .splitPortrait, .splitLandscape: .split
        }
    }

    var isLandscape: Bool {
        switch self {
        case .foldedLandscape, .onePageLandscape, .splitLandscape: true
        case .foldedPortrait, .onePagePortrait, .splitPortrait: false
        }
    }
}

enum SettingsKey {
    static let searchEngine = "searchEngine"
    static let desktopUnfolded = "desktopUnfolded"
    static let desktopFoldedLandscape = "desktopFoldedLandscape"
    static let desktopFoldedPortrait = "desktopFoldedPortrait"
    /// iPad only. On iPhone, split view follows the folded-portrait setting.
    static let desktopSplit = "desktopSplit"
    static let desktopSwitchInPill = "desktopSwitchInPill"
    /// Before 1.1 there was one zoom for everything unfolded. Still the starting point for the four that replaced it.
    static let zoomUnfolded = "zoomUnfolded"
    static let zoomFoldedLandscape = "zoomFoldedLandscape"
    static let zoomFoldedPortrait = "zoomFoldedPortrait"

    static func zoom(for layout: PageLayout) -> String {
        switch layout {
        case .foldedPortrait: zoomFoldedPortrait
        case .foldedLandscape: zoomFoldedLandscape
        case .onePagePortrait: "zoomOnePagePortrait"
        case .onePageLandscape: "zoomOnePageLandscape"
        case .splitPortrait: "zoomSplitPortrait"
        case .splitLandscape: "zoomSplitLandscape"
        }
    }
    static let blockerEnabled = "blockerEnabledGlobal"
    static let session = "savedSession"
    static let homeDevices = "homeDevices"
    static let statusBarMode = "statusBarMode"
    static let splitView = "splitViewWhenUnfolded"
    /// Where the pages meet on iPad (0 to 1).
    static let splitFraction = "splitFraction"
    static let tabStrip = "tabStrip"
    static let livelyJimothy = "livelyJimothy"
    static let launchAnimation = "jimothyLaunchAnimation"
}

enum AppSettings {
    static var searchEngine: SearchEngine {
        SearchEngine(rawValue: UserDefaults.standard.string(forKey: SettingsKey.searchEngine) ?? "") ?? .duckDuckGo
    }
    /// Whether pages should ask for the desktop site in this screen mode.
    static func wantsDesktop(in mode: ScreenMode) -> Bool {
        let d = UserDefaults.standard
        switch mode {
        case .unfolded: return d.object(forKey: SettingsKey.desktopUnfolded) as? Bool ?? true
        case .foldedLandscape: return d.object(forKey: SettingsKey.desktopFoldedLandscape) as? Bool ?? false
        case .foldedPortrait: return d.object(forKey: SettingsKey.desktopFoldedPortrait) as? Bool ?? false
        }
    }
    /// The same for split view. Off to begin with: many desktop sites are wider than half an iPad and get cut off.
    @MainActor static var wantsDesktopInSplit: Bool {
        guard Device.isPad else { return wantsDesktop(in: .foldedPortrait) }
        return UserDefaults.standard.object(forKey: SettingsKey.desktopSplit) as? Bool ?? false
    }
    /// The row of tabs along the top: on to begin with on iPad, off on iPhone Duo.
    @MainActor static var tabStripDefault: Bool { Device.isPad }

    /// Page zoom steps offered in Settings and the ••• menu (percent).
    static let zoomSteps = [50, 60, 67, 75, 80, 85, 90, 100, 110, 125, 150, 175]

    /// Page zoom (percent) for this layout. Below 100 fits more of the page,
    /// as if the screen had a higher resolution.
    static func zoomPercent(in layout: PageLayout) -> Int {
        let d = UserDefaults.standard
        var v = d.integer(forKey: SettingsKey.zoom(for: layout))
        if v == 0, layout.group != .folded { v = d.integer(forKey: SettingsKey.zoomUnfolded) }
        return v == 0 ? 100 : v
    }

    static func setZoomPercent(_ value: Int, in layout: PageLayout) {
        UserDefaults.standard.set(value, forKey: SettingsKey.zoom(for: layout))
    }

    static var blockerEnabled: Bool {
        UserDefaults.standard.object(forKey: SettingsKey.blockerEnabled) as? Bool ?? true
    }
}

extension String {
    /// Turns typed text into a URL: a web address if it looks like one, otherwise a search.
    func asNavigableURL() -> URL? {
        let text = trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let url = URL(string: text), let scheme = url.scheme?.lowercased(),
           ["http", "https", "about"].contains(scheme) {
            return url
        }
        if text.looksLikeAddress {
            // Devices on a home network (routers, NAS boxes, printers) are reached by IP
            // address or a .local name and rarely support https, so use plain http for those.
            let scheme = text.isLocalNetworkAddress ? "http://" : "https://"
            if let url = URL(string: scheme + text), url.host != nil { return url }
        }
        return AppSettings.searchEngine.searchURL(for: text)
    }

    /// True for "bbc.co.uk/news" and "10.0.0.5:8123", but not for "3.50", "me@example.com" or "what is node.js".
    private var looksLikeAddress: Bool {
        guard !contains(where: \.isWhitespace) else { return false }
        if isLocalNetworkAddress { return true }
        let host = split(whereSeparator: { "/?#".contains($0) }).first.map(String.init) ?? ""
        guard !host.contains("@") else { return false }
        let labels = (host.split(separator: ":").first ?? "").split(separator: ".", omittingEmptySubsequences: true)
        return labels.count > 1 && labels.last?.contains(where: \.isLetter) == true
    }

    /// True for "192.168.1.1", "10.0.0.5:8080/admin", "localhost:3000" and "nas.local".
    var isLocalNetworkAddress: Bool {
        let host = split(separator: "/", maxSplits: 1).first
            .map { String($0.split(separator: ":", maxSplits: 1).first ?? "") }?.lowercased() ?? ""
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { p in
            !p.isEmpty && p.count <= 3 && p.allSatisfy(\.isNumber) && (Int(p) ?? 256) <= 255
        }
    }

    /// True only for addresses that can't be on the public internet: home and office ranges,
    /// Tailscale's 100.64.0.0/10, this device, and .local names.
    var isPrivateNetworkHost: Bool {
        let host = lowercased()
        if host == "localhost" || host.hasSuffix(".local") { return true }
        let p = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard p.count == 4, let a = p[0], let b = p[1], p[2] != nil, p[3] != nil else { return false }
        return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b))
            || (a == 169 && b == 254) || (a == 100 && (64...127).contains(b))
    }
}
