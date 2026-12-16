import SwiftUI
import KKCore

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    @ObservedObject var hotkeyStatus: HotkeyStatusModel

    var body: some View {
        TabView {
            GeneralPane(model: model)
                .tabItem { Label("常规", systemImage: "gearshape") }
            PlannedPane(title: "截图", milestone: "M1 / M2")
                .tabItem { Label("截图", systemImage: "camera.viewfinder") }
            PlannedPane(title: "贴图", milestone: "M3")
                .tabItem { Label("贴图", systemImage: "pin") }
            PlannedPane(title: "标注", milestone: "M4 / M5")
                .tabItem { Label("标注", systemImage: "pencil.tip") }
            PlannedPane(title: "输出", milestone: "M5")
                .tabItem { Label("输出", systemImage: "square.and.arrow.up") }
            PlannedPane(title: "录屏", milestone: "M7")
                .tabItem { Label("录屏", systemImage: "record.circle") }
            HotkeysPane(model: model, status: hotkeyStatus)
                .tabItem { Label("快捷键", systemImage: "keyboard") }
            PlannedPane(title: "高级", milestone: "M8")
                .tabItem { Label("高级", systemImage: "slider.horizontal.3") }
        }
        .frame(width: 720, height: 560)
    }
}

struct PlannedPane: View {
    let title: String
    let milestone: String

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "hammer").font(.largeTitle).foregroundStyle(.secondary)
            Text("「\(title)」设置将在 \(milestone) 实现").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
