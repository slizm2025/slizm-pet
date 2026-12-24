import AppKit
import WebKit

@main
struct BubbleTest {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(app); app.terminate(nil) }
            catch { fatalError(String(describing: error)) }
        }
        app.run()
    }

    @MainActor static func run(_ app: NSApplication) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.json"), c = dir.appendingPathComponent("c.json")
        var now: TimeInterval = 100
        UserDefaults.standard.register(defaults: ["slizmpet.pinBubble": true, "slizmpet.scale": 0.8, "slizmpet.skin": "santa"])
        let store = SantaStateStore(file: a, codexFile: c, clock: { now })
        let ctrl = SantaWindowController(store: store)
        let bubble = app.windows.flatMap { $0.contentView?.subviews ?? [] }.compactMap { $0 as? SantaBubbleView }.first!
        let canvas = bubble.superview!.subviews.compactMap { $0 as? SantaCanvasView }.first!
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
        func emit(_ file: URL, _ state: String, _ label: String, _ event: String = "") async throws {
            now += 1
            let data = try JSONSerialization.data(withJSONObject: ["state":state,"label":label,"updatedAt":now,"event":event])
            try data.write(to:file,options:.atomic)
            await wait(0.62)
        }
        let panel = bubble.window!
        let screen = NSScreen.main!.visibleFrame
        // Exercise real NSPanel rounding while the test window is still offscreen.
        let center = NSPoint(x: screen.midX.rounded() - 110, y: screen.midY.rounded() - 130)
        func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point), modifierFlags: [],
                               timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0,
                               clickCount: 1, pressure: 1)!
        }
        for (sx, sy) in [(-1,-1), (-1,1), (1,-1), (1,1)] {
            for count in [8, 80, 240] {
                panel.setFrameOrigin(center)
                let start = NSPoint(x: center.x + 91.5, y: center.y + 83.25)
                func point(_ distance: CGFloat) -> NSPoint {
                    NSPoint(x: start.x + CGFloat(sx)*distance, y: start.y + CGFloat(sy)*distance)
                }
                canvas.mouseDown(with: event(.leftMouseDown, at: start))
                canvas.drag(to: point(1))
                precondition(panel.frame.origin == center)
                for step in 1...count {
                    let distance = CGFloat(step)*60/CGFloat(count)
                    canvas.drag(to: point(distance))
                    if distance > 2 {
                        precondition(abs(panel.frame.minX - center.x - CGFloat(sx)*distance) <= 0.5)
                        precondition(abs(panel.frame.minY - center.y - CGFloat(sy)*distance) <= 0.5)
                    }
                }
                precondition(panel.frame.origin == NSPoint(x: center.x + CGFloat(sx)*60, y: center.y + CGFloat(sy)*60))
                canvas.drag(to: start)
                precondition(panel.frame.origin == center)
                canvas.mouseUp(with: event(.leftMouseUp, at: point(3)))
                precondition(panel.frame.origin == NSPoint(x: center.x + CGFloat(sx)*3, y: center.y + CGFloat(sy)*3))
            }
        }
        print("PASS: all four diagonals, 8/80/240 samples per 60 pt, threshold, reversal and release")
        panel.setFrameOrigin(NSPoint(x: NSEvent.mouseLocation.x > screen.midX ? screen.minX : screen.maxX-panel.frame.width, y: screen.minY))
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0.01
        ctrl.show()
        let stage = canvas.subviews.compactMap { $0 as? StudioView }.first!
        let web = stage.subviews.compactMap { $0 as? WKWebView }.first!
        func check(_ expression: String) async throws {
            let result = try await web.evaluateJavaScript(expression)
            guard result as? Bool == true else { NSLog("Failed: %@",expression);exit(1) }
        }
        store.start()
        defer { store.stop();ctrl.stop(); panel.orderOut(nil) }
        for _ in 0..<120 where !stage.ready { await wait(0.1) }
        guard stage.ready else { NSLog("3D scene not ready");exit(1) }
        try await check("pet.status().bones===23 && pet.status().visible")
        precondition(bubble.alphaValue == 0 && !canvas.isHovered)
        canvas.mouseEntered(with: event(.mouseMoved, at: center))
        await wait(0.35)
        precondition(canvas.isHovered && bubble.alphaValue == 0 && bubble.lines.isEmpty)
        canvas.mouseExited(with: event(.mouseMoved, at: center))
        print("PASS: legacy pin and pointer hover do not reveal idle agents")
        let normalSize = panel.frame.size
        let mini = bubble.superview!.subviews.compactMap { $0 as? SantaEdgePet }.first!
        func menu() -> NSMenu { mini.contextMenu!() }
        func perform(_ title: String, in menu: NSMenu) {
            let index = menu.indexOfItem(withTitle: title)
            precondition(index >= 0, "Missing command: \(title)")
            menu.performActionForItem(at: index)
        }
        let idle = menu()
        precondition(idle.item(withTitle: "退出 SlizmPet")?.keyEquivalent == "q")
        precondition(idle.items.filter { !$0.isSeparatorItem }.count == 8)
        precondition(idle.items.filter { !$0.isSeparatorItem }.allSatisfy { $0.image != nil }, "Missing menu symbol")
        precondition(idle.items.compactMap { $0.representedObject as? StatusLine }.isEmpty)
        let skins = idle.item(withTitle: "切换角色 · 锦福")!.submenu!
        precondition(skins.items.compactMap { $0.representedObject as? String } == ["fortune", "studio"])
        precondition(skins.items.allSatisfy { $0.image?.size.height == 24 })
        precondition(skins.items.map(\.state) == [.on, .off])
        let sizes = idle.item(withTitle: "大小 · 80%")!.submenu!
        precondition(sizes.items.map(\.state) == [.on, .off, .off, .off])
        let settings = idle.item(withTitle: "桌宠设置")!.submenu!
        precondition(settings.items.filter { $0.action != nil && $0.submenu == nil }.count == 9)
        precondition(settings.item(withTitle: "音效与音量")?.submenu != nil)
        perform("飘落花瓣", in: settings)
        precondition(!canvas.showSnow)
        perform("飘落花瓣", in: settings)
        precondition(canvas.showSnow)
        let previews = idle.item(withTitle: "预览动作")!.submenu!
        let phases = previews.items.compactMap { $0.representedObject as? String }
        precondition(phases.sorted() == StudioPhase.allCases.map(\.rawValue).sorted())
        precondition(previews.items.allSatisfy { $0.state == .off })
        perform(StudioPhase.reading.title(.fortune), in: previews)
        precondition(store.isManualPreview && store.current.phase == .reading)
        let previewing = menu()
        precondition(previewing.item(withTitle: "预览动作")!.submenu!.items.filter { $0.state == .on }.count == 1)
        perform("结束预览，恢复实时", in: previewing)
        precondition(!store.isManualPreview && store.current.phase == .idle)
        perform("暂时隐藏", in: menu())
        precondition(!panel.isVisible)
        let status = NSMenu()
        status.delegate = ctrl
        // update() only validates existing items. Opening the menu invokes its delegate.
        let dismiss = Timer(timeInterval: 0.18, target: status, selector: #selector(NSMenu.cancelTrackingWithoutAnimation),
                            userInfo: nil, repeats: false)
        RunLoop.main.add(dismiss, forMode: .eventTracking)
        status.popUp(positioning: nil, at: NSPoint(x: panel.frame.midX, y: panel.frame.maxY), in: nil)
        dismiss.invalidate()
        perform("显示锦福", in: status)
        ctrl.menuNeedsUpdate(status)
        precondition(panel.isVisible && status.item(withTitle: "显示锦福") == nil)
        print("PASS: \(skins.items.count) portraits, no idle agents, scale, settings, previews, hide and restore via menu bar")
        let option = "拖到左右边缘收起"
        if !ctrl.edgeMode { perform(option, in: settings) }
        let y = screen.midY.rounded()
        let left = screen.minX + 18, right = screen.maxX - 18
        func drop(at x: CGFloat, via: CGFloat? = nil) {
            let start = NSPoint(x: panel.frame.midX, y: panel.frame.minY + canvas.frame.midY)
            let end = NSPoint(x: x, y: y)
            canvas.mouseDown(with: event(.leftMouseDown, at: start))
            canvas.drag(to: NSPoint(x: via ?? x, y: y))
            precondition(!canvas.isHidden && mini.isHidden)
            canvas.mouseUp(with: event(.leftMouseUp, at: end))
        }
        let second = NSRect(x: -1600, y: -240, width: 1600, height: 900)
        for width in [150,188,235,282] as [CGFloat] {
            for side in [PetEdge.left, .right] {
                let sign: CGFloat = side == .left ? 1 : -1
                let boundary = side == .left ? second.minX : second.maxX
                let x = boundary + sign * width * 0.25
                precondition(PetEdge.drop(centerX: x, spriteWidth: width, pointerX: x, in: second) == side)
                let away = x + sign * 40
                precondition(PetEdge.drop(centerX: away, spriteWidth: width, pointerX: away, in: second) == nil)
            }
        }
        await wait(5.25)
        precondition(!canvas.isHidden && mini.isHidden, "Idle near an edge must not cause docking")
        drop(at: screen.midX, via: right)
        precondition(!canvas.isHidden && panel.frame.midX == screen.midX)
        perform(option, in: settings)
        drop(at: left)
        precondition(!canvas.isHidden && !ctrl.edgeMode)
        perform(option, in: settings)
        precondition(!canvas.isHidden && ctrl.edgeMode)
        canvas.mouseEntered(with: event(.mouseMoved, at: center))
        drop(at: right)
        precondition(panel.frame.maxX == screen.maxX-3 && !mini.isHidden)
        canvas.mouseExited(with: event(.mouseMoved, at: center))
        perform("展开锦福", in: menu())
        precondition(panel.frame.maxX == screen.maxX && panel.frame.size == normalSize && !canvas.isHidden)
        drop(at: left)
        precondition(panel.frame.minX == screen.minX+3 && abs(panel.frame.midY-y) <= 1)
        print("PASS: idle, disabled, crossing then releasing inside, left and right drops, four sizes and negative screen origin")
        precondition(canvas.isHidden && panel.frame.size == mini.frame.size && !mini.isHidden)
        precondition(mini.poseName == "fortune-idle" && mini.image!.size.height > mini.image!.size.width * 1.4)
        precondition(screen.contains(panel.frame))
        try await check("!pet.status().visible")
        let edgeFrame = panel.frame
        now += 91
        store.tick()
        precondition(mini.poseName == "fortune-sleep" && panel.frame == edgeFrame && !mini.isHidden)
        try await check("!pet.status().visible")
        mini.performClick(nil)
        precondition(panel.frame.minX == screen.minX && panel.frame.size == normalSize && !canvas.isHidden)
        precondition(mini.isHidden && store.current.phase == .idle)
        drop(at: right)
        precondition(mini.poseName == "fortune-idle")
        try await emit(c,"running","执行命令")
        precondition(panel.frame.maxX == screen.maxX && panel.frame.size == normalSize && !canvas.isHidden)
        try await check("pet.status().state==='running' && pet.status().visible")
        print("PASS: full-body miniature, sleep pose, paused 3D, click and activity restore the frame")
        try await check("pet.status().time>0 && pet.status().weights.running>.5")
        precondition(bubble.alphaValue > 0.99 && bubble.frame.height == 62)
        canvas.mouseEntered(with: event(.mouseMoved, at: center))
        precondition(bubble.lines.map(\.agent) == [.codex])
        canvas.mouseExited(with: event(.mouseMoved, at: center))
        await wait(3.7)
        precondition(bubble.alphaValue > 0.99 && !canvas.isHovered)
        print("PASS: invisible while idle, automatically visible without hover for 4+ seconds")
        drop(at: left)
        precondition(canvas.isHidden && !mini.isHidden && !bubble.isHidden && bubble.tailX == mini.frame.midX)
        try await emit(c,"reading","查阅文件","PreToolUse")
        precondition(!mini.isHidden && bubble.lines.first?.state == .reading && screen.contains(panel.frame))
        try await emit(a,"coding","打包代码礼物")
        precondition(!canvas.isHidden && mini.isHidden && bubble.tailX == nil)
        try await check("pet.status().state==='coding' && pet.status().dual")
        precondition(bubble.alphaValue > 0.99 && bubble.frame.height == 96)
        precondition(bubble.superview!.bounds.contains(bubble.frame))
        drop(at: right)
        precondition(!mini.isHidden && panel.frame.maxX == screen.maxX-3 && screen.contains(panel.frame))
        precondition(bubble.tailX == mini.frame.midX && bubble.superview!.bounds.contains(bubble.frame))
        print("PASS: explicit docking during work retains live bubbles; new session restores the full pet")
        try await emit(c,"celebrate","本轮结束")
        precondition(bubble.lines.map(\.agent) == [.antigravity])
        now += 9
        await wait(0.5)
        precondition(bubble.alphaValue > 0.99 && bubble.frame.height == 62 && bubble.frame.width == 230)
        try await emit(a,"celebrate","完成")
        canvas.mouseEntered(with: event(.mouseMoved, at: center))
        now += 3
        await wait(1.2)
        precondition(bubble.alphaValue < 0.01 && bubble.lines.isEmpty && store.current.state == .celebrate)
        precondition(!mini.isHidden && panel.frame.size == mini.frame.size)
        perform(option, in: settings)
        precondition(!canvas.isHidden && mini.isHidden && panel.frame.size == normalSize)
        perform(option, in: settings)
        canvas.mouseExited(with: event(.mouseMoved, at: center))
        now += 6
        print("PASS: two rows, one remaining row, then auto-dismiss")
        try await emit(c,"celebrate","本轮结束","Stop")
        now += 3
        store.tick()
        await wait(0.05)
        try await emit(a,"reading","查阅文件","PreToolUse")
        precondition(bubble.lines.map(\.agent) == [.antigravity] && bubble.alphaValue > 0.99)
        print("PASS: incoming activity during fade-out survives the previous animation completion")
        try await emit(c,"idle","等待授权","PermissionRequest")
        try await check("pet.status().state==='waiting'")
        try await emit(a,"running","执行终端命令","PreToolUse")
        try await check("pet.status().state==='waiting'")
        precondition(bubble.agent(at: NSPoint(x: 32,y: 68)) == .codex)
        precondition(bubble.agent(at: NSPoint(x: 32,y: 24)) == .antigravity)
        precondition(bubble.agent(at: .zero) == nil)
        precondition(store.bubbleLines.first?.activity.symbol == "lock")
        let active = menu()
        precondition(active.items.compactMap { ($0.representedObject as? StatusLine)?.agent } == [.codex, .antigravity])
        precondition(active.items[0].title == "任务面板（2）" && active.items[1].title == "Codex · 等待授权")
        try await emit(c,"idle","等待回复","PreToolUse")
        try await check("pet.status().state==='reply'")
        precondition(store.bubbleLines.first?.activity.symbol == "ellipsis.bubble")
        for appearanceName: NSAppearance.Name in [.aqua, .darkAqua] {
            bubble.appearance = NSAppearance(named: appearanceName)
            let rep = bubble.bitmapImageRepForCachingDisplay(in: bubble.bounds)!
            bubble.cacheDisplay(in: bubble.bounds, to: rep)
            precondition(rep.pixelsWide > 0 && rep.pixelsHigh > 0)
        }
        bubble.appearance = nil
        print("PASS: permission and reply requests precede concurrent work; both bubble rows target the right app")
        try await emit(c,"thinking","思考中","UserPromptSubmit")
        try await check("pet.status().state==='greeting'")
        now += 2
        await wait(0.43)
        try await check("pet.status().state==='thinking'")
        try await emit(a,"coding","绘制插画中","PreToolUse")
        try await check("pet.status().state==='drawing'")
        try await emit(a,"thinking","步骤完成，继续~","PostToolUse")
        try await check("pet.status().state==='checking'")
        now += 4
        await wait(0.43)
        try await check("pet.status().state==='thinking'")
        store.preview(phase: .dispatch)
        try await check("pet.status().state==='dispatch'")
        perform(PetSkin.studio.displayName, in: skins)
        canvas.quiet = true
        for _ in 0..<120 where !stage.ready { await wait(0.1) }
        try await check("pet.status().bones===20 && pet.status().visible && pet.status().quiet && pet.status().state==='dispatch'")
        perform(PetSkin.fortune.displayName, in: skins)
        for _ in 0..<120 where !stage.ready { await wait(0.1) }
        try await check("pet.status().bones===23 && pet.status().quiet && pet.status().state==='dispatch'")
        canvas.stopAnimating()
        try await check("!pet.status().visible")
        canvas.startAnimating()
        try await check("pet.status().visible")
        print("PASS: WebKit, 23/20 joints, dual work, phases, skins, quiet and pause")
        for url in [a,c] {
            let raw = SantaEvent(state: "coding", label: "编辑代码", event: "PreToolUse", updatedAt: now, client: .cli)
            try JSONEncoder().encode(raw).write(to: url, options: .atomic)
        }
        store.tick()
        await wait(0.3)
        precondition(bubble.lines.count == 4 && bubble.superview!.bounds.contains(bubble.frame))
        precondition(bubble.lines.compactMap(\.agent).allSatisfy { AgentArtwork.icon($0).isValid })
        precondition(menu().items[0].title == "任务面板（4）")
        print("PASS: four client rows, icons and menu count")
    }
}
