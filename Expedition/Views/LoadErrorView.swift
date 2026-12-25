import SwiftUI

/// Why a page didn't load, in terms we can explain to the person using the app.
struct LoadError: Equatable {
    enum Kind { case refused, notFound, offline, timedOut, certificate, crashed, other }

    let url: URL
    let kind: Kind
    /// iOS's own wording, used when we have nothing better to say.
    let detail: String

    init(url: URL, error: NSError) {
        self.url = url
        detail = error.localizedDescription
        guard error.domain == NSURLErrorDomain else { kind = .other; return }
        switch error.code {
        case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost: kind = .refused
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: kind = .notFound
        case NSURLErrorNotConnectedToInternet: kind = .offline
        case NSURLErrorTimedOut: kind = .timedOut
        case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid: kind = .certificate
        default: kind = .other
        }
    }

    /// The page itself kept crashing.
    init(crashed url: URL) {
        self.url = url
        kind = .crashed
        detail = ""
    }

    var isLocal: Bool { url.host()?.isPrivateNetworkHost ?? false }

    /// "10.0.0.5:8123", or just the host when there's no port.
    var address: String {
        let host = url.host() ?? url.absoluteString
        return url.port.map { "\(host):\($0)" } ?? host
    }

    /// Only devices on the person's own network may skip the certificate check.
    var canContinue: Bool { kind == .certificate && isLocal && url.scheme == "https" }

    var title: String {
        switch kind {
        case .offline: isLocal ? "Can't reach your network" : "You're offline"
        case .certificate: "This connection isn't private"
        case .crashed: "This page keeps crashing"
        default: "This page didn't open"
        }
    }

    var message: String {
        switch kind {
        case .refused, .timedOut:
            if isLocal, url.port == nil {
                return "Nothing answered at \(address). Some devices need a port number on the end, like \(address):8080. The device's app or manual should tell you which one."
            }
            if isLocal { return "Nothing answered at \(address). Check that the device is on and the port number is right." }
            return kind == .timedOut ? "\(address) took too long to answer." : "\(address) isn't accepting connections at the moment."
        case .notFound:
            return "There's no website at \(address). Check the address for typing mistakes."
        case .offline:
            return isLocal
                ? "Check that you're on the same Wi-Fi as the device, and that Local Network is turned on for Expedition in the Settings app."
                : "Check your Wi-Fi or mobile data, then try again."
        case .certificate:
            return isLocal
                ? "\(address) uses a security certificate that iOS doesn't recognise. That's normal for routers and other devices at home. Only continue if you know this device."
                : "Expedition couldn't check that this is really \(address), so it didn't open the page. Someone could be trying to intercept your connection."
        case .crashed:
            return "It may be using too much memory. You can try it again, or close some other tabs first."
        case .other:
            return detail
        }
    }

    var symbol: String {
        switch kind {
        case .certificate: "lock.slash"
        case .offline: "wifi.slash"
        default: "exclamationmark.magnifyingglass"
        }
    }
}

/// Covers the previous page when a new one fails to load.
struct LoadErrorView: View {
    let tab: BrowserTab
    let error: LoadError

    var body: some View {
        ContentUnavailableView {
            Label(error.title, systemImage: error.symbol)
        } description: {
            Text(error.message)
        } actions: {
            Button("Try Again") { tab.reload() }
                .buttonStyle(.borderedProminent)
            if error.canContinue {
                Button("Continue Anyway") { tab.continueDespiteCertificate() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
    }
}
