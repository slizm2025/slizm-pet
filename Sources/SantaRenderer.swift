import AppKit
import Foundation
import QuartzCore

// MARK: - Damped Harmonic Oscillator (2nd-order Spring)

private struct Spring1D {
    var value: CGFloat
    var velocity: CGFloat = 0

    init(_ initial: CGFloat = 0) {
        self.value = initial
    }

    mutating func impulse(_ dv: CGFloat) {
        velocity += dv
    }

    mutating func step(_ target: CGFloat, _ dt: CGFloat, stiffness: CGFloat = 165, damping: CGFloat = 20) {
        let force = (target - value) * stiffness
        let damp = velocity * damping
        velocity += (force - damp) * dt
        value += velocity * dt
    }
}

// MARK: - Live Physics Particles

private enum ParticleKind {
    case spark
    case puff
    case confetti
    case steam
    case star
    case zzz
    case ring
    case sweat
}

private struct FXParticle {
    var kind: ParticleKind
    var x: CGFloat
    var y: CGFloat
    var vx: CGFloat
    var vy: CGFloat
    var size: CGFloat
    var rot: CGFloat
    var vrot: CGFloat
    var age: CGFloat = 0
    var maxAge: CGFloat
    var color: NSColor
    var gravity: CGFloat = 0
    var drag: CGFloat = 0
}

private struct SnowParticle {
    var x: CGFloat
    var y: CGFloat
    var r: CGFloat
    var speed: CGFloat
    var driftAmp: CGFloat
    var phase: CGFloat
    var alpha: CGFloat
    var isCrystal: Bool
    var spinSpeed: CGFloat
    var front: Bool
}
private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)
}

@MainActor
final class SantaCanvasView: NSView {
    static let logicalSize: CGFloat = 188.0
    var skin: PetSkin = .santa {
        didSet {
            guard skin != oldValue else { return }
            if skin.is3D {
                if stage == nil { installStage() }
                stage?.loadScene(skin)
            }
            stage?.isHidden = !skin.is3D
            if running { startAnimating() }
            needsDisplay = true
        }
    }
    var state: SantaState = .idle {
        didSet {
            if state != oldValue {
                stateTime = 0
                nextEffect = 0.25
                lastBeat = -1
                nextSip = time + .random(in: 3...6)
                if state == .oops { jump(115) }
            }
        }
    }
    var showSnow: Bool = true { didSet { syncStage() } }
    private(set) var isHovered = false
    var quiet = false { didSet { syncStage() } }
    private var stage: StudioView?
    private var running = false
    private var glanceTimer: Timer?
    private var lastGaze = CGPoint.zero
    private var phase = StudioPhase.idle
    private var dual = false
    private var useStage: Bool { skin.is3D && stage?.ready == true }

    func display(_ snapshot: SantaSnapshot, dual: Bool) {
        state = snapshot.state
        self.dual = dual
        phase = snapshot.phase
        syncStage()
    }

    private func installStage() {
        let scene = StudioView(frame: bounds)
        scene.autoresizingMask = [.width, .height]
        stage = scene
        addSubview(scene)
        scene.onReady = { [weak self] in
            guard let self else { return }
            self.needsDisplay = true
            if self.running { self.startAnimating() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    @objc private func motionChanged() { syncStage() }

    private func gaze() -> CGPoint {
        guard let window, running, !isDragging, !reduced, state != .sleep else { return .zero }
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
                    "drag": isDragging, "visible": running && skin.is3D])
    }
    private var reduced: Bool { quiet || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private let sprites = SantaSprites()
    private var rig = SantaRig()
    private var lean = Spring1D(), tilt = Spring1D(), nod = Spring1D(), hat = Spring1D()
    private var left = Spring1D(), right = Spring1D(), stride = Spring1D(), squash = Spring1D()
    private var gazeX = Spring1D(), gazeY = Spring1D(), sip = Spring1D()
    private var seat = Spring1D(1), weightShift = Spring1D()
    private var bellSwing = Spring1D(), giftSquash = Spring1D(1)
    private var malletAngle = Spring1D(-0.7)
    private var airSpeed: CGFloat = 0
    private var waveStart: CGFloat = -10
    private var nextBlink: CGFloat = 1.7
    private var nextSip: CGFloat = 3.4
    private var nextEffect: CGFloat = 0.25
    private var nextLook: CGFloat = 1.25
    private var glance = CGPoint.zero
    private var lastBeat = -1
    private var weights: [SantaState: CGFloat] = [.idle: 1]

    var onPrimaryClick: (() -> Void)?
    var onContextMenu: ((NSEvent) -> Void)?
    var onDragTo: ((NSPoint) -> Void)?
    var onDragEnd: ((NSPoint) -> Void)?

    private var animationTimer: Timer?
    private var lastFrameTime: TimeInterval = CACurrentMediaTime()
    private var time: CGFloat = 0
    private var stateTime: CGFloat = 0
    private var workTime: CGFloat = 0
    private var inspiration: CGFloat = 0
    private var trackingArea: NSTrackingArea?

    private var dragStart: (pointer: NSPoint, origin: NSPoint)?
    private var lastDragPoint = NSPoint.zero
    private var dragSmoothVx: CGFloat = 0
    private var dragSmoothVy: CGFloat = 0
    private(set) var isDragging = false

    private var particles: [FXParticle] = []

    private let snow: [SnowParticle] = {
        var list: [SnowParticle] = []
        var seed: UInt64 = 20261225
        func nextRand() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) & 0x7FFF) / CGFloat(0x7FFF)
        }
        for i in 0..<18 {
            list.append(SnowParticle(
                x: 8 + nextRand() * 172,
                y: nextRand() * 188,
                r: i % 5 == 0 ? (2.8 + nextRand() * 1.7) : (0.7 + nextRand() * 1.1),
                speed: 11 + nextRand() * 16,
                driftAmp: 3 + nextRand() * 6,
                phase: nextRand() * .pi * 2,
                alpha: i % 5 == 0 ? (0.58 + nextRand() * 0.28) : (0.32 + nextRand() * 0.48),
                isCrystal: (i % 5 == 0),
                spinSpeed: (nextRand() > 0.5 ? 1 : -1) * (0.35 + nextRand() * 0.45),
                front: (i % 3 == 0)
            ))
        }
        return list
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    required init?(coder: NSCoder) { fatalError() }

    func startAnimating() {
        glanceTimer?.invalidate()
        animationTimer?.invalidate()
        animationTimer = nil
        running = true
        syncStage()
        if useStage {
            glanceTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.isHovered, self.lastGaze != self.gaze() else { return }
                    self.syncStage()
                }
            }
            return
        }
        lastFrameTime = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = CACurrentMediaTime()
                let dt = now - self.lastFrameTime
                let calm = self.reduced || self.state == .sleep || self.state == .idle
                if calm && !self.isDragging && !self.isHovered && self.stateTime > 1 &&
                    self.time - self.waveStart > 1.6 && self.rig.lift == 0 && dt < 0.027 { return }
                self.lastFrameTime = now
                self.advanceSimulation(seconds: min(dt, 0.08))
                self.needsDisplay = true
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    func stopAnimating() {
        glanceTimer?.invalidate()
        glanceTimer = nil
        running = false
        syncStage()
        animationTimer?.invalidate()
        animationTimer = nil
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
        if useStage && !reduced { syncStage() }
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        syncStage()
        if state != .sleep && !reduced {
            nod.impulse(21)
            hat.impulse(-0.8)
        }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        syncStage()
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let pointer = window.convertPoint(toScreen: event.locationInWindow)
        dragStart = (pointer, window.frame.origin)
        lastDragPoint = pointer
        isDragging = false
        dragSmoothVx = 0
        dragSmoothVy = 0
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
        dragSmoothVx = dragSmoothVx * 0.55 + (pointer.x - lastDragPoint.x) * 0.45
        dragSmoothVy = dragSmoothVy * 0.55 + (pointer.y - lastDragPoint.y) * 0.45
        lastDragPoint = pointer
        // AppKit snaps panel origins. Never feed that rounding back into the next sample.
        onDragTo?(NSPoint(x: start.origin.x + dx.rounded(), y: start.origin.y + dy.rounded()))
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            if let window { drag(to: window.convertPoint(toScreen: event.locationInWindow)) }
            isDragging = false
            syncStage()
            if !reduced { hat.impulse(max(-2, min(2, -dragSmoothVx * 0.08))) }
            dragSmoothVx = 0
            dragSmoothVy = 0
            onDragEnd?(lastDragPoint)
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
        if useStage { syncStage(wave: true); return }
        guard time - waveStart > 0.38 else { return }
        waveStart = time
        if !reduced && skin == .santa {
            squash.impulse(-1.5)
            spawnClickSparkles()
        }
    }

    private func jump(_ speed: CGFloat) {
        guard rig.lift < 0.5, !isDragging, !reduced else { return }
        airSpeed = speed
        hat.impulse(-1.5)
    }

    func advanceSimulation(seconds: CGFloat) {
        guard seconds > 0 else { return }
        let count = max(1, Int(ceil(seconds * 120)))
        let quiet = reduced
        var pointer: CGPoint?
        if isHovered, !isDragging, let window {
            let p = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            pointer = CGPoint(x: tanh((p.x / bounds.width - 0.46) * 4), y: tanh((p.y / bounds.height - 0.61) * 4))
        }
        for _ in 0..<count { step(dt: seconds / CGFloat(count), quiet: quiet, pointer: pointer) }
    }

    private func step(dt: CGFloat, quiet: Bool, pointer: CGPoint?) {
        time += dt
        stateTime += dt
        let t = stateTime
        let waveTime = time - waveStart
        let wave = smoothstep(0, 0.18, waveTime) * (1 - smoothstep(0.91, 1.22, waveTime))
        let energy: CGFloat = quiet ? 0.15 : 1
        let blend = 1 - exp(-dt * 15)
        for s in SantaState.allCases {
            let old = weights[s, default: 0]
            weights[s] = old + ((s == state ? 1 : 0) - old) * blend
        }
        func weight(_ s: SantaState) -> CGFloat { weights[s, default: 0] }
        let working = weight(.thinking) + weight(.reading) + weight(.coding) + weight(.running)
        // Short tool events interrupt thought, but not the rhythm of the whole task.
        if working > 0.01 { workTime += dt } else { workTime = 0 }
        let phase = workTime * .pi * 1.45
        let pIdea = workTime.truncatingRemainder(dividingBy: 4.6)
        let idea = smoothstep(1.4, 1.78, pIdea) * (1 - smoothstep(2.35, 2.95, pIdea))
        inspiration = quiet ? 0.55 : idea
        if time >= nextLook {
            nextLook = time + .random(in: 1.6...3.5)
            glance = CGPoint(x: CGFloat.random(in: -0.8...0.8), y: CGFloat.random(in: -0.55...0.6))
        }
        if time > nextBlink + 0.22 { nextBlink = time + .random(in: 2.5...5.4) }
        let blink = smoothstep(0, 0.072, time - nextBlink) * (1 - smoothstep(0.094, 0.21, time - nextBlink))
        let sleep = weight(.sleep) * (1 - wave)
        var look = glance
        var angle: CGFloat = 0, roll: CGFloat = 0, height: CGFloat = 0, step: CGFloat = 0, shift: CGFloat = 0
        var arm: CGFloat = 0, other: CGFloat = 0, dip: CGFloat = 0, drink: CGFloat = 0
        let active = !quiet && !isDragging && wave < 0.05
        switch state {
        case .idle:
            let p = time - nextSip
            if p > 1.8 { nextSip = time + .random(in: 6...12) }
            if active && pointer == nil { drink = smoothstep(0, 0.48, p) * (1 - smoothstep(1.1, 1.7, p)) }
            angle = -0.06 + 0.026 * sin(time * 0.85) + 0.13 * drink
            roll = -0.026 + 0.012 * sin(time * 0.82 + 0.9)
            height = -3 * drink
            arm = 0.055 + 0.075 * sin(time * 1.7)
            if t > nextEffect && active && drink < 0.4 {
                nextEffect = t + 0.42
                spawnSteam(count: 1)
            }
        case .thinking:
            let pace = 1 - idea
            step = sin(phase) * pace
            shift = -4.5 * step
            roll = 0.055 * step + 0.04 * idea
            angle = 0.08 * cos(phase) * pace + 0.15 * idea
            height = 3.5 * idea - 2 * cos(2 * phase) * pace
            arm = 0.32 - 0.31 * step + 1.38 * idea
            look = CGPoint(x: step - idea, y: 0.2 + 0.8 * idea)
            if active && pIdea >= 1.78 && pIdea - dt < 1.78 { spawnThoughtStar() }
        case .reading:
            let p = (t / 1.7).truncatingRemainder(dividingBy: 1)
            let scan = smoothstep(0.04, 0.81, p) - smoothstep(0.85, 1, p)
            look = CGPoint(x: scan * 2 - 1, y: -0.95)
            angle = 0.10 - scan * 0.18
            roll = 0.045 - scan * 0.09
            height = -2 - 2.6 * sin(p * .pi)
            arm = -0.78 + scan * 1.03
        case .coding:
            let p = t.truncatingRemainder(dividingBy: 1.12) / 1.12
            let raise = smoothstep(0.06, 0.42, p) - smoothstep(0.42, 0.54, p)
            let strike = smoothstep(0.43, 0.54, p) - smoothstep(0.58, 0.83, p)
            arm = 0.38 + raise * 0.82 - strike * 0.31
            angle = -0.05 + 0.12 * raise - 0.08 * strike
            roll = 0.055 * raise - 0.075 * strike
            height = raise * 1.5 - strike * 2.6
            look = CGPoint(x: 0.92, y: -0.95)
            let beat = Int(t / 1.12)
            if p >= 0.59 && beat != lastBeat {
                lastBeat = beat
                if active {
                    giftSquash.impulse(-3.5)
                    hat.impulse(1.1)
                    spawnCraftSparks(x: 150, y: 46)
                }
            }
        case .running:
            let phase = t * .pi * 2.35
            step = sin(phase)
            roll = 0.052 * cos(phase)
            arm = 1.16 + 0.43 * sin(phase + 0.8)
            other = 0.35 - 0.34 * step
            let beat = Int(t * 2.35)
            if beat != lastBeat {
                lastBeat = beat
                if active {
                    jump(87)
                    bellSwing.impulse(beat % 2 == 0 ? 4 : -4)
                    if beat % 2 == 1 { spawnChimeRing() }
                }
            }
        case .celebrate:
            let p = t.truncatingRemainder(dividingBy: 4.8)
            let beat = Int(t / 4.8) * 2 + (p >= 0.84 ? 1 : 0)
            let cheer = smoothstep(0.10, 0.35, p) * (1 - smoothstep(1.38, 2.05, p))
            arm = 0.3 + cheer * (1.48 + 0.24 * sin(14 * p))
            other = arm + 0.16 * sin(10 * p)
            angle = 0.09 * sin(4 * t)
            dip = -0.065 * (smoothstep(0, 0.1, p) - smoothstep(0.1, 0.2, p))
            if p >= 0.18 && beat != lastBeat {
                lastBeat = beat
                if active { jump(beat % 2 == 0 ? 185 : 149); spawnConfettiWave(count: 14) }
            }
        case .oops:
            angle = 0.16 + 0.14 * sin(t * 16) * exp(-t * 1.8)
            height = -3 * smoothstep(0.34, 1.1, t)
            arm = 0.45 * exp(-t * 1.5)
            look = CGPoint(x: -0.7, y: -0.9)
            if t > nextEffect && active { nextEffect = t + 2.3; spawnSweatDrop() }
        case .sleep:
            angle = 0.23 + 0.04 * sin(t * 1.2)
            height = -6 + 1.4 * sin(t * 1.2)
            roll = 0.06
            if t > nextEffect && active { nextEffect = t + 2.18; spawnZzz() }
        }

        if let pointer, state != .sleep {
            look = pointer
            angle -= 0.09 * pointer.x
            height += pointer.y * 2
        }
        if waveTime >= 0.11 && waveTime - dt < 0.11 && !isDragging { jump(146) }
        if isDragging {
            roll = 0.13 * tanh(dragSmoothVx / 10)
            angle = -roll * 0.55
            arm = 0.45 + roll
            other = 0.45 - roll
            step = sin(time * 7) * 0.4
            dip = 0.045 * tanh(dragSmoothVy / 10)
            rig.lift += (7 * energy - rig.lift) * blend
            airSpeed = 0
            dragSmoothVx *= exp(-dt * 9)
            dragSmoothVy *= exp(-dt * 9)
        } else if rig.lift > 0 || airSpeed > 0 {
            airSpeed -= 930 * dt
            rig.lift = max(0, rig.lift + airSpeed * dt)
            if rig.lift == 0 {
                squash.impulse(airSpeed * 0.009)
                hat.impulse(-1.1)
                if airSpeed < -102 && !quiet && showSnow { spawnSnowPuff(x: 89, y: 17, count: 4) }
                airSpeed = 0
            }
        }
        let focus = wave * (1.71 + 0.34 * sin(waveTime * 17))
        let breath = sin(time * 1.56 + sin(time * 0.47) * 0.45)
        let resting = weight(.idle) + weight(.sleep)
        seat.step(isDragging ? 0 : resting * (1 - wave), dt, stiffness: 300, damping: 28)
        weightShift.step(isDragging ? 0 : shift * energy, dt, stiffness: 340, damping: 30)
        rig.seated = min(1, max(0, seat.value))
        rig.weightShift = weightShift.value
        let armTarget = arm * (1 - wave) + focus
        let handEnergy = quiet ? 0.12 : 1.0
        right.step(armTarget * handEnergy + (quiet ? weight(.running) * 0.85 : 0), dt, stiffness: 460, damping: 32)
        left.step(other * energy, dt)
        lean.step((roll + wave * 0.045) * energy, dt)
        tilt.step((angle + wave * 0.1) * (quiet ? 0.4 : 1), dt)
        nod.step((height + breath * 0.8) * energy, dt)
        hat.step(-tilt.velocity * 0.072 - lean.velocity * 0.15 - airSpeed * 0.0007 + breath * 0.027 * energy, dt, stiffness: 90, damping: 10)
        squash.step(dip * energy, dt, stiffness: 300, damping: 18)
        stride.step(step * energy, dt, stiffness: 380, damping: 27)
        sip.step(drink, dt)
        gazeX.step(look.x * energy, dt, stiffness: 580, damping: 40)
        gazeY.step(look.y * energy, dt, stiffness: 580, damping: 40)
        giftSquash.step(1, dt, stiffness: 280, damping: 13)
        bellSwing.step(-right.velocity * 0.12, dt, stiffness: 135, damping: 11)
        malletAngle.step(-1.75 + 1.42 * right.value, dt, stiffness: 760, damping: 41)
        rig.lean = lean.value
        rig.tilt = tilt.value
        rig.nod = nod.value
        rig.hat = min(0.16, max(-0.18, hat.value))
        rig.stretch = 1 + min(0.05, max(-0.075, squash.value))
        rig.look = CGPoint(x: gazeX.value, y: gazeY.value)
        rig.lid = min(1, max(blink, sleep, smoothstep(0.51, 0.91, sip.value), smoothstep(0.35, 0.95, wave)))
        rig.breath = breath * energy
        rig.left = left.value
        rig.right = right.value
        rig.stride = stride.value
        rig.sip = sip.value
        rig.cup = weight(.idle)
        rig.chin = weight(.thinking) + weight(.oops) + weight(.sleep)
        rig.glasses = min(1, working)
        stepParticles(dt: dt)
    }

    // MARK: - Particle Spawners

    private func spawnSnowPuff(x: CGFloat, y: CGFloat, count: Int) {
        for i in 0..<count {
            let side: CGFloat = (i % 2 == 0) ? -1.0 : 1.0
            let spread = CGFloat(i) / CGFloat(max(1, count))
            particles.append(FXParticle(
                kind: .puff,
                x: x + side * (10 + spread * 18),
                y: y + CGFloat.random(in: 0...4),
                vx: side * CGFloat.random(in: 14...42),
                vy: CGFloat.random(in: 10...28),
                size: CGFloat.random(in: 3.5...6.5),
                rot: 0, vrot: 0,
                maxAge: CGFloat.random(in: 0.42...0.68),
                color: NSColor(srgbRed: 0.95, green: 0.98, blue: 1.0, alpha: 0.72),
                gravity: -28, drag: 3.0
            ))
        }
    }

    private func spawnSteam(count: Int) {
        let mug = rig.steam
        for _ in 0..<count {
            particles.append(FXParticle(
                kind: .steam,
                x: mug.x + CGFloat.random(in: -4...4),
                y: mug.y + 2,
                vx: CGFloat.random(in: -9 ... -2),
                vy: CGFloat.random(in: 18...28),
                size: CGFloat.random(in: 3.5...6.0),
                rot: 0, vrot: CGFloat.random(in: -1...1),
                maxAge: CGFloat.random(in: 1.15...1.65),
                color: NSColor(srgbRed: 0.96, green: 0.985, blue: 1.0, alpha: 0.65),
                gravity: 6, drag: 1.2
            ))
        }
    }

    private func spawnCraftSparks(x: CGFloat, y: CGFloat) {
        let gold = NSColor(srgbRed: 0.98, green: 0.84, blue: 0.44, alpha: 1.0)
        let ice = NSColor(srgbRed: 0.62, green: 0.88, blue: 1.0, alpha: 1.0)
        for i in 0..<6 {
            let ang = CGFloat.random(in: 0.3...(.pi - 0.3))
            let spd = CGFloat.random(in: 42...88)
            particles.append(FXParticle(
                kind: (i % 2 == 0) ? .star : .spark,
                x: x, y: y,
                vx: cos(ang) * spd,
                vy: sin(ang) * spd,
                size: CGFloat.random(in: 3.2...5.8),
                rot: CGFloat.random(in: 0...3.14),
                vrot: CGFloat.random(in: -6...6),
                maxAge: CGFloat.random(in: 0.42...0.65),
                color: (i % 2 == 0) ? gold : ice,
                gravity: -165, drag: 1.6
            ))
        }
    }

    private func spawnThoughtStar() {
        let gold = NSColor(srgbRed: 0.98, green: 0.84, blue: 0.44, alpha: 1.0)
        let ice = NSColor(srgbRed: 0.62, green: 0.88, blue: 1.0, alpha: 1.0)
        particles.append(FXParticle(
            kind: .star,
            x: 47, y: 160,
            vx: CGFloat.random(in: -8...8),
            vy: CGFloat.random(in: 14...24),
            size: CGFloat.random(in: 5.5...8.5),
            rot: 0, vrot: CGFloat.random(in: -2.2...2.2),
            maxAge: 1.35,
            color: Bool.random() ? gold : ice,
            gravity: 4, drag: 0.9
        ))
    }

    private func spawnChimeRing() {
        particles.append(FXParticle(
            kind: .ring,
            x: rig.grip.x, y: rig.grip.y - 12,
            vx: 0, vy: 0,
            size: 12,
            rot: 0, vrot: 0,
            maxAge: 0.52,
            color: NSColor(srgbRed: 0.97, green: 0.82, blue: 0.44, alpha: 0.95)
        ))
    }

    private func spawnConfettiWave(count: Int) {
        let palette = [
            NSColor(srgbRed: 0.97, green: 0.82, blue: 0.44, alpha: 1.0),
            NSColor(srgbRed: 0.58, green: 0.84, blue: 0.98, alpha: 1.0),
            NSColor(srgbRed: 0.48, green: 0.82, blue: 0.66, alpha: 1.0),
            NSColor(srgbRed: 0.93, green: 0.50, blue: 0.57, alpha: 1.0),
        ]
        for i in 0..<count {
            let isRight = (i % 2 == 0)
            let ang = isRight
                ? CGFloat.random(in: 0.28...1.32)
                : CGFloat.random(in: 1.82...2.86)
            let spd = CGFloat.random(in: 62...124)
            let sideX: CGFloat = isRight ? 1.0 : -1.0
            particles.append(FXParticle(
                kind: (i % 3 == 0) ? .star : .confetti,
                x: 92 + sideX * 38,
                y: 98 + rig.lift * 0.45,
                vx: cos(ang) * spd,
                vy: sin(ang) * spd + 14,
                size: (i % 3 == 0) ? CGFloat.random(in: 4.5...6.5) : CGFloat.random(in: 6.5...9.0),
                rot: CGFloat.random(in: 0...6.28),
                vrot: CGFloat.random(in: -9...9),
                maxAge: CGFloat.random(in: 0.95...1.45),
                color: palette[i % palette.count],
                gravity: -155, drag: 2.2
            ))
        }
    }

    private func spawnClickSparkles() {
        let gold = NSColor(srgbRed: 0.98, green: 0.84, blue: 0.46, alpha: 1.0)
        let ice = NSColor(srgbRed: 0.62, green: 0.88, blue: 1.0, alpha: 1.0)
        for i in 0..<8 {
            let ang = CGFloat(i) * (.pi / 4.0) + 0.2
            let spd = CGFloat.random(in: 52...90)
            particles.append(FXParticle(
                kind: .star,
                x: 92 + cos(ang) * 28,
                y: 92 + sin(ang) * 28,
                vx: cos(ang) * spd,
                vy: sin(ang) * spd,
                size: CGFloat.random(in: 5.0...7.5),
                rot: 0, vrot: CGFloat.random(in: -5...5),
                maxAge: 0.65,
                color: (i % 2 == 0) ? gold : ice,
                gravity: -40, drag: 2.6
            ))
        }
    }

    private func spawnSweatDrop() {
        let headP = SantaRig.point(328, 174).applying(rig.head)
        particles.append(FXParticle(
            kind: .sweat,
            x: headP.x, y: headP.y,
            vx: 2, vy: -20,
            size: 6.5, rot: 0, vrot: 0,
            maxAge: 0.85,
            color: NSColor(srgbRed: 0.56, green: 0.86, blue: 1.0, alpha: 0.95),
            gravity: -28, drag: 0.6
        ))
    }

    private func spawnZzz() {
        let headP = SantaRig.point(362, 114).applying(rig.head)
        particles.append(FXParticle(
            kind: .zzz,
            x: headP.x, y: headP.y,
            vx: 12, vy: 15,
            size: 11.0, rot: -0.1, vrot: 0.08,
            maxAge: 1.95,
            color: NSColor(srgbRed: 0.62, green: 0.86, blue: 0.98, alpha: 1.0),
            gravity: 0, drag: 0.25
        ))
    }

    private func stepParticles(dt: CGFloat) {
        if particles.isEmpty { return }
        for i in (0..<particles.count).reversed() {
            particles[i].age += dt
            if particles[i].age >= particles[i].maxAge {
                particles.remove(at: i)
                continue
            }
            particles[i].vy += particles[i].gravity * dt
            let damp = max(0, 1.0 - particles[i].drag * dt)
            particles[i].vx *= damp
            particles[i].vy *= damp
            if particles[i].kind == .confetti {
                particles[i].vx += sin(time * 9.0 + CGFloat(i)) * 22 * dt
            } else if particles[i].kind == .steam || particles[i].kind == .zzz {
                particles[i].vx += sin(time * 3.0 + CGFloat(i) * 1.3) * 14 * dt
            }
            particles[i].x += particles[i].vx * dt
            particles[i].y += particles[i].vy * dt
            particles[i].rot += particles[i].vrot * dt
        }
        // Keep particle count bounded
        if particles.count > 90 {
            particles.removeFirst(particles.count - 90)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clear(bounds)
        if useStage { ctx.restoreGState(); return }
        ctx.scaleBy(x: bounds.width / Self.logicalSize, y: bounds.height / Self.logicalSize)
        ctx.interpolationQuality = .high
        let animated = !reduced
        if showSnow && animated { drawSnow(ctx: ctx, front: false) }
        drawSnowbank(ctx: ctx)
        let shadow = max(0.52, 1 - rig.lift * 0.023)
        drawContactShadow(ctx: ctx, centerX: 88, y: 17, width: 78 * shadow, height: 12, alpha: 0.46 * shadow)
        if state == .celebrate && animated && stateTime < 2.2 {
            ctx.saveGState()
            ctx.setAlpha(smoothstep(0.1, 0.35, stateTime) * (1 - smoothstep(1.2, 2.2, stateTime)))
            drawCelebrateRays(ctx: ctx)
            ctx.restoreGState()
        }
        rig.draw(in: ctx, sprites: sprites) { drawTinySpectacles(ctx: ctx) }
        for s in SantaState.allCases where s != .idle {
            let alpha = weights[s, default: 0]
            if alpha < 0.01 { continue }
            ctx.saveGState()
            if alpha < 0.995 {
                ctx.setAlpha(alpha)
                ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            }
            drawStateProps(ctx: ctx, state: s)
            if alpha < 0.995 { ctx.endTransparencyLayer() }
            ctx.restoreGState()
        }
        if animated {
            drawParticles(ctx: ctx)
            if showSnow { drawSnow(ctx: ctx, front: true) }
        }
        ctx.restoreGState()
    }

    private func drawSnowbank(ctx: CGContext) {
        ctx.saveGState()
        drawContactShadow(ctx: ctx, centerX: 94, y: 11, width: 150, height: 19, alpha: 0.25)

        let snowPath = NSBezierPath()
        snowPath.move(to: NSPoint(x: 28, y: 16))
        snowPath.curve(to: NSPoint(x: 68, y: 24), controlPoint1: NSPoint(x: 34, y: 22), controlPoint2: NSPoint(x: 50, y: 26))
        snowPath.curve(to: NSPoint(x: 120, y: 24), controlPoint1: NSPoint(x: 84, y: 27), controlPoint2: NSPoint(x: 104, y: 27))
        snowPath.curve(to: NSPoint(x: 160, y: 16), controlPoint1: NSPoint(x: 138, y: 26), controlPoint2: NSPoint(x: 154, y: 22))
        snowPath.curve(to: NSPoint(x: 28, y: 16), controlPoint1: NSPoint(x: 136, y: 6), controlPoint2: NSPoint(x: 52, y: 6))
        snowPath.close()

        NSGradient(colors: [
            NSColor(srgbRed: 0.99, green: 0.997, blue: 1.0, alpha: 0.97),
            NSColor(srgbRed: 0.87, green: 0.93, blue: 0.98, alpha: 0.96),
            NSColor(srgbRed: 0.72, green: 0.82, blue: 0.92, alpha: 0.94),
        ])?.draw(in: snowPath, angle: -90)

        let ridge = NSBezierPath()
        ridge.move(to: NSPoint(x: 38, y: 19))
        ridge.curve(to: NSPoint(x: 150, y: 19), controlPoint1: NSPoint(x: 68, y: 26), controlPoint2: NSPoint(x: 120, y: 26))
        NSColor(white: 1.0, alpha: 0.85).setStroke()
        ridge.lineWidth = 1.4
        ridge.lineCapStyle = .round
        ridge.stroke()

        for (gx, gy, ph) in [(CGFloat(46), CGFloat(17), CGFloat(0.0)), (118, 20, 1.4), (144, 16, 2.7)] {
            let a = max(0, sin(time * 2.4 + ph)) * 0.85
            if a > 0.15 {
                drawFourPointStar(center: NSPoint(x: gx, y: gy), r: 2.6 + a * 1.4, color: NSColor(white: 1.0, alpha: a))
            }
        }
        ctx.restoreGState()
    }

    private func drawContactShadow(ctx: CGContext, centerX: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        guard let grad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                NSColor(srgbRed: 0.09, green: 0.15, blue: 0.24, alpha: alpha).cgColor,
                NSColor(srgbRed: 0.09, green: 0.15, blue: 0.24, alpha: 0.0).cgColor,
            ] as CFArray,
            locations: [0.0, 1.0]
        ) else { return }
        ctx.translateBy(x: centerX, y: y)
        ctx.scaleBy(x: width / height, y: 1.0)
        ctx.drawRadialGradient(grad, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: height / 2, options: [])
    }

    private func drawCelebrateRays(ctx: CGContext) {
        let center = CGPoint(x: 92, y: 84 + rig.lift * 0.45)
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: time * 0.24)
        guard let rayGrad = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                NSColor(srgbRed: 0.98, green: 0.85, blue: 0.48, alpha: 0.26).cgColor,
                NSColor(srgbRed: 0.98, green: 0.85, blue: 0.48, alpha: 0.0).cgColor,
            ] as CFArray,
            locations: [0.0, 1.0]
        ) else {
            ctx.restoreGState()
            return
        }
        for i in 0..<8 {
            ctx.saveGState()
            ctx.rotate(by: CGFloat(i) * (.pi / 4.0))
            let ray = NSBezierPath()
            ray.move(to: .zero)
            ray.line(to: NSPoint(x: -11, y: 76))
            ray.line(to: NSPoint(x: 11, y: 76))
            ray.close()
            ray.addClip()
            ctx.drawLinearGradient(rayGrad, start: .zero, end: CGPoint(x: 0, y: 76), options: [])
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    private func drawTinySpectacles(ctx: CGContext) {
        let l = SantaRig.point(193, 214), r = SantaRig.point(258, 217)
        let lx = l.x, ly = l.y, rx = r.x, ry = r.y
        let rad: CGFloat = 8.5
        let lensTint = NSColor(srgbRed: 0.84, green: 0.95, blue: 1.0, alpha: 0.06)
        let brass = NSColor(srgbRed: 0.90, green: 0.72, blue: 0.36, alpha: 0.95)
        let brassRim = NSColor(srgbRed: 0.48, green: 0.34, blue: 0.14, alpha: 0.70)

        for (ex, ey) in [(lx, ly), (rx, ry)] {
            let lens = NSBezierPath(ovalIn: NSRect(x: ex - rad, y: ey - rad, width: rad * 2, height: rad * 2))
            lensTint.setFill()
            lens.fill()
            brassRim.setStroke()
            lens.lineWidth = 2.1
            lens.stroke()
            brass.setStroke()
            lens.lineWidth = 1.3
            lens.stroke()
            let glint = NSBezierPath()
            glint.move(to: NSPoint(x: ex - rad * 0.52, y: ey + rad * 0.32))
            glint.curve(to: NSPoint(x: ex - rad * 0.10, y: ey + rad * 0.60),
                        controlPoint1: NSPoint(x: ex - rad * 0.46, y: ey + rad * 0.55),
                        controlPoint2: NSPoint(x: ex - rad * 0.28, y: ey + rad * 0.65))
            NSColor(white: 1.0, alpha: 0.75).setStroke()
            glint.lineWidth = 1.0
            glint.lineCapStyle = .round
            glint.stroke()
        }
        let bridge = NSBezierPath()
        bridge.move(to: NSPoint(x: lx + rad - 0.5, y: ly + 0.4))
        bridge.curve(to: NSPoint(x: rx - rad + 0.5, y: ry + 0.4),
                     controlPoint1: NSPoint(x: (lx + rx) / 2 - 0.8, y: ly + 2.8),
                     controlPoint2: NSPoint(x: (lx + rx) / 2 + 0.8, y: ry + 2.8))
        brassRim.setStroke(); bridge.lineWidth = 2.0; bridge.stroke()
        brass.setStroke(); bridge.lineWidth = 1.25; bridge.stroke()
    }

    private func drawStateProps(ctx: CGContext, state: SantaState) {
        let gold = NSColor(srgbRed: 0.96, green: 0.80, blue: 0.42, alpha: 1.0)
        let goldDark = NSColor(srgbRed: 0.72, green: 0.52, blue: 0.18, alpha: 1.0)

        switch state {
        case .thinking:
            ctx.saveGState()
            ctx.translateBy(x: 31 + rig.weightShift * 0.45, y: 140 + 8 * inspiration)
            ctx.rotate(by: 0.2 - 0.14 * inspiration)
            let bulb = NSBezierPath(ovalIn: NSRect(x: -10, y: -10, width: 20, height: 20))
            NSGradient(starting: .white, ending: gold)?.draw(in: bulb, angle: -90)
            goldDark.setStroke(); bulb.lineWidth = 1; bulb.stroke()
            ctx.setLineCap(.round)
            ctx.setLineWidth(1.5)
            ctx.setStrokeColor(goldDark.cgColor)
            ctx.strokeLineSegments(between: [CGPoint(x: 0, y: -9), CGPoint(x: -3, y: 1),
                                             CGPoint(x: 0, y: -9), CGPoint(x: 3, y: 1)])
            ctx.setLineWidth(2.4)
            ctx.setStrokeColor(NSColor.white.cgColor)
            for (y, radius): (CGFloat, CGFloat) in [(-10, 5), (-13, 3)] {
                ctx.strokeLineSegments(between: [CGPoint(x: -radius, y: y), CGPoint(x: radius, y: y)])
            }
            ctx.setStrokeColor(gold.cgColor)
            for i in 0..<5 {
                let a = CGFloat(i) * .pi / 4
                let r = 16 + 5 * inspiration
                ctx.strokeLineSegments(between: [CGPoint(x: 13 * cos(a), y: 13 * sin(a)),
                                                 CGPoint(x: r * cos(a), y: r * sin(a))])
            }
            ctx.restoreGState()

        case .reading:
            ctx.saveGState()
            ctx.translateBy(x: rig.page.x, y: rig.page.y - 3)
            ctx.rotate(by: rig.lean - 0.04)
            let paper = NSBezierPath(roundedRect: NSRect(x: -28, y: -13, width: 56, height: 26), xRadius: 2, yRadius: 2)
            NSGradient(starting: NSColor(red: 1, green: 0.97, blue: 0.87, alpha: 1), ending: NSColor(red: 0.93, green: 0.78, blue: 0.55, alpha: 1))?.draw(in: paper, angle: -90)
            for y in [-13, 11] {
                let edge = NSBezierPath(roundedRect: NSRect(x: -30, y: y, width: 60, height: 4), xRadius: 2, yRadius: 2)
                NSGradient(starting: .white, ending: goldDark)?.draw(in: edge, angle: -90)
            }
            for row in 0..<4 {
                goldDark.withAlphaComponent(0.65).setFill()
                NSBezierPath(roundedRect: NSRect(x: -21, y: CGFloat(6 - row * 4), width: row == 3 ? 24 : 41, height: 1.3), xRadius: 0.6, yRadius: 0.6).fill()
            }
            ctx.restoreGState()
            let mx = rig.grip.x - 19
            let my = rig.grip.y + 10
            ctx.saveGState()
            ctx.translateBy(x: mx, y: my)
            NSColor(srgbRed: 0.05, green: 0.09, blue: 0.16, alpha: 0.22).setFill()
            NSBezierPath(ovalIn: NSRect(x: -11, y: -13, width: 22, height: 22)).fill()
            NSColor(srgbRed: 0.48, green: 0.29, blue: 0.18, alpha: 1.0).setStroke()
            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: 9, y: -5))
            handle.line(to: NSPoint(x: 19, y: -10))
            handle.lineWidth = 4.6
            handle.lineCapStyle = .round
            handle.stroke()
            let lens = NSBezierPath(ovalIn: NSRect(x: -11, y: -11, width: 22, height: 22))
            NSColor(srgbRed: 0.72, green: 0.90, blue: 1.0, alpha: 0.32).setFill()
            lens.fill()
            goldDark.setStroke(); lens.lineWidth = 3.8; lens.stroke()
            gold.setStroke(); lens.lineWidth = 2.2; lens.stroke()
            NSColor(white: 1.0, alpha: 0.74).setFill()
            NSBezierPath(ovalIn: NSRect(x: -6.5, y: 2.5, width: 6.5, height: 3.4)).fill()
            ctx.restoreGState()

        case .coding:
            // Emerald-gold gift box reacting with real impact squash!
            let gx: CGFloat = 149, gy: CGFloat = 15
            let gsy = giftSquash.value
            let gsx = 1.0 / sqrt(max(0.7, gsy))
            ctx.saveGState()
            ctx.translateBy(x: gx, y: gy)
            NSColor(srgbRed: 0.08, green: 0.15, blue: 0.24, alpha: 0.32).setFill()
            NSBezierPath(ovalIn: NSRect(x: -18, y: -4, width: 36, height: 9)).fill()
            ctx.scaleBy(x: gsx, y: gsy)
            let box = NSBezierPath(roundedRect: NSRect(x: -15, y: 0, width: 30, height: 24), xRadius: 3.5, yRadius: 3.5)
            NSGradient(colors: [
                NSColor(srgbRed: 0.26, green: 0.62, blue: 0.50, alpha: 1.0),
                NSColor(srgbRed: 0.14, green: 0.39, blue: 0.32, alpha: 1.0),
            ])?.draw(in: box, angle: -80)
            let lid = NSBezierPath(roundedRect: NSRect(x: -17, y: 19, width: 34, height: 7.5), xRadius: 2.5, yRadius: 2.5)
            NSGradient(colors: [
                NSColor(srgbRed: 0.31, green: 0.69, blue: 0.56, alpha: 1.0),
                NSColor(srgbRed: 0.17, green: 0.44, blue: 0.36, alpha: 1.0),
            ])?.draw(in: lid, angle: -90)
            let silk = NSGradient(colors: [goldDark, NSColor(red: 1, green: 0.93, blue: 0.62, alpha: 1), gold])
            silk?.draw(in: NSRect(x: -15, y: 9.5, width: 30, height: 4.8), angle: 90)
            silk?.draw(in: NSRect(x: -3.2, y: 0, width: 6.4, height: 26.5), angle: 0)
            let bowL = NSBezierPath(ovalIn: NSRect(x: -11, y: 25.5, width: 11, height: 7.5))
            let bowR = NSBezierPath(ovalIn: NSRect(x: 0, y: 25.5, width: 11, height: 7.5))
            silk?.draw(in: bowL, angle: 75)
            silk?.draw(in: bowR, angle: 105)
            goldDark.withAlphaComponent(0.55).setStroke(); bowL.lineWidth = 1; bowL.stroke(); bowR.stroke()
            silk?.draw(in: NSBezierPath(ovalIn: NSRect(x: -3, y: 24, width: 6, height: 6)), angle: -90)
            ctx.restoreGState()

            // Spring-driven dimensional wooden mallet!
            ctx.saveGState()
            ctx.translateBy(x: rig.grip.x, y: rig.grip.y)
            ctx.rotate(by: malletAngle.value)
            let handle = NSBezierPath(roundedRect: NSRect(x: -2.4, y: -3, width: 4.8, height: 22), xRadius: 2, yRadius: 2)
            NSGradient(colors: [
                NSColor(srgbRed: 0.66, green: 0.44, blue: 0.26, alpha: 1.0),
                NSColor(srgbRed: 0.44, green: 0.26, blue: 0.14, alpha: 1.0),
            ])?.draw(in: handle, angle: 0)
            let head = NSBezierPath(roundedRect: NSRect(x: -9.5, y: 15, width: 19, height: 10.5), xRadius: 3.5, yRadius: 3.5)
            NSGradient(colors: [
                NSColor(srgbRed: 1.0, green: 0.89, blue: 0.56, alpha: 1.0),
                gold, goldDark,
            ])?.draw(in: head, angle: -90)
            NSColor(srgbRed: 0.48, green: 0.32, blue: 0.12, alpha: 0.45).setStroke()
            head.lineWidth = 0.8; head.stroke()
            ctx.restoreGState()

        case .running:
            ctx.saveGState()
            ctx.translateBy(x: rig.grip.x, y: rig.grip.y)
            ctx.rotate(by: bellSwing.value - 0.24)
            ctx.translateBy(x: 0, y: -20)
            NSColor(srgbRed: 0.45, green: 0.26, blue: 0.16, alpha: 1.0).setFill()
            NSBezierPath(roundedRect: NSRect(x: -2.8, y: 12, width: 5.6, height: 11), xRadius: 2.5, yRadius: 2.5).fill()
            let bell = NSBezierPath()
            bell.move(to: NSPoint(x: -10, y: 12))
            bell.curve(to: NSPoint(x: 10, y: 12), controlPoint1: NSPoint(x: -8, y: 18), controlPoint2: NSPoint(x: 8, y: 18))
            bell.curve(to: NSPoint(x: 14, y: -3), controlPoint1: NSPoint(x: 10, y: 4), controlPoint2: NSPoint(x: 13, y: 0))
            bell.line(to: NSPoint(x: -14, y: -3))
            bell.curve(to: NSPoint(x: -10, y: 12), controlPoint1: NSPoint(x: -13, y: 0), controlPoint2: NSPoint(x: -10, y: 4))
            bell.close()
            NSGradient(colors: [
                goldDark, gold, NSColor(srgbRed: 1.0, green: 0.95, blue: 0.67, alpha: 1.0),
                gold, NSColor(srgbRed: 0.73, green: 0.41, blue: 0.08, alpha: 1.0),
            ])?.draw(in: bell, angle: 0)
            let rim = NSBezierPath(roundedRect: NSRect(x: -14.6, y: -4, width: 29.2, height: 3), xRadius: 1.5, yRadius: 1.5)
            NSGradient(starting: .white, ending: goldDark)?.draw(in: rim, angle: -90)
            goldDark.setFill()
            NSBezierPath(ovalIn: NSRect(x: -3.5, y: -6.5, width: 7, height: 7)).fill()
            ctx.restoreGState()

        case .celebrate:
            let peak = SantaRig.point(270, 64).applying(rig.head)
            drawFourPointStar(center: NSPoint(x: peak.x, y: min(179, peak.y + 10)), r: 6 + sin(time * 7.5), color: gold)

        case .oops:
            ctx.saveGState()
            ctx.translateBy(x: 35, y: 144 + rig.lift * 0.5)
            ctx.rotate(by: rig.tilt - 0.3)
            let badge = NSBezierPath(ovalIn: NSRect(x: -12, y: -12, width: 24, height: 24))
            NSGradient(colors: [
                NSColor(srgbRed: 0.98, green: 0.76, blue: 0.36, alpha: 0.98),
                NSColor(srgbRed: 0.89, green: 0.52, blue: 0.30, alpha: 0.98),
            ])?.draw(in: badge, angle: -90)
            NSColor(white: 1.0, alpha: 0.7).setStroke()
            badge.lineWidth = 1.4; badge.stroke()
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 16, weight: .black),
                .foregroundColor: NSColor.white,
            ]
            let s = NSString(string: "!")
            let sz = s.size(withAttributes: attrs)
            s.draw(at: NSPoint(x: -sz.width / 2, y: -sz.height / 2 + 0.5), withAttributes: attrs)
            ctx.restoreGState()

        case .sleep:
            ctx.saveGState()
            ctx.translateBy(x: 38, y: 144 + sin(time * 1.05) * 2.2)
            let moon = NSBezierPath()
            moon.appendArc(withCenter: .zero, radius: 11.5, startAngle: 50, endAngle: 310, clockwise: false)
            moon.curve(to: NSPoint(x: cos(50 * .pi / 180) * 11.5, y: sin(50 * .pi / 180) * 11.5),
                       controlPoint1: NSPoint(x: 2, y: -7),
                       controlPoint2: NSPoint(x: 2, y: 7))
            moon.close()
            NSColor(srgbRed: 0.98, green: 0.86, blue: 0.54, alpha: 0.95).setFill()
            moon.fill()
            ctx.restoreGState()
            drawFourPointStar(center: NSPoint(x: 56, y: 158 + sin(time * 1.8) * 1.5), r: 3.8, color: gold)

        case .idle:
            break
        }
    }

    private func drawParticles(ctx: CGContext) {
        for p in particles {
            let t = p.age / p.maxAge
            let fade: CGFloat = (p.kind == .steam || p.kind == .zzz || p.kind == .sweat) ? sin(t * .pi) : (1.0 - t)
            if fade <= 0.01 { continue }

            switch p.kind {
            case .puff:
                p.color.withAlphaComponent(p.color.alphaComponent * fade).setFill()
                let r = p.size * (0.65 + t * 0.85)
                NSBezierPath(ovalIn: NSRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()

            case .steam:
                let r = p.size * (0.45 + t * 0.9)
                let wisp = NSBezierPath()
                wisp.move(to: NSPoint(x: p.x, y: p.y - r))
                wisp.curve(to: NSPoint(x: p.x - 1, y: p.y + r),
                           controlPoint1: NSPoint(x: p.x + r, y: p.y),
                           controlPoint2: NSPoint(x: p.x - r, y: p.y))
                wisp.lineWidth = 1.35 + t
                wisp.lineCapStyle = .round
                p.color.withAlphaComponent(fade * 0.62).setStroke()
                wisp.stroke()

            case .spark:
                p.color.withAlphaComponent(fade).setFill()
                let r = p.size * (1.0 - t * 0.5)
                NSBezierPath(ovalIn: NSRect(x: p.x - r * 0.55, y: p.y - r * 0.55, width: r * 1.1, height: r * 1.1)).fill()

            case .star:
                drawFourPointStar(center: NSPoint(x: p.x, y: p.y), r: p.size * (0.85 + (1 - t) * 0.3), rot: p.rot, color: p.color.withAlphaComponent(fade))

            case .confetti:
                ctx.saveGState()
                ctx.translateBy(x: p.x, y: p.y)
                ctx.rotate(by: p.rot)
                let flipW = max(0.25, abs(cos(p.rot * 1.7)))
                p.color.withAlphaComponent(fade).setFill()
                NSBezierPath(roundedRect: NSRect(x: -p.size * 0.5, y: -1.8 * flipW, width: p.size, height: 3.6 * flipW), xRadius: 1, yRadius: 1).fill()
                ctx.restoreGState()

            case .ring:
                let r = 14 + t * 20
                p.color.withAlphaComponent(fade * 0.85).setStroke()
                let arc = NSBezierPath()
                arc.appendArc(withCenter: NSPoint(x: p.x, y: p.y), radius: r, startAngle: -35, endAngle: 35)
                arc.lineWidth = 2.0 * (1.0 - t * 0.4)
                arc.lineCapStyle = .round
                arc.stroke()

            case .sweat:
                ctx.saveGState()
                let drop = NSBezierPath()
                drop.move(to: NSPoint(x: p.x, y: p.y + p.size))
                drop.curve(to: NSPoint(x: p.x, y: p.y - p.size * 0.55), controlPoint1: NSPoint(x: p.x + p.size * 0.85, y: p.y - p.size * 0.1), controlPoint2: NSPoint(x: p.x + p.size * 0.6, y: p.y - p.size * 0.55))
                drop.curve(to: NSPoint(x: p.x, y: p.y + p.size), controlPoint1: NSPoint(x: p.x - p.size * 0.6, y: p.y - p.size * 0.55), controlPoint2: NSPoint(x: p.x - p.size * 0.85, y: p.y - p.size * 0.1))
                drop.close()
                p.color.withAlphaComponent(fade).setFill()
                drop.fill()
                NSColor(white: 1.0, alpha: fade * 0.7).setFill()
                NSBezierPath(ovalIn: NSRect(x: p.x - 1.8, y: p.y - 1.2, width: 2.2, height: 3.4)).fill()
                ctx.restoreGState()

            case .zzz:
                let fs = p.size + t * 6.0
                let sh = NSShadow()
                sh.shadowColor = NSColor(srgbRed: 0.06, green: 0.12, blue: 0.22, alpha: 0.5 * fade)
                sh.shadowBlurRadius = 3
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: fs, weight: .bold),
                    .foregroundColor: p.color.withAlphaComponent(fade),
                    .shadow: sh,
                ]
                NSString(string: "Z").draw(at: NSPoint(x: p.x, y: p.y), withAttributes: attrs)
            }
        }
    }

    private func drawFourPointStar(center: NSPoint, r: CGFloat, rot: CGFloat = 0, color: NSColor) {
        let ir = r * 0.32
        let path = NSBezierPath()
        for i in 0..<8 {
            let rad = (i % 2 == 0) ? r : ir
            let ang = CGFloat(i) * (.pi / 4.0) - (.pi / 2.0) + rot
            let pt = NSPoint(x: center.x + cos(ang) * rad, y: center.y + sin(ang) * rad)
            if i == 0 { path.move(to: pt) } else { path.line(to: pt) }
        }
        path.close()
        color.setFill()
        path.fill()
    }

    private func drawCrystalSnowflake(ctx: CGContext, x: CGFloat, y: CGFloat, r: CGFloat, rot: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: x, y: y)
        ctx.rotate(by: rot)
        let p = NSBezierPath()
        for i in 0..<6 {
            let a = CGFloat(i) * (.pi / 3.0)
            let ca = cos(a), sa = sin(a)
            p.move(to: .zero)
            p.line(to: NSPoint(x: r * ca, y: r * sa))
            let bx = r * 0.62 * ca, by = r * 0.62 * sa
            for side: CGFloat in [-1, 1] {
                let ba = a + side * 0.9
                p.move(to: NSPoint(x: bx, y: by))
                p.line(to: NSPoint(x: bx + r * 0.32 * cos(ba), y: by + r * 0.32 * sin(ba)))
            }
        }
        NSColor(srgbRed: 0.93, green: 0.98, blue: 1.0, alpha: alpha).setStroke()
        p.lineWidth = 0.95
        p.lineCapStyle = .round
        p.stroke()
        ctx.restoreGState()
    }

    private func drawSnow(ctx: CGContext, front: Bool) {
        for f in snow {
            if f.front != front { continue }
            let y = 188 - (f.y + time * f.speed).truncatingRemainder(dividingBy: 196)
            let x = f.x + sin(time * 1.05 + f.phase) * f.driftAmp
            if y < 6 || y > 184 { continue }
            let fade = min(1.0, min((y - 6) / 16, (184 - y) / 16))
            if front && x > 49 && x < 130 && y > 78 && y < 133 { continue }
            let a = f.alpha * fade * 0.8
            if f.isCrystal {
                drawCrystalSnowflake(ctx: ctx, x: x, y: y, r: f.r, rot: time * f.spinSpeed + f.phase, alpha: a)
            } else {
                NSColor(srgbRed: 0.94, green: 0.98, blue: 1.0, alpha: a).setFill()
                NSBezierPath(ovalIn: NSRect(x: x - f.r, y: y - f.r, width: f.r * 2, height: f.r * 2)).fill()
            }
        }
    }
}
