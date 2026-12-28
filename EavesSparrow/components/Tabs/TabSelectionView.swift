//
//  TabSelectionView.swift
//  eavesparrow
//
//  Created by Hugo Persson on 2024-08-25.
//

import Defaults
import SwiftUI

struct TabModel: Identifiable {
    let id = UUID()
    let label: String
    let icon: String
    let view: NotchViews
}

let tabs = [
    TabModel(label: L.t("主页", "Home"), icon: "house.fill", view: .home),
    TabModel(label: L.t("文件架", "Shelf"), icon: "tray.fill", view: .shelf),
    TabModel(label: L.t("剪贴板", "Clipboard"), icon: "doc.on.clipboard", view: .clipboard),
    TabModel(label: L.t("待办", "Todo"), icon: "checklist", view: .todo),
    TabModel(label: L.t("笔记", "Notes"), icon: "pencil.line", view: .notes)
]

struct TabSelectionView: View {
    @ObservedObject var coordinator = EavesSparrowViewCoordinator.shared
    @ObservedObject private var installer = PluginInstaller.shared
    @Namespace var animation

    /// 特性插件门控：未安装的插件对应的页签整签隐藏（F-03/F-07）
    private var visibleTabs: [TabModel] {
        tabs.filter { tab in
            switch tab.view {
            case .clipboard: return installer.installed[.featureClipboard] != nil
            case .todo: return installer.installed[.featureTodo] != nil
            case .notes: return installer.installed[.featureNotes] != nil
            default: return true
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(visibleTabs) { tab in
                    TabButton(label: tab.label, icon: tab.icon, selected: coordinator.currentView == tab.view) {
                        withAnimation(.smooth) {
                            coordinator.currentView = tab.view
                        }
                    }
                    .frame(height: 26)
                    .foregroundStyle(tab.view == coordinator.currentView ? .white : .gray)
                    // 鼠标移到 tab 上即切换（不用点）
                    .onHover { hovering in
                        guard hovering, Defaults[.hoverSwitchTabs], coordinator.currentView != tab.view else { return }
                        withAnimation(.smooth) {
                            coordinator.currentView = tab.view
                        }
                    }
                    .background {
                        if tab.view == coordinator.currentView {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                        } else {
                            Capsule()
                                .fill(coordinator.currentView == tab.view ? Color(nsColor: .secondarySystemFill) : Color.clear)
                                .matchedGeometryEffect(id: "capsule", in: animation)
                                .hidden()
                        }
                    }
            }
        }
    }
}

struct TabPlaceholderView: View {
    let icon: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
            Text(title)
                .font(.headline)
                .foregroundStyle(.white)
            Text(subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 6)
    }
}

#Preview {
    EavesSparrowHeader().environmentObject(EavesSparrowViewModel())
}
