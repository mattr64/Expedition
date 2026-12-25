import UIKit
import WebKit
import SwiftUI
import Observation

/// One file on its way down.
@MainActor
@Observable
final class DownloadItem: Identifiable {
    let id = UUID()
    let name: String
    let file: URL
    var fraction: Double = 0
    @ObservationIgnored let download: WKDownload
    @ObservationIgnored var observation: NSKeyValueObservation?

    init(name: String, file: URL, download: WKDownload) {
        self.name = name
        self.file = file
        self.download = download
    }
}

/// Fetches files the browser can't show, then asks where to save them.
@MainActor
@Observable
final class Downloads: NSObject {
    static let shared = Downloads()
    var items: [DownloadItem] = []
    /// Downloads that haven't been given a name yet (WebKit doesn't keep them alive itself).
    @ObservationIgnored private var starting: [WKDownload] = []

    /// Files wait here until they've been saved somewhere. Anything left from last time is cleared out.
    private let folder = FileManager.default.temporaryDirectory.appending(path: "Downloads")

    private override init() {
        super.init()
        try? FileManager.default.removeItem(at: folder)
    }

    func start(_ download: WKDownload) {
        download.delegate = self
        starting.append(download)
    }

    func cancel(_ item: DownloadItem) {
        item.download.cancel()
        finish(item, deleteFile: true)
    }

    private func item(for download: WKDownload) -> DownloadItem? { items.first { $0.download === download } }

    private func finish(_ item: DownloadItem, deleteFile: Bool) {
        item.observation = nil
        items.removeAll { $0.id == item.id }
        if deleteFile { try? FileManager.default.removeItem(at: item.file.deletingLastPathComponent()) }
    }
}

extension Downloads: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        defer { starting.removeAll { $0 === download } }
        let last = (suggestedFilename as NSString).lastPathComponent
        let name = ["", ".", "..", "/"].contains(last) ? "Download" : last
        var details = response.url?.host() ?? ""
        if response.expectedContentLength > 0 {
            let size = ByteCountFormatter.string(fromByteCount: response.expectedContentLength, countStyle: .file)
            details = details.isEmpty ? size : "\(size) from \(details)"
        }
        guard let host = Presenter.top,
              await Presenter.ask("Download “\(name)”?", message: details,
                                  buttons: [("Cancel", .cancel), ("Download", .default)], on: host).0 == 1 else { return nil }

        let folder = folder.appending(path: UUID().uuidString)
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        let item = DownloadItem(name: name, file: folder.appending(path: name), download: download)
        item.observation = download.progress.observe(\.fractionCompleted) { [weak item] progress, _ in
            let fraction = progress.fractionCompleted
            Task { @MainActor in item?.fraction = fraction }
        }
        items.append(item)
        return item.file
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        finish(item, deleteFile: false)
        Task {
            let host = await Presenter.whenFree()
            let picker = UIDocumentPickerViewController(forExporting: [item.file], asCopy: false)
            host.present(picker, animated: true)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        starting.removeAll { $0 === download }
        // No item means it was cancelled before it began.
        guard let item = item(for: download) else { return }
        finish(item, deleteFile: true)
        Task { await Presenter.tell("“\(item.name)” didn’t download", error.localizedDescription) }
    }
}

/// Small strip above the address bar while something is downloading.
struct DownloadStrip: View {
    let item: DownloadItem

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle")
            Text(item.name).lineLimit(1).truncationMode(.middle)
            Text(item.fraction, format: .percent.precision(.fractionLength(0)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Button { Downloads.shared.cancel(item) } label: {
                Image(systemName: "xmark").frame(width: 36, height: 36).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel Download")
        }
        .font(.footnote.weight(.medium))
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .background { Color.clear.glassEffect(.regular, in: Capsule()) }
    }
}
