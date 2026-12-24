//
//  FileEventWatcher.swift
//  eavesparrow
//
//  FSEvents 目录监听（递归、文件级事件）。MessAuto 各监听源共用：
//  短信 / 邮件 / Spark / 通知中心。
//

import Foundation
import CoreServices

final class FileEventWatcher {
    private let paths: [String]
    private let latency: CFTimeInterval
    private let queue: DispatchQueue
    private let handler: ([String]) -> Void
    private var stream: FSEventStreamRef?

    /// handler 在内部串行队列上被调用，参数是发生变化的路径列表。
    init(paths: [String],
         latency: CFTimeInterval = 0.25,
         queue: DispatchQueue = DispatchQueue(label: "messauto.filewatcher", qos: .utility),
         handler: @escaping ([String]) -> Void) {
        self.paths = paths
        self.latency = latency
        self.queue = queue
        self.handler = handler
    }

    deinit { stop() }

    @discardableResult
    func start() -> Bool {
        guard stream == nil else { return true }
        var context = FSEventStreamContext(version: 0,
                                           info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil,
                                           release: nil,
                                           copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents
                           | kFSEventStreamCreateFlagUseCFTypes
                           | kFSEventStreamCreateFlagWatchRoot
                           | kFSEventStreamCreateFlagNoDefer)
        let callback: FSEventStreamCallback = { _, info, _, eventPaths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FileEventWatcher>.fromOpaque(info).takeUnretainedValue()
            // UseCFTypes → eventPaths 是 CFArray（CFString 元素）
            let array = unsafeBitCast(eventPaths, to: CFArray.self)
            let changed = (array as NSArray).compactMap { $0 as? String }
            watcher.handler(changed)
        }
        guard let stream = FSEventStreamCreate(kCFAllocatorDefault,
                                               callback,
                                               &context,
                                               paths as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                                               latency,
                                               flags) else {
            return false
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return false
        }
        self.stream = stream
        return true
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
