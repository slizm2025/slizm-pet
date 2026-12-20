import AppKit

// Resolve identity from the installed apps, without bundling third-party artwork.
@MainActor
enum AgentArtwork {
    private static var images: [Agent: NSImage] = [:]

    static func icon(_ agent: Agent) -> NSImage {
        if let cached = images[agent] { return cached }
        let workspace = NSWorkspace.shared
        let url = agent.runningApp?.bundleURL ?? workspace.urlForApplication(withBundleIdentifier: agent.bundleID)
        let image: NSImage
        if agent == .codex, let url,
           let cloud = NSImage(contentsOf: url.appendingPathComponent("Contents/Resources/icon-codex-light.png")) {
            image = cloud
        } else if let url {
            image = workspace.icon(forFile: url.path)
        } else {
            let fallback = agent == .codex ? "terminal" : "triangle"
            return NSImage(systemSymbolName: fallback, accessibilityDescription: agent.rawValue) ?? NSImage()
        }
        images[agent] = image
        return image
    }

    static func menuIcon(_ agent: Agent) -> NSImage {
        let image = icon(agent).copy() as! NSImage
        image.size = NSSize(width: 20, height: 20)
        return image
    }
}

private extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                  blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

extension StatusLine {
    func statusColor(dark: Bool) -> NSColor {
        switch phase {
        case .waiting, .reply: return NSColor(rgb: dark ? 0xFFCB79 : 0x9C5105)
        case .celebrate: return NSColor(rgb: dark ? 0x82E0B4 : 0x157052)
        case .oops: return NSColor(rgb: dark ? 0xFF9F9E : 0xB32E41)
        case .paused, .sleep, .idle: return NSColor(rgb: dark ? 0xC4C6CE : 0x62656D)
        default: return NSColor(rgb: dark ? 0xA2DDDC : 0x22696D)
        }
    }
}

final class SantaBubbleView: NSView {
    private(set) var lines: [StatusLine] = []
    var tailX: CGFloat? { didSet { if oldValue != tailX { needsDisplay = true } } }
    var onSelect: ((StatusLine) -> Void)?
    private var pressedLine: StatusLine?
    private var tracking: NSTrackingArea?
    private var hover: Agent? { didSet { if oldValue != hover { needsDisplay = true } } }
    private let rowHeight: CGFloat = 34
    private let font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)

    override var intrinsicContentSize: NSSize {
        let compact = lines.count == 1 && lines.first?.agent != .antigravity && lines.first?.count == 1
        return NSSize(width: compact ? 184 : 230, height: rowHeight * CGFloat(max(1, lines.count)) + 28)
    }

    private var body: NSRect { NSRect(x: 9, y: 14, width: bounds.width - 18, height: bounds.height - 22) }

    private func row(_ index: Int) -> NSRect {
        NSRect(x: body.minX + 3, y: body.maxY - 3 - CGFloat(index+1)*rowHeight,
               width: body.width - 6, height: rowHeight)
    }

    func agent(at point: NSPoint) -> Agent? {
        lines.indices.first { row($0).contains(point) }.flatMap { lines[$0].agent }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseMoved(with event: NSEvent) { hover = agent(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { hover = nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let agent = agent(at: convert(event.locationInWindow, from: nil))
        pressedLine = lines.first { $0.agent == agent && agent != nil }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedLine = nil; needsDisplay = true }
        guard let pressedLine, pressedLine.agent == agent(at: convert(event.locationInWindow, from: nil)),
              lines.contains(where: { $0.target == pressedLine.target && $0.count == pressedLine.count }) else { return }
        onSelect?(pressedLine)
    }

    override func resetCursorRects() {
        for (i,line) in lines.enumerated() where line.count > 1 || line.agent?.runningApp != nil {
            addCursorRect(row(i), cursor: .pointingHand)
        }
    }

    func update(_ lines: [StatusLine]) {
        guard self.lines != lines else { return }
        self.lines = lines
        if lines.isEmpty { pressedLine = nil; hover = nil }
        window?.invalidateCursorRects(for: self)
        setAccessibilityLabel(lines.map { "\($0.caption) · \($0.activity.title)" }.joined(separator: "，"))
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // A continuous contour avoids a seam where the small curved tail meets the rim.
    private func contour() -> NSBezierPath {
        let b = body, r: CGFloat = lines.count == 1 ? 19 : 17
        let x = min(b.maxX-r-10, max(b.minX+r+10, tailX ?? b.midX)), y = b.minY
        let path = NSBezierPath()
        path.move(to: NSPoint(x: x-10, y: y))
        path.curve(to: NSPoint(x: x, y: y-6), controlPoint1: NSPoint(x: x-4, y: y), controlPoint2: NSPoint(x: x-3, y: y-6))
        path.curve(to: NSPoint(x: x+10, y: y), controlPoint1: NSPoint(x: x+3, y: y-6), controlPoint2: NSPoint(x: x+4, y: y))
        for (cx, cy, angle) in [(b.maxX-r, y+r, -90), (b.maxX-r, b.maxY-r, 0),
                                (b.minX+r, b.maxY-r, 90), (b.minX+r, y+r, 180)] {
            path.appendArc(withCenter: NSPoint(x: cx, y: cy), radius: r, startAngle: CGFloat(angle), endAngle: CGFloat(angle+90))
        }
        path.close()
        return path
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !lines.isEmpty else { return }
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let ink = NSColor(rgb: dark ? 0xF6F6F7 : 0x20232D)
        let path = contour()
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 7
        shadow.shadowOffset = NSSize(width: 0, height: -2)
        shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.32 : 0.18)
        shadow.set()
        NSColor(rgb: dark ? 0x26272D : 0xFCFCFE).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor.white.withAlphaComponent(dark ? 0.055 : 0.75),
                   ending: NSColor.white.withAlphaComponent(0))?.draw(in: path, angle: -90)
        ink.withAlphaComponent(dark ? 0.20 : 0.13).setStroke()
        path.lineWidth = 0.65
        path.stroke()
        NSGraphicsContext.current?.imageInterpolation = .high
        for (i, line) in lines.enumerated() {
            let rect = row(i)
            if i > 0 {
                ink.withAlphaComponent(0.12).setFill()
                NSRect(x: body.minX+39, y: rect.maxY, width: body.width-52, height: 0.5).fill()
            }
            if let hover, hover == line.agent && (line.count > 1 || hover.runningApp != nil) {
                ink.withAlphaComponent(pressedLine == nil ? 0.06 : 0.11).setFill()
                NSBezierPath(roundedRect: rect, xRadius: 15, yRadius: 15).fill()
            }
            drawLine(line, in: rect, ink: ink, dark: dark)
        }
    }

    private func drawLine(_ line: StatusLine, in rect: NSRect, ink: NSColor, dark: Bool) {
        let tint = line.statusColor(dark: dark)
        let icon = NSRect(x: rect.minX+4, y: rect.midY-14, width: 28, height: 28)
        if let agent = line.agent {
            AgentArtwork.icon(agent).draw(in: icon)
        } else {
            NSImage(systemSymbolName: "play.circle", accessibilityDescription: nil)?.draw(in: icon.insetBy(dx: 5, dy: 5))
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let title = line.activity.title as NSString
        let secondary: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11.5, weight: line.attention ? .semibold : .medium), .foregroundColor: tint]
        let size = title.size(withAttributes: secondary)
        let x = rect.maxX - 10 - ceil(size.width)
        title.draw(at: NSPoint(x: x, y: floor(rect.midY - size.height/2)), withAttributes: secondary)
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium).applying(.init(paletteColors: [tint]))
        if let glyph = NSImage(systemSymbolName: line.activity.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
            glyph.draw(at: NSPoint(x: x-12-glyph.size.width/2, y: rect.midY-glyph.size.height/2), from: .zero, operation: .sourceOver, fraction: 1)
        }
        let name = NSMutableAttributedString(string: line.name, attributes: [.font: font, .foregroundColor: ink])
        if line.count > 1 {
            let count = line.count > 99 ? "99+" : "×\(line.count)"
            name.append(NSAttributedString(string: " \(count)", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium), .foregroundColor: ink.withAlphaComponent(0.72)]))
        }
        name.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: name.length))
        let h = ceil(name.size().height)
        name.draw(in: NSRect(x: icon.maxX+4, y: floor(rect.midY-h/2), width: x-28-icon.maxX, height: h+1))
    }
}
