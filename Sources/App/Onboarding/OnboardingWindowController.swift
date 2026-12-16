import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController: HostingWindowController<OnboardingView> {
    init(onFinish: @escaping () -> Void) {
        super.init(title: "kkpaste 权限与引导", rootView: OnboardingView(onFinish: onFinish))
    }
}
