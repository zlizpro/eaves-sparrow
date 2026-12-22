//
//  EavesSparrowHeader.swift
//  eavesparrow
//
//  Created by Harsh Vardhan  Goswami  on 04/08/24.
//

import Defaults
import SwiftUI

struct EavesSparrowHeader: View {
    @EnvironmentObject var vm: EavesSparrowViewModel
    @ObservedObject var batteryModel = BatteryStatusViewModel.shared
    @ObservedObject var coordinator = EavesSparrowViewCoordinator.shared
    @StateObject var tvm = ShelfStateViewModel.shared
    @ObservedObject var castModel = AppModel.shared
    var body: some View {
        HStack(spacing: 0) {
            HStack {
                if Defaults[.eavesparrowShelf] {
                    TabSelectionView()
                } else if vm.notchState == .open {
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)

            if vm.notchState == .open {
                Rectangle()
                    .fill(NSScreen.screen(withUUID: coordinator.selectedScreenUUID)?.safeAreaInsets.top ?? 0 > 0 ? .black : .clear)
                    .frame(width: vm.closedNotchSize.width)
                    .mask {
                        NotchShape()
                    }
            }

            HStack(spacing: 4) {
                if vm.notchState == .open {
                    if isHUDType(coordinator.sneakPeek.type) && coordinator.sneakPeek.show && Defaults[.showOpenNotchHUD] {
                        OpenNotchHUD(type: $coordinator.sneakPeek.type, value: $coordinator.sneakPeek.value, icon: $coordinator.sneakPeek.icon)
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    } else {
                        if Defaults[.showMirror] {
                            Button(action: {
                                vm.toggleCameraPreview()
                            }) {
                                Capsule()
                                    .fill(.black)
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        Image(systemName: "web.camera")
                                            .foregroundColor(.white)
                                            .padding()
                                            .imageScale(.medium)
                                    }
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                        // 投屏入口：常驻在齿轮左侧，点开刘海「投屏」面板；投屏进行中时图标带绿点
                        Button(action: {
                            withAnimation(.smooth) {
                                coordinator.currentView = coordinator.currentView == .cast ? .home : .cast
                            }
                        }) {
                            Capsule()
                                .fill(coordinator.currentView == .cast ? Color(nsColor: .secondarySystemFill) : .black)
                                .frame(width: 30, height: 30)
                                .overlay {
                                    ZStack(alignment: .topTrailing) {
                                        Image(systemName: "airplayvideo")
                                            .foregroundColor(.white)
                                            .padding()
                                            .imageScale(.medium)
                                        if castModel.nowPlaying != nil {
                                            Circle()
                                                .fill(Color.green)
                                                .frame(width: 6, height: 6)
                                                .offset(x: 2, y: -2)
                                        }
                                    }
                                }
                        }
                        .buttonStyle(PlainButtonStyle())
                        .hoverTip(L.t("投屏", "Cast"), alignTrailing: true, enabled: coordinator.currentView != .cast)
                        .help("Cast · 投屏")
                        // 鼠标移到投屏按钮也切到投屏面板
                        .onHover { hovering in
                            guard hovering, Defaults[.hoverSwitchTabs], coordinator.currentView != .cast else { return }
                            withAnimation(.smooth) {
                                coordinator.currentView = .cast
                            }
                        }
                        if Defaults[.settingsIconInNotch] {
                            Button(action: {
                                DispatchQueue.main.async {
                                    SettingsWindowController.shared.showWindow()
                                }
                                
                            }) {
                                Capsule()
                                    .fill(.black)
                                    .frame(width: 30, height: 30)
                                    .overlay {
                                        Image(systemName: "gear")
                                            .foregroundColor(.white)
                                            .padding()
                                            .imageScale(.medium)
                                    }
                            }
                            .buttonStyle(PlainButtonStyle())
                            .hoverTip(L.t("设置", "Settings"), alignTrailing: true)
                            .help(L.t("设置", "Settings"))
                        }
                        if Defaults[.showBatteryIndicator] {
                            EavesSparrowBatteryView(
                                batteryWidth: 30,
                                isCharging: batteryModel.isCharging,
                                isInLowPowerMode: batteryModel.isInLowPowerMode,
                                isPluggedIn: batteryModel.isPluggedIn,
                                levelBattery: batteryModel.levelBattery,
                                maxCapacity: batteryModel.maxCapacity,
                                timeToFullCharge: batteryModel.timeToFullCharge,
                                isForNotification: false
                            )
                        }
                    }
                }
            }
            .font(.system(.headline, design: .rounded))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .opacity(vm.notchState == .closed ? 0 : 1)
            .blur(radius: vm.notchState == .closed ? 20 : 0)
            .zIndex(2)
        }
        .foregroundColor(.gray)
        .environmentObject(vm)
    }

    func isHUDType(_ type: SneakContentType) -> Bool {
        switch type {
        case .volume, .brightness, .backlight, .mic:
            return true
        default:
            return false
        }
    }
}

#Preview {
    EavesSparrowHeader().environmentObject(EavesSparrowViewModel())
}
