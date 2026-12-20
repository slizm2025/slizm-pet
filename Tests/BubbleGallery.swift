import AppKit

@main
struct BubbleGallery {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try edgeGallery()
        let bubble = SantaBubbleView()
        func row(_ agent: Agent, _ phase: StudioPhase, _ count: Int = 1) -> StatusLine {
            StatusLine(name: agent.rawValue, state: phase.base, label: phase.title(.fortune), phase: phase, count: count)
        }
        for phase in StudioPhase.allCases {
            let symbol = row(.codex, phase).activity.symbol
            precondition(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, symbol)
        }
        for scale in [CGFloat(0.8), 1, 1.25, 1.5] {
            let width = max(250, round(scale*188)+18), height = round(188*scale)+113
            let image = NSImage(size: NSSize(width: width*3, height: height*2))
            image.lockFocus()
            NSGraphicsContext.current?.imageInterpolation = .high
            for dark in [false, true] {
                bubble.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let y = dark ? 0 : height
                NSColor(white: dark ? 0.13 : 0.935, alpha: 1).setFill()
                NSRect(x: 0, y: y, width: width*3, height: height).fill()
                let examples: [(String, [StatusLine])] = dark ? [
                    ("thinking", [row(.codex, .thinking)]),
                    ("reading", [row(.antigravity, .reading, 12)]),
                    ("reply", [row(.antigravity, .reply), row(.codex, .coding)])
                ] : [
                    ("idle", []), ("coding", [row(.codex, .coding)]),
                    ("waiting", [row(.codex, .waiting, 3), row(.antigravity, .running)])
                ]
                for (i, example) in examples.enumerated() {
                    let (pose, lines) = example
                    let pet = NSImage(contentsOfFile: "build/checks/Fortune-620-\(pose).png")!
                    let size = round(188*scale), midX = (CGFloat(i)+0.5)*width
                    pet.draw(in: NSRect(x: midX-size/2, y: y+7, width: size, height: size))
                    guard !lines.isEmpty else { continue }
                    bubble.update(lines)
                    bubble.setFrameSize(bubble.intrinsicContentSize)
                    NSGraphicsContext.saveGraphicsState()
                    let transform = NSAffineTransform()
                    transform.translateX(by: midX-bubble.bounds.midX, yBy: y+7+size-round(13*scale))
                    transform.concat()
                    bubble.effectiveAppearance.performAsCurrentDrawingAppearance { bubble.draw(bubble.bounds) }
                    NSGraphicsContext.restoreGraphicsState()
                }
            }
            image.unlockFocus()
            let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
            try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/bubbles-\(Int(scale*100)).png"))
        }
        print("PASS: all phase symbols, light and dark previews at four scales")
    }

    @MainActor static func edgeGallery() throws {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: 90), styleMask: .borderless, backing: .buffered, defer: false)
        let mini = SantaEdgePet()
        panel.contentView!.addSubview(mini)
        mini.isHidden = false
        let examples: [(PetSkin, Bool)] = PetSkin.allCases.flatMap { skin in
            skin.is3D ? [(skin, false), (skin, true)] : [(skin, false)]
        }
        let sheet = NSImage(size: NSSize(width: 90 * examples.count, height: 108))
        sheet.lockFocus()
        for (index, pair) in examples.enumerated() {
            mini.update(skin: pair.0, sleeping: pair.1)
            guard let image = mini.image, image.size.height > 300 else { fatalError("Missing \(mini.poseName)") }
            let rep = mini.bitmapImageRepForCachingDisplay(in: mini.bounds)!
            mini.cacheDisplay(in: mini.bounds, to: rep)
            var rows = Set<Int>()
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.65 {
                    precondition(x > 0 && x < rep.pixelsWide-1 && y > 0 && y < rep.pixelsHigh-1)
                    rows.insert(y)
                }
            }
            precondition(rows.count > rep.pixelsHigh*3/4, "Cropped pose: \(mini.poseName)")
            let x = CGFloat(index)*90
            NSColor(white: index < 2 ? 0.95 : 0.16, alpha: 1).setFill()
            NSRect(x: x, y: 0, width: 90, height: 108).fill()
            let rendered = NSImage(size: mini.bounds.size)
            rendered.addRepresentation(rep)
            rendered.draw(in: NSRect(x: x+45-mini.bounds.midX, y: 12, width: mini.bounds.width, height: mini.bounds.height), from: .zero, operation: .sourceOver, fraction: 1)
        }
        sheet.unlockFocus()
        let bitmap = NSBitmapImageRep(data: sheet.tiffRepresentation!)!
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "build/edge-pets.png"))
        print("PASS: \(examples.count) full-body edge poses, transparent margins and visible bounds")
    }
}
