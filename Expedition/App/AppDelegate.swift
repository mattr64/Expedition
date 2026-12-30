import UIKit
import SwiftUI
import SwiftData

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    /// The app's one window, for keyboard shortcuts.
    weak var scene: SceneDelegate?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        ContentBlocker.shared.prepare()
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let config = UISceneConfiguration(name: "Default", sessionRole: connectingSceneSession.role)
        config.delegateClass = SceneDelegate.self
        return config
    }

    override func buildMenu(with builder: UIMenuBuilder) {
        super.buildMenu(with: builder)
        if builder.system == .main { KeyboardMenus.build(with: builder) }
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private(set) var browser: BrowserModel?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        let container = Persistence.makeContainer()
        let browser = BrowserModel(context: container.mainContext)
        self.browser = browser

        let root = RootView()
            .environment(browser)
            .modelContainer(container)
        let host = DuoHostingController(rootView: AnyView(root))
        host.safeAreaRegions = .container   // the keyboard is KeyboardWatcher's job
        let keyboard = KeyboardWatcher { [weak browser] docked, floating in
            withAnimation(.smooth(duration: 0.25)) {
                browser?.dockedKeyboard = docked
                browser?.floatingKeyboard = floating
            }
        }
        keyboard.frame = host.view.bounds
        keyboard.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.view.addSubview(keyboard)

        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = host
        window.makeKeyAndVisible()
        self.window = window
        (UIApplication.shared.delegate as? AppDelegate)?.scene = self

        if let url = connectionOptions.urlContexts.first?.url { browser.openInNewTab(url) }
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        if let url = URLContexts.first?.url { browser?.openInNewTab(url) }
    }

    // Private pages are covered whenever the app isn't in front, so they don't show in the app switcher.
    func sceneWillResignActive(_ scene: UIScene) { browser?.privateCovered = true }
    func sceneDidBecomeActive(_ scene: UIScene) { browser?.privateCovered = false }

    func sceneDidEnterBackground(_ scene: UIScene) {
        browser?.saveSession()
    }
}

/// Root hosting controller. Opts out of the iPhone Duo "vertical bar" so the
/// system never reserves a strip on the trailing edge when folded, and lets
/// content run under every edge.
final class DuoHostingController: UIHostingController<AnyView> {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        if #available(iOS 27.1, *) {
            setNeedsUpdateOfVerticalBarConfiguration()
        }
    }

    @available(iOS 27.1, *)
    override var preferredVerticalBarBehavior: UIVerticalBarBehavior { .disabled }

    @available(iOS 27.1, *)
    override var childForPreferredVerticalBarBehavior: UIViewController? { nil }
}
