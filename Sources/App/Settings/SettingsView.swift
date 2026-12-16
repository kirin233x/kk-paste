import SwiftUI
import KKCore

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var hotkeyStatus: HotkeyStatusModel

    var body: some View {
        TabView {
            GeneralPane(model: model)
                .tabItem { Label("常规", systemImage: "gearshape") }
            CapturePane(model: model)
                .tabItem { Label("截图", systemImage: "camera.viewfinder") }
            PinPane(model: model)
                .tabItem { Label("贴图", systemImage: "pin") }
            AnnotationPane(model: model)
                .tabItem { Label("标注", systemImage: "pencil.tip") }
            OutputPane(model: model)
                .tabItem { Label("输出", systemImage: "square.and.arrow.up") }
            RecordingPane(model: model)
                .tabItem { Label("录屏", systemImage: "record.circle") }
            HotkeysPane(model: model, status: hotkeyStatus)
                .tabItem { Label("快捷键", systemImage: "keyboard") }
            AdvancedPane(model: model)
                .tabItem { Label("高级", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 720, height: 560)
    }
}
