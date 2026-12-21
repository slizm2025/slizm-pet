import Foundation

// Match Memory.swift: include only the app and WebKit helpers started during this test.

func helpers() -> Set<pid_t> {
    var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 128)
    let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    var path = [CChar](repeating: 0, count: 4096)
    return Set(pids.prefix(Int(max(count, 0))).filter { pid in
        proc_pidpath(pid, &path, 4096) > 0 && String(cString: path).contains("/MacOS/com.apple.WebKit.")
    })
}
let before = helpers()
let process = Process()
process.executableURL = URL(fileURLWithPath: "target/debug/pet-app")
process.arguments = ["--probe"]
try process.run()
for (phase, seconds) in [("running", 5.0), ("sleep", 16.0), ("hidden", 16.0), ("resumed", 5.0), ("studio", 5.0)] {
    Thread.sleep(forTimeInterval: seconds)
    if !process.isRunning { break }
    var total: UInt64 = 0
    for pid in helpers().subtracting(before).union([process.processIdentifier]) {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            proc_pid_rusage(pid, RUSAGE_INFO_V4, UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
        }
        if result == 0 { total += info.ri_phys_footprint }
    }
    print("\(phase) footprint: \(total >> 20) MiB")
    fflush(stdout)
}
for _ in 0..<50 where process.isRunning { Thread.sleep(forTimeInterval: 0.1) }
if process.isRunning { process.terminate() }
process.waitUntilExit()
exit(process.terminationStatus)
