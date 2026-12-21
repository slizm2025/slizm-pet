import AppKit
import Foundation
import QuartzCore

@MainActor
final class SantaCanvasView: NSView {
    static let logicalSize: CGFloat = 188.0
    private final class PoseView: NSImageView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    var skin: PetSkin = .fortune {
        didSet {
            guard skin != oldValue else { return }
            stage?.loadScene(skin)
            if running { startAnimating() }
        }
    }
    var showSnow: Bool = true { didSet { syncStage() } }
    private(set) var isHovered = false
    var quiet = false { didSet { motionChanged() } }
    private var stage: StudioView?
    private var releaseTimer: Timer?
    private var resting = false
    private var pendingWave = false
    private var still: NSImageView?
    private var running = false
    private var glanceTimer: Timer?
    private var lastGaze = CGPoint.zero
    private var phase = StudioPhase.idle
    private var dual = false

    func display(_ snapshot: SantaSnapshot, dual: Bool) {
        self.dual = dual
        phase = snapshot.phase
        resting = phase == .sleep && snapshot.event == "rest"
        if running && stage == nil && !resting { startAnimating(); return }
        updateReleaseTimer()
        syncStage()
    }

    private func installStage() {
        let scene = StudioView(frame: bounds)
        scene.autoresizingMask = [.width, .height]
        stage = scene
        addSubview(scene)
        scene.onReady = { [weak self, weak scene] in
            guard let self, self.stage === scene else { return }
            if self.running { self.startAnimating() }
            else { self.syncStage() }
        }
    }

    @objc private func motionChanged() {
        syncStage()
        updateBreathing()
    }

    // Keep the scene warm for brief hides, but never retain WebKit through a long rest.
    private func updateReleaseTimer() {
        guard stage != nil, !running || resting else {
            releaseTimer?.invalidate()
            releaseTimer = nil
            return
        }
        guard releaseTimer == nil else { return }
        releaseTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseStage() }
        }
    }

    private func releaseStage() {
        releaseTimer = nil
        guard !running || resting else { return }
        if running && !showStill(sleeping: true) { return }
        glanceTimer?.invalidate()
        glanceTimer = nil
        stage?.onReady = nil
        stage?.removeFromSuperview()
        stage = nil
        pendingWave = false
    }

    @discardableResult private func showStill(sleeping: Bool) -> Bool {
        let name = "\(skin.rawValue)-\(sleeping ? "sleep" : "idle")"
        guard let image = SantaEdgePet.artwork(name), image.isValid else { return false }
        still?.removeFromSuperview()
        let view = PoseView()
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        view.wantsLayer = true
        // Edge artwork is cropped from a 620 pt canvas; keep its original floor line.
        let k = bounds.height / 620
        let size = NSSize(width: image.size.width*k, height: image.size.height*k)
        view.frame = NSRect(x: bounds.midX-size.width/2, y: (skin == .fortune ? 32 : 26)*k,
                            width: size.width, height: size.height)
        view.autoresizingMask = [.minXMargin,.maxXMargin,.minYMargin,.maxYMargin,.width,.height]
        addSubview(view)
        still = view
        updateBreathing()
        return true
    }

    private func updateBreathing() {
        guard let layer = still?.layer else { return }
        layer.removeAnimation(forKey: "breath")
        guard resting, running, !reduced else { return }
        let breathe = CABasicAnimation(keyPath: "transform.scale.y")
        breathe.fromValue = 1.0
        breathe.toValue = 1.009
        breathe.duration = 1.85
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        layer.add(breathe, forKey: "breath")
    }

    private func gaze() -> CGPoint {
        guard let window, running, !isDragging, !reduced, phase != .sleep else { return .zero }
        let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let x = p.x / bounds.width - 0.5, y = p.y / bounds.height - 0.59
        let falloff = min(1, max(0, 1.8 - hypot(x,y)))
        return CGPoint(x: tanh(x * 3) * falloff, y: tanh(y * 3) * falloff)
    }

    private func syncStage(wave: Bool = false) {
        guard let stage, stage.ready else { return }
        let point = gaze()
        lastGaze = point
        stage.send(["state": phase.rawValue, "dual": dual, "wave": wave,
                    "x": point.x, "y": point.y, "snow": showSnow, "quiet": reduced,
                    "drag": isDragging, "visible": running])
    }
    private var reduced: Bool { quiet || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var onPrimaryClick: (() -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?
    var onDragTo: ((NSPoint) -> Void)?
    var onDragEnd: ((NSPoint) -> Void)?

    private var trackingArea: NSTrackingArea?

    private var dragStart: (pointer: NSPoint, origin: NSPoint)?
    private(set) var isDragging = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    func startAnimating() {
        glanceTimer?.invalidate()
        running = true
        if stage == nil && !resting {
            installStage()
            stage?.loadScene(skin)
        }
        updateReleaseTimer()
        guard stage?.ready == true else {
            showStill(sleeping: resting)
            return
        }
        still?.removeFromSuperview()
        still = nil
        syncStage(wave: pendingWave)
        pendingWave = false
        glanceTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.isHovered, self.lastGaze != self.gaze() else { return }
                self.syncStage()
            }
        }
    }

    func stopAnimating() {
        glanceTimer?.invalidate()
        glanceTimer = nil
        running = false
        updateReleaseTimer()
        updateBreathing()
        syncStage()
    }

    // MARK: - Pointer & Drag Physics

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        if !reduced && lastGaze != gaze() { syncStage() }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        syncStage()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        syncStage()
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let pointer = window.convertPoint(toScreen: event.locationInWindow)
        dragStart = (pointer, window.frame.origin)
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        drag(to: NSEvent.mouseLocation)
    }

    func drag(to pointer: NSPoint) {
        guard let start = dragStart else { return }
        let dx = pointer.x - start.pointer.x, dy = pointer.y - start.pointer.y
        if !isDragging {
            guard hypot(dx, dy) > 2.5 else { return }
            isDragging = true
            syncStage()
        }
        // AppKit snaps panel origins. Never feed that rounding back into the next sample.
        onDragTo?(NSPoint(x: start.origin.x + dx.rounded(), y: start.origin.y + dy.rounded()))
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            let pointer = window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
            drag(to: pointer)
            isDragging = false
            syncStage()
            onDragEnd?(pointer)
        } else {
            triggerHappyWave()
            onPrimaryClick?()
        }
        dragStart = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        onContextMenu?(event)
    }

    func triggerHappyWave() {
        guard stage?.ready == true else { pendingWave = true; return }
        syncStage(wave: true)
    }
}
