//
//  TodoManager.swift
//  eavesparrow
//
//  M3: 待办逻辑已移入特性插件 feature-todo（MacPluginKit，dylib）——
//  Reminders 读写 + 日历同步（檐雀待办）。本文件 = 宿主侧门面（API 与抽取前一致）。
//

import EventKit
import Defaults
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

    private init() {}

    var hasAccess: Bool {
        let s = EKEventStore.authorizationStatus(for: .reminder)
        if #available(macOS 14.0, *) { return s == .fullAccess }
        return s == .authorized
    }

    /// 首次进 tab 时请求权限（.notDetermined），然后刷新
    func requestAccessIfNeeded() async {
        if authorization == .notDetermined {
            _ = await Task.detached(priority: .userInitiated) {
                FeatureRuntime.shared.call(.featureTodo, ["op": "request_access"])
            }.value
            authorization = EKEventStore.authorizationStatus(for: .reminder)
        }
        await reload()
    }

    /// 插件调用一律在后台队列（EventKit 同步等待不能堵主线程）
    private func call(_ req: [String: Any]) async -> [String: Any]? {
        await Task.detached(priority: .userInitiated) {
            FeatureRuntime.shared.call(.featureTodo, req)
        }.value
    }

    func reload() async {
        loading = true
        defer { loading = false }
        authorization = EKEventStore.authorizationStatus(for: .reminder)
        guard let res = await call(["op": "load"]) else {
            items = []
            lists = []
            return
        }
        let its = (res["items"] as? [[String: Any]]) ?? []
        items = its.compactMap { d in
            guard let id = d["id"] as? String else { return nil }
            let due: Date? = {
                if let n = d["due"] as? Double { return Date(timeIntervalSince1970: n) }
                if let n = d["due"] as? Int { return Date(timeIntervalSince1970: Double(n)) }
                return nil
            }()
            return TodoItem(id: id,
                            title: (d["title"] as? String) ?? "",
                            due: due,
                            listTitle: (d["listTitle"] as? String) ?? "",
                            isCompleted: (d["isCompleted"] as? Bool) ?? false,
                            priority: (d["priority"] as? Int) ?? 0)
        }
        let ls = (res["lists"] as? [[String: Any]]) ?? []
        lists = ls.compactMap { d in
            guard let id = d["id"] as? String else { return nil }
            return CalendarModel(id: id, account: "", title: (d["title"] as? String) ?? "",
                                 color: .systemBlue, isSubscribed: false, isReminder: true)
        }
    }

    /// 修改提醒时间（due == nil 表示清除提醒）
    func setDue(_ item: TodoItem, due: Date?) async {
        var req: [String: Any] = ["op": "set_due", "id": item.id]
        if let due { req["due"] = due.timeIntervalSince1970 } else { req["due"] = NSNull() }
        _ = await call(req)
        await reload()
        TodoCalendarSync.runIfEnabled()
    }

    /// 勾选/取消完成（写回 Reminders）
    func toggle(_ item: TodoItem) async {
        _ = await call(["op": "toggle", "id": item.id])
        await reload()
        TodoCalendarSync.runIfEnabled()
    }

    func delete(_ item: TodoItem) async {
        _ = await call(["op": "delete", "id": item.id])
        await reload()
        TodoCalendarSync.runIfEnabled()
    }

    /// 快速添加（默认列表 = 系统默认提醒事项列表）；due 非 nil 时不从标题解析时间
    @discardableResult
    func add(_ rawTitle: String, due explicitDue: Date? = nil) -> Bool {
        var req: [String: Any] = ["op": "add", "title": rawTitle]
        if let explicitDue { req["due"] = explicitDue.timeIntervalSince1970 } else { req["due"] = NSNull() }
        Task.detached(priority: .userInitiated) { [weak self] in
            _ = FeatureRuntime.shared.call(.featureTodo, req)
            await self?.reload()
            await MainActor.run { TodoCalendarSync.runIfEnabled() }
        }
        return true
    }

    /// 时间解析走插件（与抽取前 TodoManager.parseDue 行为一致）
    static func parseDue(from raw: String) -> (title: String, due: Date?) {
        if let res = FeatureRuntime.shared.call(.featureTodo, ["op": "parse_due", "raw": raw]),
           let title = res["title"] as? String {
            let due: Date? = {
                if let n = res["due"] as? Double { return Date(timeIntervalSince1970: n) }
                return nil
            }()
            return (title, due)
        }
        return (raw, nil)
    }
}

/// 待办 → 「檐雀待办」日历同步（插件 feature-todo 的 `sync_calendar` op）
/// 宿主触发点：TodoSettings 开关变更 / 待办增删改勾选后 / App 启动。
@MainActor
enum TodoCalendarSync {
    static func runIfEnabled() {
        guard Defaults[.todoCalendarSyncEnabled],
              FeatureRuntime.shared.isAvailable(.featureTodo) else { return }
        Task.detached(priority: .utility) {
            let res = FeatureRuntime.shared.call(.featureTodo, ["op": "sync_calendar", "calendarName": "檐雀待办"])
            let ok = (res?["ok"] as? Bool) ?? false
            if ok {
                let c = (res?["created"] as? Int) ?? 0
                let u = (res?["updated"] as? Int) ?? 0
                let r = (res?["removed"] as? Int) ?? 0
                let cf = (res?["conflicts"] as? [[String: Any]])?.count ?? 0
                Log.shared.info("todo calendar sync: created=\(c) updated=\(u) removed=\(r) conflicts=\(cf)")
            } else {
                Log.shared.info("todo calendar sync failed: \(res?["err"] as? String ?? "-")")
            }
        }
    }
}
