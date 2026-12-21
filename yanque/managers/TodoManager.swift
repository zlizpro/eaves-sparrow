//
//  TodoManager.swift
//  yanque
//
//  Stage 4 / C2：待办 —— 直接吃系统 Reminders（EventKit），与 iPhone 同步靠 iCloud。
//  刘海「待办」tab 的 UI 数据源：全部未完成 + 已完成，按 未完成优先 → 截止日期 → 优先级 排序。
//

import EventKit
import SwiftUI

struct TodoItem: Identifiable, Equatable {
    let id: String
    let title: String
    let due: Date?
    let listTitle: String
    let isCompleted: Bool
    let priority: Int
}

@MainActor
final class TodoManager: ObservableObject {
    static let shared = TodoManager()

    @Published var items: [TodoItem] = []
    @Published var lists: [CalendarModel] = []
    @Published var authorization: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .reminder)
    @Published var loading = false

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    private init() {
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { await self?.reload() }
        }
    }

    deinit {
        if let o = observer { NotificationCenter.default.removeObserver(o) }
    }

    var hasAccess: Bool {
        let s = EKEventStore.authorizationStatus(for: .reminder)
        if #available(macOS 14.0, *) { return s == .fullAccess }
        return s == .authorized
    }

    /// 首次进 tab 时请求权限（.notDetermined），然后刷新
    func requestAccessIfNeeded() async {
        authorization = EKEventStore.authorizationStatus(for: .reminder)
        guard authorization == .notDetermined else {
            await reload()
            return
        }
        _ = try? await store.requestFullAccessToReminders()
        authorization = EKEventStore.authorizationStatus(for: .reminder)
        await reload()
    }

    func reload() async {
        authorization = EKEventStore.authorizationStatus(for: .reminder)
        guard hasAccess else {
            items = []
            lists = []
            return
        }
        loading = true
        defer { loading = false }

        lists = store.calendars(for: .reminder).map { CalendarModel(from: $0) }

        let ekReminders: [EKReminder] = await withCheckedContinuation { cont in
            let predicate = store.predicateForReminders(in: nil)
            store.fetchReminders(matching: predicate) { reminders in
                cont.resume(returning: reminders ?? [])
            }
        }

        var list = ekReminders.map { r -> TodoItem in
            TodoItem(id: r.calendarItemIdentifier,
                     title: r.title ?? "",
                     due: r.dueDateComponents?.date,
                     listTitle: r.calendar?.title ?? "",
                     isCompleted: r.isCompleted,
                     priority: r.priority)
        }
        list.sort { a, b in
            if a.isCompleted != b.isCompleted { return !a.isCompleted }
            switch (a.due, b.due) {
            case let (x?, y?): if x != y { return x < y }
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            if a.priority != b.priority { return a.priority < b.priority }
            return a.title < b.title
        }
        items = list
    }

    /// 勾选/取消完成（写回 Reminders）
    func toggle(_ item: TodoItem) async {
        guard let r = store.calendarItem(withIdentifier: item.id) as? EKReminder else { return }
        r.isCompleted = !r.isCompleted
        try? store.save(r, commit: true)
        await reload()
    }

    /// 快速添加一条待办（默认列表 = 系统「默认提醒事项列表」）
    @discardableResult
    func add(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, hasAccess else { return false }
        let r = EKReminder(eventStore: store)
        r.title = t
        guard let cal = store.defaultCalendarForNewReminders() ?? store.calendars(for: .reminder).first else {
            return false
        }
        r.calendar = cal
        do {
            try store.save(r, commit: true)
        } catch {
            return false
        }
        Task { await reload() }
        return true
    }

    func delete(_ item: TodoItem) async {
        guard let r = store.calendarItem(withIdentifier: item.id) as? EKReminder else { return }
        try? store.remove(r, commit: true)
        await reload()
    }
}
