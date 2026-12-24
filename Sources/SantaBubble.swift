import AppKit

// Resolve identity from the installed apps, without bundling third-party artwork.
@MainActor
enum AgentArtwork {
    private static var images: [Agent: NSImage] = [:]

    private static func installedIcon(for agent: Agent) -> NSImage? {
        let workspace = NSWorkspace.shared
        let url = agent.runningApp?.bundleURL ?? workspace.urlForApplication(withBundleIdentifier: agent.bundleID)
        if agent == .codex, let url,
           let cloud = NSImage(contentsOf: url.appendingPathComponent("Contents/Resources/icon-codex-light.png")) {
            return cloud
        }
        if let url { return workspace.icon(forFile: url.path) }
        return nil
    }

    private static func drawPrompt(in rect: NSRect, stroke: CGFloat, accent: NSColor) {
        let prompt = NSBezierPath()
        prompt.lineWidth = stroke
        prompt.lineCapStyle = .round
        prompt.lineJoinStyle = .round
        prompt.move(to: NSPoint(x: rect.minX + rect.width * 0.21, y: rect.minY + rect.height * 0.72))
        prompt.line(to: NSPoint(x: rect.minX + rect.width * 0.45, y: rect.midY))
        prompt.line(to: NSPoint(x: rect.minX + rect.width * 0.21, y: rect.minY + rect.height * 0.28))
        NSColor.white.withAlphaComponent(0.96).setStroke()
        prompt.stroke()

        let bar = NSBezierPath()
        bar.lineWidth = stroke
        bar.lineCapStyle = .round
        bar.move(to: NSPoint(x: rect.minX + rect.width * 0.55, y: rect.minY + rect.height * 0.29))
        bar.line(to: NSPoint(x: rect.minX + rect.width * 0.80, y: rect.minY + rect.height * 0.29))
        accent.setStroke()
        bar.stroke()
    }

    private static func cliIcon(for agent: Agent) -> NSImage {
        let parent: Agent = agent == .codexCLI ? .codex : .antigravity
        let base = installedIcon(for: parent)
        let accent = agent == .agyCLI ? NSColor(rgb: 0x67E8F9) : NSColor(rgb: 0xA5B4FC)
        let image = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { bounds in
            let w = bounds.width, h = bounds.height
            NSGraphicsContext.current?.imageInterpolation = .high
            if let base {
                base.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1)
                let badge = NSRect(x: w * 0.48, y: h * 0.05, width: w * 0.46, height: h * 0.39)
                let radius = w * 0.11
                let path = NSBezierPath(roundedRect: badge, xRadius: radius, yRadius: radius)
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowBlurRadius = w * 0.05
                shadow.shadowOffset = NSSize(width: 0, height: -w * 0.018)
                shadow.shadowColor = NSColor.black.withAlphaComponent(0.26)
                shadow.set()
                NSColor.white.withAlphaComponent(0.96).setFill()
                NSBezierPath(roundedRect: badge.insetBy(dx: -w * 0.028, dy: -w * 0.028),
                             xRadius: radius + w * 0.028, yRadius: radius + w * 0.028).fill()
                NSGraphicsContext.restoreGraphicsState()
                NSGradient(starting: NSColor(rgb: 0x2F3542), ending: NSColor(rgb: 0x151821))?.draw(in: path, angle: -90)
                NSColor.white.withAlphaComponent(0.14).setStroke()
                path.lineWidth = max(0.5, w * 0.014)
                path.stroke()
                drawPrompt(in: badge, stroke: max(1.05, w * 0.050), accent: accent)
            } else {
                let tile = bounds.insetBy(dx: w * 0.08, dy: h * 0.08)
                let path = NSBezierPath(roundedRect: tile, xRadius: w * 0.21, yRadius: h * 0.21)
                NSGradient(starting: NSColor(rgb: 0x2D3340), ending: NSColor(rgb: 0x14171F))?.draw(in: path, angle: -90)
                NSColor.white.withAlphaComponent(0.16).setStroke()
                path.lineWidth = max(0.6, w * 0.02)
                path.stroke()
                drawPrompt(in: tile.insetBy(dx: w * 0.08, dy: h * 0.11), stroke: max(1.6, w * 0.075), accent: accent)
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    static func icon(_ agent: Agent) -> NSImage {
        if let cached = images[agent] { return cached }
        if agent.isCLI {
            let image = cliIcon(for: agent)
            images[agent] = image
            return image
        }
        if let image = installedIcon(for: agent) {
            images[agent] = image
            return image
        }
        let fallback = agent == .codex ? "terminal" : "triangle"
        return NSImage(systemSymbolName: fallback, accessibilityDescription: agent.rawValue) ?? NSImage()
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
        let compact = lines.count == 1 && lines.first?.agent != .antigravity && lines.first?.agent?.isCLI != true && lines.first?.count == 1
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
        for (i,line) in lines.enumerated() where line.count > 1 || line.agent?.isCLI == true || line.agent?.runningApp != nil {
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
            let rect = row(i);
            let prevAttention = i > 0 && lines[i - 1].attention;
            if i > 0 && !line.attention && !prevAttention {
                ink.withAlphaComponent(0.12).setFill()
                NSRect(x: body.minX+39, y: rect.maxY, width: body.width-52, height: 0.5).fill()
            }
            let hovered = hover != nil && hover == line.agent && (line.count > 1 || hover!.isCLI || hover!.runningApp != nil)
            if line.attention {
                let fill = NSColor(rgb: dark ? 0xFFCB79 : 0xEA9A1C)
                let alpha: CGFloat = hovered
                    ? (pressedLine == nil ? (dark ? 0.20 : 0.24) : (dark ? 0.26 : 0.31))
                    : (dark ? 0.13 : 0.16)
                fill.withAlphaComponent(alpha).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 1.5), xRadius: 14, yRadius: 14).fill()
            } else if hovered {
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
            let cfg = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular).applying(.init(paletteColors: [ink]))
            if let symbol = NSImage(systemSymbolName: "play.circle", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
                symbol.draw(at: NSPoint(x: icon.midX - symbol.size.width / 2, y: icon.midY - symbol.size.height / 2),
                            from: .zero, operation: .sourceOver, fraction: 1)
            }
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
