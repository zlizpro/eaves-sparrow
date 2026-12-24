//
//  Constants.swift
//  eavesparrow
//
//  Created by Richard Kunkli on 16/08/2024.
//

import KeyboardShortcuts
import SwiftUI

extension KeyboardShortcuts.Name {
    static let clipboardHistoryPanel = Self("clipboardHistoryPanel", default: .init(.c, modifiers: [.shift, .command]))
    static let toggleMicrophone = Self("toggleMicrophone", default: .init(.f5, modifiers: [.function]))
    static let decreaseBacklight = Self("decreaseBacklight", default: .init(.f1, modifiers: [.command]))
    static let increaseBacklight = Self("increaseBacklight", default: .init(.f2, modifiers: [.command]))
    static let toggleSneakPeek = Self("toggleSneakPeek", default: .init(.h, modifiers: [.command, .shift]))
    static let toggleNotchOpen = Self("toggleNotchOpen", default: .init(.i, modifiers: [.command, .shift]))
    static let quickNote = Self("quickNote", default: .init(.n, modifiers: [.command, .shift]))
    static let quickTodo = Self("quickTodo", default: .init(.t, modifiers: [.command, .shift]))
    static let clipboardHistory = Self("clipboardHistory", default: .init(.v, modifiers: [.command, .shift]))
    // [eavesparrow] 歌词快捷键（默认不绑，用户在 设置 → 快捷方式 里设）
    static let lyricsToggleDesktop = Self("lyricsToggleDesktop")
    static let lyricsOffsetIncrease = Self("lyricsOffsetIncrease")
    static let lyricsOffsetDecrease = Self("lyricsOffsetDecrease")
    static let lyricsSearch = Self("lyricsSearch")
}
