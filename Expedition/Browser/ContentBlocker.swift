import Foundation
import WebKit

/// Compiles the bundled ad/tracker ruleset once and hands it to each tab.
@MainActor
final class ContentBlocker {
    static let shared = ContentBlocker()

    /// Bump when blocklist.json changes so the cached compiled list is rebuilt.
    private let identifier = "DuoBrowserBlocklist-v1"
    private(set) var ruleList: WKContentRuleList?
    private var waiters: [(WKContentRuleList?) -> Void] = []
    private var preparing = false

    func prepare() {
        guard ruleList == nil, !preparing else { return }
        preparing = true
        let store = WKContentRuleListStore.default()!
        store.lookUpContentRuleList(forIdentifier: identifier) { [weak self] list, _ in
            guard let self else { return }
            if let list {
                self.finish(list)
            } else {
                self.compile(into: store)
            }
        }
    }

    private func compile(into store: WKContentRuleListStore) {
        guard let url = Bundle.main.url(forResource: "blocklist", withExtension: "json"),
              let json = try? String(contentsOf: url, encoding: .utf8) else {
            finish(nil); return
        }
        store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) { [weak self] list, error in
            if let error { print("Content blocker failed to compile: \(error)") }
            self?.finish(list)
        }
    }

    private func finish(_ list: WKContentRuleList?) {
        ruleList = list
        preparing = false
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0(list) }
    }

    /// Calls back with the rule list as soon as it is ready.
    func whenReady(_ block: @escaping (WKContentRuleList?) -> Void) {
        if let ruleList { block(ruleList); return }
        waiters.append(block)
        prepare()
    }
}
