import AppKit
import KKCore

/// 所有 AppAction 的统一分发点。快捷键、菜单、触发角、CLI 都调用 perform(_:)。
@MainActor
final class ActionRouter {
    private var handlers: [AppAction: () -> Void] = [:]

    func register(_ action: AppAction, handler: @escaping () -> Void) {
        handlers[action] = handler
    }

    var handledActions: Set<AppAction> { Set(handlers.keys) }

    func canPerform(_ action: AppAction) -> Bool { handlers[action] != nil }

    func perform(_ action: AppAction) {
        guard let handler = handlers[action] else {
            Log.app.error("动作尚未实现：\(action.rawValue, privacy: .public)")
            NSSound.beep()
            return
        }
        Log.app.debug("执行动作：\(action.rawValue, privacy: .public)")
        handler()
    }
}
