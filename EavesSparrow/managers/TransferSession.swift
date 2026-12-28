//
//  TransferSession.swift
//  eavesparrow
//
//  扫码网页传的会话状态：
//  - 起 TransferServer（ephemeral 端口）+ 一次性 token（15 分钟无活动自动关闭）
//  - 局域网 IPv4 探测（跳过回环 / 169.254 / 虚拟网卡）
//  - 上传进度、收到的文件名（给 UI）
//  - 收到文件 → Bookmark → 塞进搁架（ShelfStateViewModel）
//

import Combine
import Defaults
import Foundation
import Network
import Security

@MainActor
final class TransferSession: ObservableObject {
    static let shared = TransferSession()

    struct Upload: Identifiable {
        let id = UUID()
        let name: String
        var received: Int64
        let total: Int64
        var progress: Double {
            total > 0 ? min(max(Double(received) / Double(total), 0), 1) : 0
        }
    }

    @Published private(set) var isActive = false
    @Published private(set) var token = ""
    @Published private(set) var port: UInt16 = 0
    @Published private(set) var host = ""
    @Published private(set) var uploads: [Upload] = []
    @Published private(set) var receivedNames: [String] = []
    @Published var lastError: String?

    private var server: TransferServer?
    private var idleTask: Task<Void, Never>?
    private var lastActivity = Date()
    /// 15 分钟无活动自动关闭
    private let ttl: TimeInterval = 15 * 60

    var url: URL? {
        guard isActive, !host.isEmpty, port > 0 else { return nil }
        return URL(string: "http://\(host):\(port)/?t=\(token)")
    }

    /// 给人看的短地址（不含 token）
    var shortURL: String {
        guard port > 0, !host.isEmpty else { return "" }
        return "http://\(host):\(port)"
    }

    private init() {}

    func toggle() {
        if isActive { stop() } else { start() }
    }

    // MARK: - 启停

    func start() {
        guard !isActive else { return }
        lastError = nil
        guard let ip = Self.lanIPv4Address() else {
            lastError = "未找到局域网地址（请确认已连接 Wi-Fi）"
            return
        }
        let t = Self.randomToken()
        let inbox = Self.inboxDirectory()
        try? FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)

        let provider: () -> [TransferServer.FileInfo] = { [weak self] in
            self?.currentFiles() ?? []
        }
        refreshFilesSnapshot()
        filesObserver = ShelfStateViewModel.shared.$items
            .sink { [weak self] _ in self?.refreshFilesSnapshot() }

        do {
            let srv = try TransferServer(
                token: t, inboxDir: inbox,
                maxFileSize: 2 * 1024 * 1024 * 1024, filesProvider: provider)

            srv.onPort = { [weak self] p in
                Task { @MainActor in
                    guard let self else { return }
                    self.token = t
                    self.host = ip
                    self.port = p
                    self.isActive = true
                    self.lastActivity = Date()
                }
            }
            srv.onUploadBegin = { [weak self] name, total in
                Task { @MainActor in self?.uploads.append(Upload(name: name, received: 0, total: total)) }
            }
            srv.onUploadProgress = { [weak self] name, received, total in
                Task { @MainActor in
                    guard let self else { return }
                    if let i = self.uploads.firstIndex(where: { $0.name == name }) {
                        self.uploads[i].received = received
                    } else {
                        self.uploads.append(Upload(name: name, received: received, total: total))
                    }
                }
            }
            srv.onUploadFinish = { [weak self] url, name in
                Task { @MainActor in
                    guard let self else { return }
                    self.lastActivity = Date()
                    self.uploads.removeAll { $0.name == name }
                    self.receivedNames.append(name)
                    self.addToShelf(url)
                    self.cleanupStaleUploadRows()
                }
            }
            srv.onActivity = { [weak self] in
                Task { @MainActor in self?.lastActivity = Date() }
            }

            server = srv
            srv.start()

            idleTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                    guard let self else { return }
                    if self.isActive, Date().timeIntervalSince(self.lastActivity) > self.ttl {
                        self.stop()
                        break
                    }
                }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    func stop() {
        idleTask?.cancel()
        idleTask = nil
        filesObserver?.cancel()
        filesObserver = nil
        server?.stop()
        server = nil
        isActive = false
        port = 0
        host = ""
        token = ""
        uploads = []
    }

    /// 上传完成后清掉残留的（同名的）旧行
    private func cleanupStaleUploadRows() {
        uploads.removeAll { u in receivedNames.contains(u.name) && u.received >= u.total }
    }

    // MARK: - 搁架桥接

    private func addToShelf(_ url: URL) {
        do {
            let data = try Bookmark(url: url).data
            let item = ShelfItem(kind: .file(bookmark: data), isTemporary: false)
            ShelfStateViewModel.shared.add([item])
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// 供 HTTP 服务（后台队列）读：搁架里可下载的文件（快照，避免 HTTP 线程 main.sync）
    private let filesLock = NSLock()
    private var filesSnapshot: [TransferServer.FileInfo] = []
    private var filesObserver: AnyCancellable?

    private func currentFiles() -> [TransferServer.FileInfo] {
        filesLock.lock(); defer { filesLock.unlock() }
        return filesSnapshot
    }

    private func refreshFilesSnapshot() {
        let snap = transferFiles()
        filesLock.lock()
        filesSnapshot = snap
        filesLock.unlock()
    }

    /// 主线程算一份：搁架里可下载的文件
    func transferFiles() -> [TransferServer.FileInfo] {
        var result: [TransferServer.FileInfo] = []
        let tvm = ShelfStateViewModel.shared
        for item in tvm.items {
            guard let url = tvm.resolveFileURL(for: item) else { continue }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { Int64($0) } ?? 0
            let name = item.displayName.isEmpty ? url.lastPathComponent : item.displayName
            result.append(TransferServer.FileInfo(id: item.id.uuidString, name: name, size: size, url: url))
        }
        return result
    }

    // MARK: - 工具

    static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func inboxDirectory() -> URL {
        let fm = FileManager.default
        let support = (try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        return support.appendingPathComponent("EavesSparrow/Inbox/\(df.string(from: Date()))", isDirectory: true)
    }

    /// 局域网 IPv4：跳过 loopback / link-local / 虚拟网卡（utun、awdl 等）
    static func lanIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var candidates: [(name: String, addr: String)] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            defer { ptr = p.pointee.ifa_next }
            let flags = Int32(p.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET)
            else { continue }
            var addr = sockaddr_in()
            memcpy(&addr, sa, MemoryLayout<sockaddr_in>.size)
            var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &addr.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN))
            let ip = String(cString: buf)
            let name = String(cString: p.pointee.ifa_name)
            candidates.append((name, ip))
        }

        let bad: [String] = ["127.", "169.254.", "198.18.", "198.19.", "0."]
        let skippedPrefixes = ["utun", "lo", "llw", "awdl", "anpi", "feth", "bridge", "ap", "gif", "stf"]
        let good = candidates.filter { c in
            !bad.contains(where: { c.addr.hasPrefix($0) })
                && !skippedPrefixes.contains(where: { c.name.hasPrefix($0) })
        }
        return (good.first(where: { $0.name.hasPrefix("en") }) ?? good.first)?.addr
    }
}
