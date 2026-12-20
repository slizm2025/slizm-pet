import AppKit

@main
struct Smoke {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let codexURL = url.appendingPathExtension("codex")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: codexURL)
        }
        var now: TimeInterval = 1000
        let store = SantaStateStore(file: url, codexFile: codexURL, clock: { now })
        let cases: [(String, SantaState, String, StudioPhase)] = [
            ("SessionStart", .thinking, "新任务开始啦", .greeting),
            ("PreInvocation", .thinking, "整理思路中...", .thinking),
            ("PreToolUse", .reading, "翻阅文件", .reading),
            ("PreToolUse", .reading, "查阅资料", .searching),
            ("PreToolUse", .running, "浏览网页中", .searching),
            ("PreToolUse", .running, "执行命令", .running),
            ("PreToolUse", .coding, "编辑代码", .coding),
            ("PreToolUse", .coding, "绘制插画中", .drawing),
            ("PreToolUse", .running, "派发小精灵", .dispatch),
            ("PreToolUse", .running, "分派子任务", .dispatch),
            ("PreToolUse", .idle, "等你回复哦", .reply),
            ("PermissionRequest", .idle, "等待授权", .waiting),
            ("PostInvocation", .thinking, "检查进度中...", .checking),
            ("PostToolUse", .oops, "工具出错", .oops),
            ("Interrupt", .idle, "已中断", .paused),
            ("Stop", .idle, "已暂停，喝口可可", .paused),
            ("Stop", .celebrate, "本轮结束", .celebrate),
        ]
        for (event,state,label,expected) in cases {
            precondition(SantaSnapshot(state:state,label:label,event:event,updatedAt:now).phase == expected)
        }
        for phase in StudioPhase.allCases {
            store.preview(phase: phase)
            precondition(store.current.phase == phase && store.current.state == phase.base)
        }
        store.clearPreview()
        print("PASS: 16 preview phases and hook mapping")
        func send(_ state: SantaState) throws {
            let data = try JSONSerialization.data(withJSONObject: ["state": state.rawValue, "updatedAt": now])
            try data.write(to: url, options: .atomic)
            store.tick()
            precondition(!store.isManualPreview && store.current.state == state)
        }
        precondition(store.bubbleLines.isEmpty && store.lines.count == 2)
        try send(.idle)
        precondition(store.bubbleLines.isEmpty)
        now += 1
        try send(.sleep)
        precondition(store.bubbleLines.isEmpty)
        now += 1
        try send(.reading)
        precondition(store.bubbleLines.map(\.name) == ["Antigravity"])
        now += 5
        store.tick()
        precondition(store.bubbleLines.count == 1)
        store.preview(.oops)
        store.preview(.running)
        store.clearPreview()
        precondition(store.current.state == .reading)
        store.preview(.thinking)
        now += 1
        try send(.celebrate)
        now += 8
        store.tick()
        precondition(store.current.state == .idle)
        now += 90
        store.tick()
        precondition(store.current.state == .sleep)
        store.wake()
        precondition(store.current.state == .idle)
        store.preview(.sleep)
        store.wake()
        precondition(!store.isManualPreview && store.current.state == .idle)

        now += 1
        try send(.coding)
        func codex(_ state: SantaState, _ label: String) throws {
            let data = try JSONSerialization.data(withJSONObject: ["state": state.rawValue, "updatedAt": now, "label": label])
            try data.write(to: codexURL, options: .atomic)
            store.tick()
        }
        // The same timestamp across sources must not drop either event.
        try codex(.running, "执行命令")
        precondition(store.lines.map(\.state) == [.coding, .running])
        precondition(store.bubbleLines.map(\.name) == ["Antigravity", "Codex"])
        now += 1
        try codex(.celebrate, "本轮结束")
        precondition(store.current.state == .coding && store.lines[1].state == .celebrate)
        precondition(store.bubbleLines.map(\.name) == ["Antigravity"])
        now += 8
        store.tick()
        precondition(store.lines.map(\.state) == [.coding, .idle])
        precondition(store.bubbleLines.map(\.name) == ["Antigravity"])
        try codex(.oops, "工具出错")
        precondition(store.current.state == .oops)
        now += 6
        store.tick()
        precondition(store.current.state == .coding)
        try codex(.reading, "查阅资料")
        precondition(store.current.state == .reading)
        store.preview(.sleep)
        store.clearPreview()
        precondition(store.current.state == .reading)
        try Data("bad".utf8).write(to: url)
        store.tick()
        precondition(store.lines.map(\.state) == [.coding, .reading])
        now += 300
        store.tick()
        precondition(store.current.state == .idle)
        precondition(store.bubbleLines.isEmpty)
        try codex(.thinking, "思考中")
        precondition(store.bubbleLines.map(\.text) == ["Codex · 思考中"])
        now += 1
        try codex(.celebrate, "本轮结束")
        precondition(store.bubbleLines.first?.state == .celebrate)
        now += 2.5
        store.tick()
        precondition(store.bubbleLines.isEmpty && store.current.state == .celebrate)
        now += 5.5
        store.tick()
        precondition(store.bubbleLines.isEmpty)
        print("PASS: automatic bubble, no hover, single/dual agent, work > 3.2 seconds, completion and dismissal")
        print("PASS: independent events, priorities, expiration, preview recovery and malformed JSON")

        let sprites = SantaSprites()
        precondition(sprites.layers.count == SantaSprites.Part.allCases.count)
        for width in [150, 188, 235, 282] {
            let rect = NSRect(x: 0, y: 0, width: width, height: width)
            let canvas = SantaCanvasView(frame: rect)
            canvas.showSnow = false
            let ctx = CGContext(data: nil, width: width, height: width, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            // Sample the red hat, not floating props, to measure the actual pose.
            func hatHeight() -> CGFloat {
                let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
                for y in 0..<(width / 2) {
                    for x in (width / 3)..<(width * 2 / 3) {
                        let i = (y * width + x) * 4
                        if pixels[i+3] > 220 && Int(pixels[i]) > Int(pixels[i+1]) + 55 {
                            return CGFloat(width - y) * SantaCanvasView.logicalSize / CGFloat(width)
                        }
                    }
                }
                preconditionFailure("Missing Santa hat")
            }
            for quiet in [false, true] {
                canvas.quiet = quiet
                var seatedHeight: CGFloat = 0
                for state in SantaState.allCases {
                    canvas.state = state
                    for dt: CGFloat in [0.05, 0.30, 0.6] {
                        canvas.advanceSimulation(seconds: dt)
                        canvas.draw(rect)
                        let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
                        let opaque = (0..<(width * width)).filter { pixels[4 * $0 + 3] > 220 }.count
                        precondition(opaque > width * width / 6 && opaque < width * width / 2)
                        precondition(pixels[3] == 0)
                    }
                    switch state {
                    case .idle: seatedHeight = hatHeight()
                    case .sleep: precondition(hatHeight() <= seatedHeight + 4)
                    case .thinking, .reading, .coding, .running:
                        precondition(hatHeight() >= seatedHeight + 10, "Work pose too low: \(state)")
                    default: break
                    }
                }
                canvas.state = .thinking
                canvas.advanceSimulation(seconds: 0.45)
                for state in [SantaState.running, .thinking, .reading, .coding, .thinking] {
                    canvas.state = state
                    canvas.advanceSimulation(seconds: 0.12)
                    canvas.draw(rect)
                    precondition(hatHeight() >= seatedHeight + 10, "Sat down between tools")
                }
            }
            for state in SantaState.allCases {
                canvas.state = state
                canvas.advanceSimulation(seconds: 0.03)
            }
            canvas.triggerHappyWave()
            canvas.advanceSimulation(seconds: 0.3)
            canvas.draw(rect)
            NSGraphicsContext.current = nil
        }
        print("PASS: hook snapshots, previews, sleep/wake, 8 poses, 4 sizes, both motion modes, rapid switches")
        print("PASS: seated rest, standing work, continuous posture across tool switches")
    }
}
