import AppKit

/// The edge control uses full poses, independent of the cropped menu bar portraits.
final class SantaEdgePet: NSButton {
    var contextMenu: (() -> NSMenu)?
    private(set) var poseName = ""
    private var poses: [String: NSImage] = [:]

    init() {
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        focusRingType = .none
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    static func artwork(_ name: String) -> NSImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Edge")
            ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Resources/Edge/\(name).png")
        return NSImage(contentsOf: url)
    }

    private func pose(_ name: String) -> NSImage? {
        if let cached = poses[name] { return cached }
        guard let bitmap = Self.artwork(name), bitmap.isValid else { return nil }
        poses[name] = bitmap
        return bitmap
    }

    func menuIcon(for skin: PetSkin) -> NSImage? {
        guard let source = pose("\(skin.rawValue)-idle"), source.size.height > 0 else { return nil }
        let size = NSSize(width: 24, height: 24)
        let scale = min(size.width / source.size.width, size.height / source.size.height)
        let width = source.size.width * scale, height = source.size.height * scale
        return NSImage(size: size, flipped: false) { bounds in
            let rect = NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                        respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
            return true
        }
    }

    func update(skin: PetSkin, sleeping: Bool) {
        let idle = "\(skin.rawValue)-idle"
        let name = sleeping ? "\(skin.rawValue)-sleep" : idle
        guard name != poseName else { return }
        poseName = name
        image = pose(name) ?? pose(idle) ?? NSImage(systemSymbolName: "gift", accessibilityDescription: nil)
        setFrameSize(NSSize(width: skin == .studio ? 72 : 62, height: 84))
        toolTip = "展开\(skin.accessibilityName)"
        setAccessibilityLabel(toolTip)
        needsDisplay = true
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func menu(for event: NSEvent) -> NSMenu? { contextMenu?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, image.size.height > 0, image.size.width > 0 else { return }
        // Anchor both poses at the same baseline, leaving room for the soft contact shadow.
        let height: CGFloat = poseName == "fortune-sleep" ? 67 : 72
        let scale = min((bounds.width-10) / image.size.width, height / image.size.height) * (isHighlighted ? 0.96 : 1)
        let w = image.size.width * scale, h = image.size.height * scale
        let frame = NSRect(x: bounds.midX - w/2, y: isFlipped ? bounds.maxY-6-h : 6, width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .high
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 3
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.set()
        image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }
}
