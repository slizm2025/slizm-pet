import AppKit
import WebKit

// Run without launching other WebKit apps: count only newly started helpers.
private func helpers() -> [pid_t: String] {
    var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 128)
    let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
    var found = [pid_t: String]()
    var path = [CChar](repeating: 0, count: 4096)
    for pid in pids.prefix(Int(max(count, 0))) where proc_pidpath(pid, &path, 4096) > 0 {
        let name = String(cString: path)
        if name.contains("/MacOS/com.apple.WebKit.") { found[pid] = String(name.split(separator: ".").last!) }
    }
    return found
}

@main struct MemoryTest {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let existing = helpers()
            let panel = NSPanel(contentRect: NSRect(x: 36, y: 120, width: 150, height: 150),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.ignoresMouseEvents = true
            panel.level = .floating
            let canvas = SantaCanvasView(frame: panel.contentView!.bounds)
            panel.contentView = canvas
            canvas.skin = .fortune
            panel.orderFrontRegardless()
            canvas.startAnimating()
            func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
            @MainActor func show(_ phase: StudioPhase) {
                canvas.display(SantaSnapshot(state: phase.base, label: "", event: "", updatedAt: 0, overridePhase: phase), dual: true)
            }
            @MainActor func checkReady() async {
                for _ in 0..<100 {
                    if canvas.subviews.compactMap({ $0 as? StudioView }).first?.ready == true { return }
                    await wait(0.1)
                }
                fatalError("3D scene failed to start")
            }
            func sample(_ label: String) {
                var processes = helpers().filter { existing[$0.key] == nil }
                processes[getpid()] = "App"
                var total: UInt64 = 0, rss: UInt64 = 0
                var details = [String]()
                for (pid, name) in processes.sorted(by: { $0.key < $1.key }) {
                    var info = rusage_info_v4()
                    let result = withUnsafeMutablePointer(to: &info) {
                        proc_pid_rusage(pid, RUSAGE_INFO_V4, UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
                    }
                    guard result == 0 else { continue }
                    total += info.ri_phys_footprint
                    rss += info.ri_resident_size
                    details.append("\(name)[\(pid)]=\(info.ri_phys_footprint >> 20)/\(info.ri_lifetime_max_phys_footprint >> 20)")
                }
                print("\(label): footprint=\(total >> 20) MiB RSS=\(rss >> 20) MiB current/peak", details.joined(separator: " "))
                fflush(stdout)
            }
            await checkReady()
            show(.running)
            await wait(5)
            sample("running")
            for cycle in 1...3 {
                for phase in StudioPhase.allCases { show(phase); await wait(0.7) }
                sample("cycle \(cycle)")
            }
            canvas.stopAnimating()
            panel.orderOut(nil)
            await wait(16)
            sample("hidden")
            precondition(!canvas.subviews.contains { $0 is StudioView })
            panel.orderFrontRegardless()
            canvas.startAnimating()
            await checkReady()
            show(.coding)
            await wait(3)
            sample("resumed")
            canvas.display(SantaSnapshot(state: .sleep, label: "", event: "rest", updatedAt: 0), dual: false)
            await wait(16)
            sample("deep sleep")
            precondition(!canvas.subviews.contains { $0 is StudioView })
            let still = canvas.subviews.compactMap { $0 as? NSImageView }.first!
            precondition(still.image?.isValid == true && still.hitTest(NSPoint(x: 75, y: 75)) == nil)
            canvas.quiet = true
            precondition(still.layer?.animation(forKey: "breath") == nil)
            canvas.triggerHappyWave()
            show(.reading)
            show(.checking)
            await checkReady()
            let stage = canvas.subviews.compactMap { $0 as? StudioView }.first!
            let web = stage.subviews.compactMap { $0 as? WKWebView }.first!
            let ok = try! await web.evaluateJavaScript("pet.status().state==='checking' && pet.status().quiet && pet.status().dual && pet.status().visible")
            precondition(ok as? Bool == true && still.superview == nil)
            print("PASS: hidden release, breathing pose, input passthrough and latest task on wake")
            app.terminate(nil)
        }
        app.run()
    }
}
