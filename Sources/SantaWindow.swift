import AppKit
import Foundation

enum PetEdge {
    case left, right

    static func drop(centerX: CGFloat, spriteWidth: CGFloat, pointerX: CGFloat, in bounds: NSRect) -> Self? {
        // The visible figure occupies about half the canvas. Ignore the much wider bubble panel.
        let reach = spriteWidth * 0.25 + 20
        if centerX <= bounds.minX + reach || pointerX <= bounds.minX + 12 { return .left }
        if centerX >= bounds.maxX - reach || pointerX >= bounds.maxX - 12 { return .right }
        return nil
    }
}

@MainActor
final class SantaWindowController: NSObject, NSMenuDelegate {
    private let panel: NSPanel
    private let canvas: SantaCanvasView
    private let bubble: SantaBubbleView
    private let store: SantaStateStore
    private let tasks = SantaTaskPanel()
    private var bubbleHideTimer: Timer?
    private var bubbleVisible = false
    private var statusItem: NSStatusItem?
    private let mini = SantaEdgePet()
    private struct Dock {
        let frame: NSRect
        let edge: PetEdge
        let centerY: CGFloat
        let sessions: [SessionKey: TimeInterval]
    }
    private var dock: Dock?
    private let edgeKey = "slizmpet.dockOnDrop"
    private(set) var edgeMode: Bool

    private let posKeyX = "slizmpet.originX"
    private let posKeyY = "slizmpet.originY"
    private let scaleKey = "slizmpet.scale"
    private let snowKey = "slizmpet.showSnow"
    private let bubbleKey = "slizmpet.activityBubble"
    private let quietKey = "slizmpet.quiet"
    private let skinKey = "slizmpet.skin"

    private var petScale: CGFloat
    private var showsActivity: Bool
    private var soundsEnabled = UserDefaults.standard.object(forKey: "slizmpet.sounds") as? Bool ?? true
    private var notifications = SessionNotifications()
    private static let tones = [("Piano", "轻柔钢琴"), ("Harp", "月光竖琴"), ("Marimba", "木琴双音"), ("Garden", "花园合奏")]
    private static let volumes = [25, 50, 75, 100]
    private var tone = SantaWindowController.tones.first { $0.0 == UserDefaults.standard.string(forKey: "slizmpet.tone") }?.0 ?? "Piano"
    private var volume = SantaWindowController.volumes.first { $0 == UserDefaults.standard.integer(forKey: "slizmpet.volume") } ?? 50
    private var chime: NSSound?
    private var activeSkin: PetSkin

    init(store: SantaStateStore) {
        self.store = store
        let defaults = UserDefaults.standard
        self.edgeMode = defaults.object(forKey: edgeKey) as? Bool ?? true
        let savedScale = defaults.double(forKey: scaleKey)
        self.petScale = savedScale > 0 ? CGFloat(savedScale) : 1.0
        let savedSnow = defaults.object(forKey: snowKey) == nil ? true : defaults.bool(forKey: snowKey)
        self.showsActivity = defaults.object(forKey: bubbleKey) as? Bool ?? true
        self.activeSkin = PetSkin(rawValue: defaults.string(forKey: skinKey) ?? "") ?? .fortune
        self.store.activeSkin = self.activeSkin

        let base = SantaCanvasView.logicalSize
        let baseW: CGFloat = base + 36
        let baseH: CGFloat = base + 36

        self.panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: baseW, height: baseH),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.panel.isOpaque = false
        self.panel.backgroundColor = .clear
        self.panel.hasShadow = false
        self.panel.level = .floating
        self.panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        self.panel.ignoresMouseEvents = false
        self.panel.hidesOnDeactivate = false

        let container = NSView(frame: NSRect(x: 0, y: 0, width: baseW, height: baseH))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        self.panel.contentView = container

        self.canvas = SantaCanvasView(frame: NSRect(x: 18, y: 0, width: base, height: base))
        self.canvas.skin = self.activeSkin
        self.canvas.showSnow = savedSnow
        self.canvas.quiet = defaults.bool(forKey: quietKey)
        self.canvas.setAccessibilityLabel(self.activeSkin.accessibilityName)
        container.addSubview(self.canvas)

        self.bubble = SantaBubbleView(frame: NSRect(x: 20, y: base + 4, width: 160, height: 26))
        self.bubble.alphaValue = 0.0
        container.addSubview(self.bubble)

        super.init()

        bubble.onSelect = { [weak self] line in self?.select(line) }

        mini.contextMenu = { [weak self] in self?.buildMenu() ?? NSMenu() }
        mini.target = self
        mini.action = #selector(restorePet)
        container.addSubview(mini)

        applyScale(self.petScale, persist: false)
        restorePositionOrDefault()

        canvas.onDragTo = { [weak self] origin in
            self?.panel.setFrameOrigin(origin)
        }
        canvas.onDragEnd = { [weak self] pointer in self?.finishDrag(at: pointer) }
        canvas.onPrimaryClick = { [weak self] in
            guard let self = self else { return }
            self.store.wake()
            self.syncBubble()
        }
        canvas.onContextMenu = { [weak self] event in
            guard let self = self else { return }
            NSMenu.popUpContextMenu(self.buildMenu(), with: event, for: self.canvas)
        }

        store.onChange = { [weak self] snap, _ in
            guard let self = self else { return }
            self.canvas.display(snap, dual: self.store.simultaneousWork)
            self.tasks.update(self.store.sessions)
            if self.notifications.update(self.store.sessions, now: Date().timeIntervalSince1970), self.soundsEnabled {
                self.playTone()
            }
            if let dock = self.dock {
                if self.store.isManualPreview || self.store.sessions.contains(where: { dock.sessions[$0.key] != $0.started }) {
                    self.expand()
                } else {
                    self.mini.update(skin: self.activeSkin, sleeping: snap.state == .sleep)
                }
            }
            self.syncBubble()
            self.updateStatusTip()
        }

        setupStatusItem()
    }

    func show() {
        canvas.display(store.current, dual: store.simultaneousWork)
        panel.orderFrontRegardless()
        canvas.startAnimating()
        syncBubble()
        updateStatusTip()
    }

    func stop() {
        tasks.window?.close()
        canvas.stopAnimating()
        bubbleHideTimer?.invalidate()
    }

    private func finishDrag(at pointer: NSPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? panel.screen ?? NSScreen.main else { return }
        // Evaluate the actual drop before keeping the full-size window on screen for restoration.
        let centerY = panel.frame.minY + canvas.frame.midY
        let edge = PetEdge.drop(centerX: panel.frame.midX, spriteWidth: canvas.frame.width,
                                pointerX: pointer.x, in: screen.visibleFrame)
        fitToScreen(screen)
        savePosition()
        guard edgeMode, let edge, panel.isVisible, !store.isManualPreview, dock == nil else { return }
        dock = Dock(frame: panel.frame, edge: edge, centerY: centerY,
                    sessions: Dictionary(uniqueKeysWithValues: store.sessions.map { ($0.key, $0.started) }))
        mini.update(skin: activeSkin, sleeping: store.current.state == .sleep)
        canvas.stopAnimating()
        canvas.isHidden = true
        mini.isHidden = false
        layoutSubviewsForCurrentScale()
    }

    private func layoutDock(_ dock: Dock) {
        guard let bounds = (panel.screen ?? NSScreen.main)?.visibleFrame else { return }
        let size = mini.frame.size
        let bs = bubble.intrinsicContentSize
        bubble.isHidden = bubble.lines.isEmpty
        let width = bubble.isHidden ? size.width : bs.width
        let height = bubble.isHidden ? size.height : size.height + bs.height
        let x = dock.edge == .left ? bounds.minX + 3 : bounds.maxX - width - 3
        let y = min(bounds.maxY - height, max(bounds.minY, dock.centerY - size.height/2))
        panel.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        mini.setFrameOrigin(NSPoint(x: dock.edge == .left ? 0 : width - size.width, y: 0))
        bubble.frame = NSRect(origin: NSPoint(x: 0, y: size.height), size: bs)
        bubble.tailX = mini.frame.midX
    }

    private func expand() {
        guard let frame = dock?.frame else { return }
        dock = nil
        mini.isHidden = true
        bubble.tailX = nil
        panel.setFrame(frame, display: true)
        fitToScreen()
        canvas.isHidden = false
        bubble.isHidden = false
        layoutSubviewsForCurrentScale()
        if panel.isVisible { canvas.startAnimating() }
    }

    @objc func restorePet() {
        expand()
        store.wake()
        syncBubble()
    }

    @objc func handleEdgeMode() {
        edgeMode.toggle()
        UserDefaults.standard.set(edgeMode, forKey: edgeKey)
        if !edgeMode { expand() }
    }

    private func syncBubble() {
        bubbleHideTimer?.invalidate()
        let lines = showsActivity ? store.bubbleLines : []
        guard !lines.isEmpty else {
            if bubbleVisible { hideBubble() }
            return
        }
        bubble.update(lines)
        layoutSubviewsForCurrentScale()
        if lines.first?.agent == nil {
            bubbleHideTimer = Timer.scheduledTimer(withTimeInterval: 3.2, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.hideBubble() }
            }
        }
        guard !bubbleVisible else { return }
        bubbleVisible = true
        if reduceMotion { bubble.alphaValue = 1; return }
        if bubble.alphaValue < 0.01 { bubble.frame.origin.y -= 4 }
        let y = bubbleY
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            bubble.animator().setFrameOrigin(NSPoint(x: bubble.frame.minX, y: y))
            bubble.animator().alphaValue = 1.0
        }
    }

    private var reduceMotion: Bool { canvas.quiet || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private func hideBubble() {
        bubbleVisible = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = reduceMotion ? 0 : 0.22
            bubble.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.bubbleVisible else { return }
                self.bubble.update([])
                self.layoutSubviewsForCurrentScale()
            }
        }
    }

    private func applyScale(_ newScale: CGFloat, persist: Bool) {
        petScale = newScale
        if persist {
            UserDefaults.standard.set(Double(newScale), forKey: scaleKey)
        }
        let spriteSize = round(SantaCanvasView.logicalSize * newScale)
        let winW = max(230.0, spriteSize + 36.0)
        let winH = spriteSize + max(102, bubble.intrinsicContentSize.height + 6)

        var frame = panel.frame
        let centerX = frame.midX
        frame.size = NSSize(width: winW, height: winH)
        frame.origin.x = centerX - winW / 2.0
        panel.setFrame(frame, display: true)
        if persist { fitToScreen() }
        layoutSubviewsForCurrentScale()
    }

    private var bubbleY: CGFloat {
        if dock != nil { return mini.frame.maxY }
        let offset: CGFloat = store.current.state == .celebrate ? -3 : 13
        return round(canvas.frame.maxY - offset * petScale)
    }

    private func layoutSubviewsForCurrentScale() {
        if let dock { layoutDock(dock); return }
        guard let container = panel.contentView else { return }
        let spriteSize = round(SantaCanvasView.logicalSize * petScale)
        canvas.frame = NSRect(
            x: (container.bounds.width - spriteSize) / 2.0,
            y: 0,
            width: spriteSize,
            height: spriteSize
        )
        let bs = bubble.intrinsicContentSize
        let required = spriteSize + max(102, bs.height + 6)
        if panel.frame.height != required {
            var frame = panel.frame
            frame.size.height = required
            panel.setFrame(frame, display: true)
            fitToScreen()
        }
        bubble.frame = NSRect(
            x: (container.bounds.width - bs.width) / 2.0,
            y: bubbleY,
            width: bs.width,
            height: bs.height
        )
    }

    private func fitToScreen(_ target: NSScreen? = nil) {
        guard let screen = target ?? panel.screen ?? NSScreen.main else { return }
        let f = screen.visibleFrame, size = panel.frame.size
        let x = min(f.maxX - size.width, max(f.minX, panel.frame.minX))
        let y = min(f.maxY - size.height, max(f.minY, panel.frame.minY))
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func restorePositionOrDefault() {
        let d = UserDefaults.standard
        if d.object(forKey: posKeyX) != nil && d.object(forKey: posKeyY) != nil {
            let saved = NSPoint(x: d.double(forKey: posKeyX), y: d.double(forKey: posKeyY))
            if NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -80, dy: -80).contains(saved) }) {
                panel.setFrameOrigin(saved)
                fitToScreen()
                return
            }
        }
        resetToBottomCenter()
    }

    private func resetToBottomCenter() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let x = vf.maxX - panel.frame.width - 28
        let y = vf.minY + 20
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        savePosition()
    }

    private func savePosition() {
        let d = UserDefaults.standard
        d.set(Double(panel.frame.origin.x), forKey: posKeyX)
        d.set(Double(panel.frame.origin.y), forKey: posKeyY)
    }

    private func updateStatusButtonIcon() {
        guard let button = statusItem?.button else { return }
        if let url = Bundle.main.url(forResource: "Tray", withExtension: "png"), let portrait = NSImage(contentsOf: url) {
            portrait.size = NSSize(width: 20, height: 20)
            button.image = portrait
        } else {
            button.image = NSApp.applicationIconImage
        }
        updateStatusTip()
    }

    private var agentRows: [StatusLine] { store.bubbleLines.filter { $0.agent != nil } }

    private func updateStatusTip() {
        let rows = agentRows.map { "\($0.caption) · \($0.activity.title)" }
        statusItem?.button?.toolTip = (["SlizmPet · \(activeSkin.shortName)"] + rows).joined(separator: "\n")
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = item
        item.button?.setAccessibilityLabel("SlizmPet")
        updateStatusButtonIcon()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menuNeedsUpdate(menu)
        return menu
    }

    // Snapshot the current state on open; incoming events must not move a menu under the pointer.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, _ symbol: String?, _ action: Selector?, to parent: NSMenu,
                 value: Any? = nil, checked: Bool = false, key: String = "") -> NSMenuItem {
            let item = parent.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.representedObject = value
            item.state = checked ? .on : .off
            if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
            return item
        }
        func submenu(_ title: String, _ symbol: String) -> NSMenu {
            let child = NSMenu(title: title)
            add(title, symbol, nil, to: menu).submenu = child
            return child
        }

        if !panel.isVisible {
            add("显示\(activeSkin.shortName)", "eye", #selector(handleToggleVisibility), to: menu)
        } else if dock != nil {
            add("展开\(activeSkin.shortName)", "arrow.up.left.and.arrow.down.right", #selector(restorePet), to: menu)
        }
        let rows = agentRows
        let count = rows.reduce(0) { $0 + $1.count }
        add(count == 0 ? "任务面板" : "任务面板（\(count)）", "list.bullet.rectangle", #selector(showTasks), to: menu)
        for row in rows {
            guard let agent = row.agent else { continue }
            let action = row.count > 1 || agent.runningApp != nil ? #selector(focusAgent(_:)) : #selector(showTasks)
            let item = add("\(row.caption) · \(row.activity.title)", nil, action, to: menu, value: row)
            item.image = AgentArtwork.menuIcon(agent)
        }
        if store.isManualPreview {
            add("结束预览，恢复实时", "arrow.uturn.backward", #selector(handleClearPreview), to: menu)
        }
        menu.addItem(.separator())

        let skins = submenu("切换角色 · \(activeSkin.shortName)", "person.crop.circle")
        for skin in PetSkin.allCases {
            let item = add(skin.displayName, nil, #selector(handleSwitchSkin(_:)), to: skins,
                           value: skin.rawValue, checked: skin == activeSkin)
            item.image = mini.menuIcon(for: skin)
        }
        let previews = submenu("预览动作", "play.circle")
        let groups: [(String, [StudioPhase])] = [
            ("日常", [.idle, .greeting, .sleep]),
            ("工作", [.thinking, .reading, .searching, .coding, .drawing, .running, .dispatch, .checking]),
            ("等待与结果", [.waiting, .reply, .paused, .oops, .celebrate])
        ]
        for (heading, phases) in groups {
            previews.addItem(.sectionHeader(title: heading))
            for phase in phases {
                let title = phase.title(activeSkin)
                let preview = StatusLine(name: "预览", state: phase.base, label: title, phase: phase)
                let selected = store.current.phase == phase
                add(title, preview.activity.symbol, #selector(handlePreview(_:)), to: previews,
                    value: phase.rawValue, checked: store.isManualPreview && selected)
            }
        }
        let sizes = submenu("大小 · \(Int((petScale * 100).rounded()))%", "arrow.up.left.and.down.right.magnifyingglass")
        for percent in [80, 100, 125, 150] {
            let scale = Double(percent) / 100
            add("\(percent)%", nil, #selector(handleScale(_:)), to: sizes, value: scale, checked: abs(petScale - scale) < 0.001)
        }
        menu.addItem(.separator())
        let settings = submenu("桌宠设置", "slider.horizontal.3")
        settings.addItem(.sectionHeader(title: "显示与动效"))
        let edge = add("拖到左右边缘收起", "sidebar.right", #selector(handleEdgeMode), to: settings, checked: edgeMode)
        edge.toolTip = "拖到屏幕左侧或右侧松手即可收起，点击或收到新任务时展开。"
        add(activeSkin.snowMenuTitle, activeSkin == .fortune ? "leaf" : "snowflake",
            #selector(handleToggleSnow), to: settings, checked: canvas.showSnow)
        add("减少动态效果", "figure.stand", #selector(handleQuiet), to: settings, checked: canvas.quiet)
        settings.addItem(.sectionHeader(title: "任务与监听"))
        add("声音通知", "speaker.wave.1", #selector(handleSounds), to: settings, checked: soundsEnabled)
        let audio = NSMenu(title: "音效与音量")
        add(audio.title, "waveform", nil, to: settings).submenu = audio
        audio.addItem(.sectionHeader(title: "提示音"))
        for (key, title) in Self.tones {
            add(title, nil, #selector(selectTone), to: audio, value: key, checked: key == tone)
        }
        audio.addItem(.sectionHeader(title: "音量"))
        for level in Self.volumes {
            add("\(level)%", nil, #selector(selectVolume), to: audio, value: level, checked: level == volume)
        }
        audio.addItem(.separator())
        add("试听", "play.circle", #selector(playTone), to: audio)
        add("任务期间显示气泡", "bubble.left", #selector(handleToggleBubble), to: settings, checked: showsActivity)
        let logs = add("Codex 本地日志兜底", "doc.text", #selector(handleLogs), to: settings, checked: store.logsEnabled)
        logs.toolTip = "Hook 中断时，从近期 Codex 会话日志补充状态，不保存对话内容。"
        add("Antigravity 本地日志兜底", "doc.text", #selector(handleAGLogs), to: settings, checked: store.agLogsEnabled)
        add("安装或更新 Antigravity Hook", "arrow.down.to.line", #selector(installAG), to: settings)
        add("卸载 Antigravity Hook", "trash", #selector(removeAG), to: settings)
        add("重置位置", "scope", #selector(handleResetPos), to: menu)
        if panel.isVisible { add("暂时隐藏", "eye.slash", #selector(handleToggleVisibility), to: menu) }
        menu.addItem(.separator())
        add("退出 SlizmPet", "power", #selector(handleQuit), to: menu, key: "q")
    }

    @objc private func focusAgent(_ sender: NSMenuItem) {
        if let line = sender.representedObject as? StatusLine { select(line) }
    }

    private func select(_ line: StatusLine) {
        if line.count > 1 || line.agent?.isCLI == true { showTasks() }
        else if let target = line.target { target.focus() }
        else { line.agent?.runningApp?.activate(options: []) }
    }

    @objc private func showTasks() {
        tasks.show(near: panel.frame, screen: panel.screen, tasks: store.sessions)
    }

    @objc private func playTone() {
        guard let url = Bundle.main.url(forResource: tone, withExtension: "wav") else { return }
        chime?.stop()
        chime = NSSound(contentsOf: url, byReference: false)
        chime?.volume = Float(volume) / 100
        chime?.play()
    }

    @objc private func selectTone(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        tone = key
        UserDefaults.standard.set(tone, forKey: "slizmpet.tone")
    }

    @objc private func selectVolume(_ item: NSMenuItem) {
        guard let level = item.representedObject as? Int else { return }
        volume = level
        UserDefaults.standard.set(volume, forKey: "slizmpet.volume")
    }

    @objc private func handleSounds() {
        soundsEnabled.toggle()
        UserDefaults.standard.set(soundsEnabled, forKey: "slizmpet.sounds")
        if !soundsEnabled { chime?.stop() }
    }

    @objc private func handleLogs() {
        store.toggleLogs()
    }

    @objc private func handleAGLogs() { store.toggleLogs(antigravity: true) }
    @objc private func installAG() { configureAG(install: true) }
    @objc private func removeAG() { configureAG(install: false) }

    private func configureAG(install: Bool) {
        let executableURL = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("santa-hook")
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process(), errors = Pipe()
            task.executableURL = executableURL
            task.arguments = [install ? "--install" : "--uninstall"]
            task.standardError = errors
            let message: String
            do {
                try task.run()
                let errorData = errors.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                message = task.terminationStatus == 0
                    ? (install ? "已安装，请重启 Antigravity 或 agy。" : "已卸载，请重启 Antigravity 或 agy。")
                    : String(decoding: errorData, as: UTF8.self)
            } catch {
                message = error.localizedDescription
            }
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.messageText = "Antigravity Hook"
                alert.informativeText = message
                alert.runModal()
            }
        }
    }

    @objc private func handleSwitchSkin(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let nextSkin = PetSkin(rawValue: raw),
              nextSkin != activeSkin else { return }
        expand()
        activeSkin = nextSkin
        UserDefaults.standard.set(nextSkin.rawValue, forKey: skinKey)
        store.activeSkin = nextSkin
        canvas.skin = nextSkin
        canvas.setAccessibilityLabel(nextSkin.accessibilityName)
        store.refreshLabelForSkin()
        updateStatusTip()
        syncBubble()
    }

    @objc private func handlePreview(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let phase = StudioPhase(rawValue: raw) else { return }
        store.preview(phase: phase)
        if !panel.isVisible { handleToggleVisibility() }
    }

    @objc private func handleClearPreview() {
        store.clearPreview()
    }

    @objc private func handleQuiet() {
        canvas.quiet.toggle()
        UserDefaults.standard.set(canvas.quiet, forKey: quietKey)
    }

    @objc private func handleToggleSnow() {
        canvas.showSnow.toggle()
        UserDefaults.standard.set(canvas.showSnow, forKey: snowKey)
        canvas.needsDisplay = true
    }

    @objc private func handleToggleBubble() {
        showsActivity.toggle()
        UserDefaults.standard.set(showsActivity, forKey: bubbleKey)
        syncBubble()
    }

    @objc private func handleScale(_ sender: NSMenuItem) {
        guard let val = sender.representedObject as? Double else { return }
        expand()
        applyScale(CGFloat(val), persist: true)
        savePosition()
    }

    @objc private func handleToggleVisibility() {
        if panel.isVisible {
            panel.orderOut(nil)
            expand()
            canvas.stopAnimating()
        } else {
            panel.orderFrontRegardless()
            canvas.startAnimating()
            syncBubble()
        }
    }

    @objc private func handleResetPos() {
        expand()
        resetToBottomCenter()
        if !panel.isVisible { handleToggleVisibility() }
    }

    @objc private func handleQuit() {
        stop()
        store.stop()
        NSApplication.shared.terminate(nil)
    }

}
