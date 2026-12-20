import Foundation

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
    // Only rotation needs a lock. Each process appends its record in one write.
    let lock = open(journal.path + ".lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    defer { if lock >= 0 { close(lock) } }
    if lock >= 0 && flock(lock, LOCK_EX | LOCK_NB) == 0,
       let size = try? fm.attributesOfItem(atPath: journal.path)[.size] as? NSNumber,
       size.intValue >= 256 * 1024 {
        _ = rename(journal.path, journal.path + ".previous")
    }
    data.append(10)
    let fd = open(journal.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_NONBLOCK, 0o600)
    if fd >= 0 {
        _ = data.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
        close(fd)
    }
    // Foundation's .atomic can inherit 0644 from legacy snapshots. Rename a new private file instead.
    let temp = dir.appendingPathComponent(".\(file).\(UUID().uuidString)")
    try data.write(to: temp, options: .withoutOverwriting)
    if rename(temp.path, snapshot.path) != 0 { try? fm.removeItem(at: temp) }
}
