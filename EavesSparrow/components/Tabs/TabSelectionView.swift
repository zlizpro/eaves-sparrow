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
    @Namespace var animation
    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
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
