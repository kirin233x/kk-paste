import AppKit
import SwiftUI

@MainActor
final class SettingsWindowController: HostingWindowController<SettingsView> {
    init(settings: SettingsModel, hotkeyStatus: HotkeyStatusModel) {
        super.init(title: "kkpaste 设置", rootView: SettingsView(model: settings, hotkeyStatus: hotkeyStatus))
    }
}
