import AppKit

struct SessionNotifications {
    private let launched = Date().timeIntervalSince1970
    private var previous: [SessionKey: StudioPhase] = [:]
    private var last = -Double.infinity

    mutating func update(_ sessions: [SessionActivity], now: Double) -> Bool {
        // A transient tool failure must not suppress a subsequent task failure.
        defer {
            previous = Dictionary(uniqueKeysWithValues: sessions.compactMap { item in
                item.snapshot.phase == .oops && !item.ended ? nil : (item.key, item.snapshot.phase)
            })
        }
        guard now - last >= 4, sessions.contains(where: { item in
            let snap = item.snapshot
            return snap.updatedAt >= launched && (0...5).contains(now - snap.updatedAt)
                && previous[item.key] != snap.phase
                && ([.waiting, .reply, .celebrate].contains(snap.phase) || (snap.phase == .oops && item.ended))
        }) else { return false }
        last = now
        return true
    }
}

struct SessionKey: Hashable {
    let agent: Agent
    let id: String

    var deepLink: URL? {
        guard agent == .codex, let uuid = UUID(uuidString: id) else { return nil }
        return URL(string: "codex://threads/\(uuid.uuidString.lowercased())")
    }

    @MainActor func focus() {
        guard let app = agent.runningApp else { return }
        guard let link = deepLink, let bundle = app.bundleURL else { app.activate(options: []); return }
        NSWorkspace.shared.open([link], withApplicationAt: bundle, configuration: .init()) { _, error in
            if error != nil { DispatchQueue.main.async { app.activate(options: []) } }
        }
    }
}

struct SessionActivity: Equatable {
    var key: SessionKey
    var snapshot: SantaSnapshot
    let started: TimeInterval
    let project: String?
    let turn: String?
    let previousTurn: String?
    let fromLog: Bool
    var unclassified = false
    var ended: Bool { ["Stop", "Interrupt"].contains(snapshot.event) || snapshot.state == .celebrate }
    var line: StatusLine {
        StatusLine(name: key.agent.rawValue, state: snapshot.state, label: snapshot.label, phase: snapshot.phase, target: key)
    }
    func elapsed(_ now: TimeInterval) -> String {
        let seconds = Int(max(0, (ended ? snapshot.updatedAt : now) - started))
        return seconds >= 3600 ? String(format: "%d:%02d:%02d", seconds/3600, seconds/60%60, seconds%60)
            : String(format: "%02d:%02d", seconds/60, seconds%60)
    }
    static func first(_ a: Self, _ b: Self) -> Bool {
        (a.snapshot.priority, a.snapshot.updatedAt, a.key.agent.rawValue, a.key.id) >
        (b.snapshot.priority, b.snapshot.updatedAt, b.key.agent.rawValue, b.key.id)
    }
}

// Read only appended complete lines; cap catch-up after rotation or long periods offline.
struct EventTail {
    private var inode: ino_t = 0
    private var device: dev_t = 0
    private var offset: UInt64 = 0
    private var observed: UInt64 = 0
    private var skipPartial = false

    mutating func read(_ url: URL, limit: Int, rotated: Self? = nil, header: ((Data?) -> Void)? = nil, consume: (Data) -> Void) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return }
        let size = UInt64(info.st_size)
        if inode != info.st_ino || device != info.st_dev {
            // Continue the old journal after rename, including any unread suffix.
            if let rotated, rotated.inode == info.st_ino, rotated.device == info.st_dev {
                self = rotated
            } else {
                self = Self()
                inode = info.st_ino
                device = info.st_dev
            }
        }
        if size < observed { offset = 0; skipPartial = false }
        guard size != observed else { return }
        if size == 0 { observed = 0; return }
        guard size > offset else { return }
        if offset == 0, let header {
            let bytes = try? file.read(upToCount: 65536)
            header(bytes.flatMap { data in data.firstIndex(of: 10).map { data.subdata(in: 0..<$0) } })
        }
        // Include the preceding byte so a line exactly at the limit is not discarded.
        if size - offset > limit { offset = size - UInt64(limit) - 1; skipPartial = true }
        do {
            try file.seek(toOffset: offset)
            guard let bytes = try file.read(upToCount: Int(size-offset)) else { return }
            observed = offset + UInt64(bytes.count)
            var start = 0
            while let end = bytes[start...].firstIndex(of: 10) {
                if !skipPartial && end > start && end - start <= 65536 { consume(bytes.subdata(in: start..<end)) }
                skipPartial = false
                start = end + 1
            }
            offset += UInt64(start)
            if bytes.count - start > 65536 { offset += UInt64(bytes.count - start); skipPartial = true }
        } catch { return }
    }
}
