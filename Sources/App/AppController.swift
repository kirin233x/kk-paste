import AppKit
import KKCore

/// 应用的总协调者：持有各个子系统，并把 AppAction 注册到 ActionRouter。
@MainActor
final class AppController {
    let settings = SettingsModel()
    let hotkeyStatus = HotkeyStatusModel()
    let router = ActionRouter()
    lazy var capture = CaptureCoordinator(settings: settings)

    private var hotkeyCenter: HotkeyCenter?
    private var statusItem: StatusItemController?
    private var settingsWindow: SettingsWindowController?
    private var onboardingWindow: OnboardingWindowController?
    private var hotkeysSuspended = false

    func start() {
        ThemeApplier.apply(settings.settings.theme)
        registerActions()

        hotkeyCenter = HotkeyCenter { [weak self] action in
            self?.router.perform(action)
        }
        applyHotkeys()

        settings.onChange = { [weak self] old, new in
            self?.settingsDidChange(from: old, to: new)
        }

        NotificationCenter.default.addObserver(self, selector: #selector(recordingDidBegin),
                                               name: .kkShortcutRecordingDidBegin, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(recordingDidEnd),
                                               name: .kkShortcutRecordingDidEnd, object: nil)

        statusItem = StatusItemController(router: router)

        if let error = settings.loadError {
            Alerts.show(title: "设置文件已损坏",
                        message: "已恢复为默认设置。\(error)")
        }
        if !settings.settings.hasCompletedOnboarding || !Permissions.requiredPermissionsGranted {
            showOnboarding()
        }
    }

    func stop() {
        hotkeyCenter?.unregisterAll()
    }

    // MARK: - 动作注册

    private func registerActions() {
        router.register(.openSettings) { [weak self] in self?.showSettings() }
        router.register(.showOnboarding) { [weak self] in self?.showOnboarding() }
        router.register(.captureScreen) { [weak self] in self?.capture.start(.interactive) }
        router.register(.captureFullScreen) { [weak self] in self?.capture.start(.fullScreen) }
        hotkeyStatus.handled = router.handledActions
    }

    // MARK: - 快捷键

    private func applyHotkeys() {
        guard let center = hotkeyCenter, !hotkeysSuspended else { return }
        let handled = router.handledActions
        let bindings = settings.settings.hotkeys.resolved().filter { handled.contains($0.key) }
        let failures = center.update(bindings: bindings)
        hotkeyStatus.handled = handled
        hotkeyStatus.failures = failures
        for (action, status) in failures {
            Log.hotkey.error("注册快捷键失败 \(action.rawValue, privacy: .public): \(status)")
        }
    }

    @objc private func recordingDidBegin() {
        hotkeysSuspended = true
        hotkeyCenter?.unregisterAll()
    }

    @objc private func recordingDidEnd() {
        hotkeysSuspended = false
        applyHotkeys()
    }

    private func settingsDidChange(from old: AppSettings, to new: AppSettings) {
        if old.theme != new.theme { ThemeApplier.apply(new.theme) }
        if old.hotkeys != new.hotkeys { applyHotkeys() }
    }

    // MARK: - 窗口

    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settings, hotkeyStatus: hotkeyStatus)
        }
        settingsWindow?.present()
    }

    func showOnboarding() {
        if onboardingWindow == nil {
            onboardingWindow = OnboardingWindowController { [weak self] in
                self?.settings.update { $0.hasCompletedOnboarding = true }
                self?.onboardingWindow?.close()
            }
        }
        onboardingWindow?.present()
    }
}
