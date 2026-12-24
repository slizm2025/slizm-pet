import Foundation

// Inspect executable names only. Shell wrappers can sit between the hook and the client.
func hookClient(codex: Bool, session: String?) -> PetClient? {
    let env = ProcessInfo.processInfo.environment
    if let value = env["SLIZMPET_CLIENT"], let client = PetClient(rawValue: value) { return client }
    #if HOOK_TEST
    let root = URL(fileURLWithPath: env["SANTA_TEST_DIR"] ?? "/dev/null")
    #else
    let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini")
    #endif
    if !codex, let client = PetClient.antigravity(session: session, root: root) { return client }
    #if !HOOK_TEST
    var pid = getppid()
    for _ in 0..<8 where pid > 1 {
        var path = [CChar](repeating: 0, count: 4096)
        if proc_pidpath(pid, &path, 4096) > 0 {
            let executable = String(cString: path).lowercased()
            let name = (executable as NSString).lastPathComponent
            if codex {
                if executable.contains("/codex.app/contents/") || executable.contains("/chatgpt.app/contents/") { return .desktop }
                if name == "codex" || name.hasPrefix("codex-aarch64-") || name.hasPrefix("codex-x86_64-") { return .cli }
            } else {
                if name == "agy" { return .cli }
                if executable.contains("/antigravity.app/contents/") { return .desktop }
            }
        }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { break }
        pid = pid_t(info.pbi_ppid)
    }
    #endif
    return nil
}

func publish(_ event: SantaEvent, file: String) throws {
    let fm = FileManager.default
    #if HOOK_TEST
    guard let path = ProcessInfo.processInfo.environment["SANTA_TEST_DIR"] else { return }
    let dir = URL(fileURLWithPath: path, isDirectory: true)
    #else
    let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/santa-pet", isDirectory: true)
    #endif
    try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    umask(0o077)
    var data = try JSONEncoder().encode(event)
    let snapshot = dir.appendingPathComponent(file)
    let journal = snapshot.appendingPathExtension("events")
    // Serialize rotation, append and snapshot publication, matching crates/pet-hooks.
    let lock = open(journal.path + ".lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    defer { if lock >= 0 { close(lock) } }
    var locked = false
    if lock >= 0 {
        for attempt in 0...60 {
            if flock(lock, LOCK_EX | LOCK_NB) == 0 {
                locked = true
                break
            }
            if attempt < 60 && errno == EWOULDBLOCK {
                usleep(2000)
            } else {
                break
            }
        }
    }
    if locked,
       let size = try? fm.attributesOfItem(atPath: journal.path)[.size] as? NSNumber,
       size.intValue >= 256 * 1024 {
        _ = rename(journal.path, journal.path + ".previous")
    }
    data.append(10)
    let fd = open(journal.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0o600)
    if fd >= 0 {
        var info = stat()
        if fstat(fd, &info) == 0 && (info.st_mode & 0o077) != 0 {
            _ = fchmod(fd, 0o600)
        }
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = write(fd, base.advanced(by: written), raw.count - written)
                if n > 0 { written += n }
                else if errno != EINTR { break }
            }
        }
        close(fd)
    }
    // Foundation's .atomic can inherit 0644 from legacy snapshots. Rename a new private file instead.
    let temp = dir.appendingPathComponent(".\(file).\(UUID().uuidString)")
    try data.write(to: temp, options: .withoutOverwriting)
    if rename(temp.path, snapshot.path) != 0 { try? fm.removeItem(at: temp) }
}
