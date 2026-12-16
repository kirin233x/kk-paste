import AppKit
import KKCore

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    private(set) var controller: AppController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.app.info("kkpaste 启动")
        controller = AppController()
        controller?.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.stop()
    }

    @objc func showOnboardingFromMenu() {
        controller?.router.perform(.showOnboarding)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller?.router.perform(.openSettings)
        return false
    }
}
