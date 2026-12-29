import SwiftUI
import WebKit

/// Hosts the active tab's WKWebView, pinned to every edge of the screen.
struct WebViewContainer: UIViewRepresentable {
    let tab: BrowserTab?

    func makeUIView(context: Context) -> ContainerView { ContainerView() }

    func updateUIView(_ view: ContainerView, context: Context) {
        view.show(tab?.webView)
        view.onWidthChange = { [weak tab] in tab?.applyZoom() }
    }

    final class ContainerView: UIView {
        private weak var current: WKWebView?
        var onWidthChange: (() -> Void)?
        private var lastWidth: CGFloat = 0

        override func layoutSubviews() {
            super.layoutSubviews()
            if abs(bounds.width - lastWidth) > 0.5 {
                lastWidth = bounds.width
                DispatchQueue.main.async { [weak self] in self?.onWidthChange?() }
            }
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .systemBackground
            insetsLayoutMarginsFromSafeArea = false
        }
        required init?(coder: NSCoder) { fatalError() }

        func show(_ webView: WKWebView?) {
            guard current !== webView || (webView != nil && webView?.superview !== self) else { return }
            lastWidth = 0
            // A tab that has moved to the other side is already in its new place, so leave it there.
            if current?.superview === self { current?.removeFromSuperview() }
            current = webView
            guard let webView else { return }
            webView.removeFromSuperview()
            webView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(webView)
            NSLayoutConstraint.activate([
                webView.topAnchor.constraint(equalTo: topAnchor),
                webView.bottomAnchor.constraint(equalTo: bottomAnchor),
                webView.leadingAnchor.constraint(equalTo: leadingAnchor),
                webView.trailingAnchor.constraint(equalTo: trailingAnchor),
            ])
        }
    }
}

extension View {
    /// Opts this view (and any toolbars inside it) out of the iPhone Duo trailing vertical bar.
    @ViewBuilder
    func duoNoVerticalBar() -> some View {
        if #available(iOS 27.1, *) {
            self.toolbarVerticalBehavior(.disabled)
        } else {
            self
        }
    }
}
