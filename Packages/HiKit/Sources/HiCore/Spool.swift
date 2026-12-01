import Foundation

/// 采集落盘队列：扩展（分享、控件、锁屏相机）和 App Intents 把采集写成 spool 条目，
/// 主 App 前台/被唤醒时统一收件入 Vault。原则 R8：先落盘后处理，永不丢。
///
/// 目录结构：<root>/<id>/ 下放 entry.json + 附件；写入时先写到 <root>/.tmp-<id>，完成后原子 rename。
public struct Spool: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    public struct Entry: Codable, Sendable {
        public var id: String
        public var createdAt: Date
        public var kind: MemoryItem.Kind
        public var entry: MemoryItem.Entry
        public var userText: String?
        public var contentText: String?
        public var url: String?
        public var sourceApp: String?
        /// 附件文件名（位于条目目录内）及 MIME。
        public var files: [File]
        /// 用户在分享时选择了"Command"并附了一句指令（可选）。
        public var command: String?

        public struct File: Codable, Sendable {
            public var name: String
            public var mime: String
            public init(name: String, mime: String) { self.name = name; self.mime = mime }
        }

        public init(id: String = MemoryItem.newID(), createdAt: Date = Date(), kind: MemoryItem.Kind, entry: MemoryItem.Entry,
                    userText: String? = nil, contentText: String? = nil, url: String? = nil, sourceApp: String? = nil,
                    files: [File] = [], command: String? = nil) {
            self.id = id; self.createdAt = createdAt; self.kind = kind; self.entry = entry
            self.userText = userText; self.contentText = contentText; self.url = url; self.sourceApp = sourceApp
            self.files = files; self.command = command
        }
    }

    /// 写入一个条目。`attach` 回调拿到临时目录，把附件写进去并返回文件清单。
    @discardableResult
    public func write(_ entry: Entry, attach: (URL) throws -> [Entry.File] = { _ in [] }) throws -> URL {
        let fm = FileManager.default
        let tmp = root.appendingPathComponent(".tmp-\(entry.id)", isDirectory: true)
        try? fm.removeItem(at: tmp)
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        var e = entry
        e.files += try attach(tmp)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        try enc.encode(e).write(to: tmp.appendingPathComponent("entry.json"), options: .atomic)
        let final = root.appendingPathComponent(entry.id, isDirectory: true)
        try fm.moveItem(at: tmp, to: final)
        return final
    }

    /// 已完成写入的条目（按时间序）。
    public func pending() -> [(dir: URL, entry: Entry)] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dirs
            .filter { !$0.lastPathComponent.hasPrefix(".") }
            .compactMap { d in
                guard let data = try? Data(contentsOf: d.appendingPathComponent("entry.json")),
                      let e = try? dec.decode(Entry.self, from: data) else { return nil }
                return (d, e)
            }
            .sorted { $0.entry.createdAt < $1.entry.createdAt }
    }

    public func remove(_ dir: URL) { try? FileManager.default.removeItem(at: dir) }
}

/// 把 spool 条目收进 Vault。
public struct Ingestor: Sendable {
    public let vault: Vault
    public let spool: Spool

    public init(vault: Vault, spool: Spool) { self.vault = vault; self.spool = spool }

    @discardableResult
    public func drain() -> [MemoryItem] {
        var out: [MemoryItem] = []
        for (dir, e) in spool.pending() {
            do {
                var assets: [MemoryItem.Asset] = []
                for f in e.files {
                    let src = dir.appendingPathComponent(f.name)
                    guard FileManager.default.fileExists(atPath: src.path) else { continue }
                    let (path, bytes) = try vault.importFile(src, preferredName: "\(e.id)-\(f.name)")
                    assets.append(.init(role: .original, path: path, mime: f.mime, bytes: bytes))
                }
                var item = MemoryItem(id: e.id, kind: e.kind, capturedAt: e.createdAt, entry: e.entry,
                                      userText: e.userText ?? e.command, contentText: e.contentText,
                                      sourceApp: e.sourceApp, url: e.url, assets: assets)
                item.title = Titler.title(for: item)
                try vault.upsert(item)
                spool.remove(dir)
                out.append(item)
            } catch {
                // 留在 spool 里，下次再试（R8）。
                continue
            }
        }
        return out
    }
}
