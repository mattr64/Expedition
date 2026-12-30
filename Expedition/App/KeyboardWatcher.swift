import UIKit

/// Tells the browser where the keyboard is. SwiftUI makes room for a floating keyboard as if it were
/// docked, which leaves a big gap under the page, so Expedition does this for itself.
final class KeyboardWatcher: UIView {
    private let marker = UIView()
    private let changed: (_ docked: CGFloat, _ floating: CGRect?) -> Void
    private var last: (CGFloat, CGRect?) = (0, nil)

    init(changed: @escaping (_ docked: CGFloat, _ floating: CGRect?) -> Void) {
        self.changed = changed
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        marker.isHidden = true
        marker.translatesAutoresizingMaskIntoConstraints = false
        addSubview(marker)
        keyboardLayoutGuide.followsUndockedKeyboard = true
        NSLayoutConstraint.activate([
            marker.topAnchor.constraint(equalTo: keyboardLayoutGuide.topAnchor),
            marker.bottomAnchor.constraint(equalTo: keyboardLayoutGuide.bottomAnchor),
            marker.leadingAnchor.constraint(equalTo: keyboardLayoutGuide.leadingAnchor),
            marker.trailingAnchor.constraint(equalTo: keyboardLayoutGuide.trailingAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let frame = marker.frame
        // Docked: right across the bottom. With no keyboard, the guide is just the bottom safe area.
        let isDocked = frame.width >= bounds.width - 1 && frame.maxY >= bounds.maxY - 1
        let now: (CGFloat, CGRect?) = isDocked ? (max(0, bounds.maxY - frame.minY - safeAreaInsets.bottom), nil) : (0, frame)
        guard now != last else { return }
        last = now
        DispatchQueue.main.async { [changed] in changed(now.0, now.1) }
    }
}
