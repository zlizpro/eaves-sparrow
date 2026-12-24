//
//  MessAutoDelivery.swift
//  eavesparrow
//
//  投递四模式：剪贴板（NSPasteboard）/ 自动粘贴（CGEvent ⌘V）/
//  直接输入（CGEvent unicode 逐字，不占剪贴板）/ 回车（CGEvent Return）。
//  CGEvent 合成需要「辅助功能」授权；无授权时系统会静默丢弃事件。
//

import Foundation
import AppKit
import ApplicationServices

enum MessAutoDelivery {
    /// 「辅助功能」是否已授权（CGEvent 合成事件的前提）
    static var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    // MARK: - 剪贴板

    static func copyToClipboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    // MARK: - CGEvent 键盘

    /// 模拟 ⌘V 粘贴（内容 = 当前剪贴板）
    static func pasteWithCommandV() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let vKey: CGKeyCode = 9
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        down?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        usleep(12_000)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        up?.flags = .maskCommand
        up?.post(tap: .cghidEventTap)
    }

    /// 逐字直接输入（不占用剪贴板）：一个 unicode 键盘事件携带整串文本
    static func typeText(_ text: String) {
        let utf16 = Array(text.utf16)
        guard !utf16.isEmpty,
              let source = CGEventSource(stateID: .hidSystemState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false) else { return }
        utf16.withUnsafeBufferPointer { buf in
            down.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: buf.baseAddress!)
            up.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: buf.baseAddress!)
        }
        down.post(tap: .cghidEventTap)
        usleep(12_000)
        up.post(tap: .cghidEventTap)
    }

    /// 模拟按下 Return
    static func pressReturn() {
        guard let source = CGEventSource(stateID: .hidSystemState) else { return }
        let retKey: CGKeyCode = 36
        CGEvent(keyboardEventSource: source, virtualKey: retKey, keyDown: true)?.post(tap: .cghidEventTap)
        usleep(12_000)
        CGEvent(keyboardEventSource: source, virtualKey: retKey, keyDown: false)?.post(tap: .cghidEventTap)
    }
}
