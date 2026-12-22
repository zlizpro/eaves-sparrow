//
//  TodoManager.swift
//  eavesparrow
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

    /// 修改提醒时间（写回 dueDateComponents + EKAlarm）；due == nil 表示清除提醒
    func setDue(_ item: TodoItem, due: Date?) async {
        guard let r = store.calendarItem(withIdentifier: item.id) as? EKReminder else { return }
        if let due {
            r.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: due)
            r.alarms = [EKAlarm(absoluteDate: due)]
        } else {
            r.dueDateComponents = nil
            r.alarms = []
        }
        try? store.save(r, commit: true)
        NSLog("[todo] setDue title=%@ due=%@", r.title ?? "", due.map { "\($0)" } ?? "nil")
        await reload()
    }

    /// 勾选/取消完成（写回 Reminders）
    func toggle(_ item: TodoItem) async {
        guard let r = store.calendarItem(withIdentifier: item.id) as? EKReminder else { return }
        r.isCompleted = !r.isCompleted
        try? store.save(r, commit: true)
        await reload()
    }

    /// 从输入里解析提醒时间：「明天 9:00」「今天 18:30」「后天 8:00」「12/25 9:00」「12月25日 9:00」；
    /// 只写「9:00」= 今天该时刻（已过则明天）。返回清理后的标题 + 提醒时间。
    static func parseDue(from raw: String) -> (title: String, due: Date?) {
        let cal = Calendar.current
        let now = Date()
        var work = raw

        func regex(_ p: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: p) }
        func groups(_ m: NSTextCheckingResult, _ s: String) -> [String] {
            (0..<m.numberOfRanges).map { i in
                guard let r = Range(m.range(at: i), in: s) else { return "" }
                return String(s[r])
            }
        }
        func clean(_ m: NSTextCheckingResult, _ s: String) -> String {
            guard let r = Range(m.range, in: s) else { return s }
            return s.replacingCharacters(in: r, with: " ")
                .replacingOccurrences(of: "  ", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 1) 今天/明天/后天/大后天 [HH:mm]
        if let re = regex("(今天|明天|后天|大后天)\\s*(?:(\\d{1,2})[:：](\\d{2}))?"),
           let m = re.firstMatch(in: work, range: NSRange(work.startIndex..., in: work)) {
            let g = groups(m, work)
            let days: Int
            switch g[1] {
            case "今天": days = 0
            case "明天": days = 1
            case "后天": days = 2
            default: days = 3
            }
            let h = min(Int(g[2]) ?? 9, 23)
            let mi = min(Int(g[3]) ?? 0, 59)
            var d = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: now)) ?? now
            d = cal.date(bySettingHour: h, minute: mi, second: 0, of: d) ?? d
            work = clean(m, work)
            return (work.isEmpty ? L.t("待办", "To-do") : work, d)
        }

        // 1b) 英文：today / tomorrow / tonight / the day after tomorrow [at HH[:MM] [am|pm]]
        if let re = regex("(?i)\\b(today|tomorrow|tonight|the day after tomorrow)\\b(?:\\s+at)?\\s*(?:(\\d{1,2})(?:[:：](\\d{2}))?\\s*(am|pm)?)"),
           let m = re.firstMatch(in: work, range: NSRange(work.startIndex..., in: work)) {
            let g = groups(m, work)
            let word = g[1].lowercased()
            let days: Int
            switch word {
            case "today", "tonight": days = 0
            case "tomorrow": days = 1
            default: days = 2
            }
            var h = Int(g[2]) ?? (word == "tonight" ? 18 : 9)
            let mi = min(Int(g[3]) ?? 0, 59)
            let ap = g[4].lowercased()
            if ap == "pm", h < 12 { h += 12 }
            if ap == "am", h == 12 { h = 0 }
            let hour = min(max(h, 0), 23)
            var d = cal.date(byAdding: .day, value: days, to: cal.startOfDay(for: now)) ?? now
            d = cal.date(bySettingHour: hour, minute: mi, second: 0, of: d) ?? d
            work = clean(m, work)
            return (work.isEmpty ? L.t("待办", "To-do") : work, d)
        }

        // 2) M/d 或 M月d日 [HH:mm]
        if let re = regex("(\\d{1,2})[月/](\\d{1,2})[日号]?\\s*(?:(\\d{1,2})[:：](\\d{2}))?"),
           let m = re.firstMatch(in: work, range: NSRange(work.startIndex..., in: work)) {
            let g = groups(m, work)
            let mo = Int(g[1]) ?? 1, dy = Int(g[2]) ?? 1
            let h = min(Int(g[3]) ?? 9, 23), mi = min(Int(g[4]) ?? 0, 59)
            var comp = cal.dateComponents([.year], from: now)
            comp.month = mo; comp.day = dy; comp.hour = h; comp.minute = mi; comp.second = 0
            if let d = cal.date(from: comp) {
                work = clean(m, work)
                return (work.isEmpty ? L.t("待办", "To-do") : work, d)
            }
        }

        // 3) 只有 HH:mm
        if let re = regex("(?:^|\\s)(\\d{1,2})[:：](\\d{2})(?=\\s|$)"),
           let m = re.firstMatch(in: work, range: NSRange(work.startIndex..., in: work)) {
            let g = groups(m, work)
            let h = min(Int(g[1]) ?? 0, 23), mi = min(Int(g[2]) ?? 0, 59)
            var d = cal.date(bySettingHour: h, minute: mi, second: 0, of: now) ?? now
            if d <= now { d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
            work = clean(m, work)
            return (work.isEmpty ? L.t("待办", "To-do") : work, d)
        }

        let t = work.trimmingCharacters(in: .whitespacesAndNewlines)
        return (t, nil)
    }

    /// 快速添加一条待办（默认列表 = 系统「默认提醒事项列表」）；带时间则写 dueDate + EKAlarm 提醒
    @discardableResult
    func add(_ rawTitle: String, due explicitDue: Date? = nil) -> Bool {
        // explicitDue 来自小窗里的提醒选择（有则原样用，不再从标题里解析时间）
        let parsed: (title: String, due: Date?)
        if explicitDue != nil {
            parsed = (rawTitle, explicitDue)
        } else {
            parsed = Self.parseDue(from: rawTitle)
        }
        let title = parsed.title
        let due = parsed.due
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, hasAccess else { return false }
        let r = EKReminder(eventStore: store)
        r.title = t
        if let due {
            r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            r.alarms = [EKAlarm(absoluteDate: due)]
        }
        guard let cal = store.defaultCalendarForNewReminders() ?? store.calendars(for: .reminder).first else {
            return false
        }
        r.calendar = cal
        do {
            try store.save(r, commit: true)
        } catch {
            return false
        }
        NSLog("[todo] added title=%@ due=%@", t, due.map { "\($0)" } ?? "nil")
        Task { await reload() }
        return true
    }

    func delete(_ item: TodoItem) async {
        guard let r = store.calendarItem(withIdentifier: item.id) as? EKReminder else { return }
        try? store.remove(r, commit: true)
        await reload()
    }
}
