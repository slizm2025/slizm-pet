import AppKit

// The layer PNGs share the original 512px artboard. Use one transform for
// each joint, its artwork and all attached props and particle emitters.
struct SantaRig {
    static let art = CGRect(x: 12, y: 10, width: 166, height: 166)

    static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: art.minX + x * art.width / 512, y: art.maxY - y * art.height / 512)
    }

    var lift: CGFloat = 0
    var seated: CGFloat = 1
    var weightShift: CGFloat = 0
    var lean: CGFloat = 0
    var stretch: CGFloat = 1
    var breath: CGFloat = 0
    var tilt: CGFloat = 0
    var nod: CGFloat = 0
    var look = CGPoint.zero
    var lid: CGFloat = 0
    var hat: CGFloat = 0
    var left: CGFloat = 0
    var right: CGFloat = 0
    var stride: CGFloat = 0
    var sip: CGFloat = 0
    var cup: CGFloat = 1
    var chin: CGFloat = 0
    var glasses: CGFloat = 0

    private var root: CGAffineTransform {
        let p = Self.point(235, 486)
        return CGAffineTransform(translationX: p.x, y: p.y + lift)
            .scaledBy(x: 1 / sqrt(stretch), y: stretch)
            .translatedBy(x: -p.x, y: -p.y)
    }

    private var chest: CGAffineTransform {
        let p = Self.point(235, 417)
        return root.translatedBy(x: p.x + weightShift, y: p.y - 19 * seated).rotated(by: lean)
            .scaledBy(x: 1 + breath * 0.012, y: 1 + breath * 0.025)
            .translatedBy(x: -p.x, y: -p.y)
    }

    var head: CGAffineTransform {
        let p = Self.point(235, 289)
        return chest.translatedBy(x: p.x + look.x * 1.3, y: p.y + nod)
            .rotated(by: tilt).scaledBy(x: 1, y: 1 / (1 + breath * 0.025))
            .translatedBy(x: -p.x, y: -p.y)
    }

    private func sleeve(leftSide: Bool) -> CGAffineTransform {
        let p = Self.point(301, 312)
        let shoulder = Self.point(leftSide ? 170 : 301, 312)
        return chest.translatedBy(x: shoulder.x, y: shoulder.y)
            .scaledBy(x: leftSide ? -1 : 1, y: 1).rotated(by: leftSide ? left : right)
            .translatedBy(x: -p.x, y: -p.y)
    }

    private var mug: CGAffineTransform {
        let p = Self.point(161, 312)
        return chest.translatedBy(x: p.x + 15 * sip, y: p.y + 15 * sip)
            .rotated(by: -0.18 * sip).translatedBy(x: -p.x, y: -p.y)
    }

    var grip: CGPoint { Self.point(351, 378).applying(sleeve(leftSide: false)) }
    var steam: CGPoint { Self.point(161, 303).applying(mug) }
    var page: CGPoint { Self.point(229, 351).applying(chest) }

    func draw(in ctx: CGContext, sprites: SantaSprites, spectacles: () -> Void) {
        func paint(_ part: SantaSprites.Part, _ transform: CGAffineTransform, opacity: CGFloat = 1) {
            guard opacity > 0.001, let sprite = sprites.layers[part] else { return }
            ctx.saveGState()
            ctx.concatenate(transform)
            ctx.setAlpha(min(1, opacity))
            ctx.draw(sprite.image, in: sprite.frame)
            ctx.restoreGState()
        }

        // The boots swing out in front of the hem when sitting down.
        func boots(inFront: Bool) {
            if inFront && seated < 0.001 { return }
            for sign: CGFloat in [-1, 1] {
                let step = max(0, stride * sign)
                let p = Self.point(sign < 0 ? 203 : 270, 430)
                let foot = root.translatedBy(x: p.x + sign * (step * 3 - 2 * seated), y: p.y + 8 * step - 8 * seated)
                    .rotated(by: sign * (step * 0.36 + seated * 1.03))
                    .scaledBy(x: 1 + 0.14 * seated, y: 1 + 0.1 * seated)
                    .translatedBy(x: -p.x, y: -p.y)
                // Round the exposed knee where the original art ends under the coat.
                ctx.saveGState()
                ctx.concatenate(foot)
                let knee = Self.point(sign < 0 ? 208 : 272, 441)
                ctx.move(to: CGPoint(x: knee.x - 15, y: knee.y - 23))
                ctx.addLine(to: CGPoint(x: knee.x - 15, y: knee.y - 1))
                ctx.addArc(center: CGPoint(x: knee.x, y: knee.y - 1), radius: 10,
                           startAngle: .pi, endAngle: 0, clockwise: true)
                ctx.addLine(to: CGPoint(x: knee.x + 15, y: knee.y - 1))
                ctx.addLine(to: CGPoint(x: knee.x + 15, y: knee.y - 23))
                ctx.closePath()
                ctx.clip()
                paint(sign < 0 ? .bootL : .bootR, .identity, opacity: inFront ? seated : 1)
                ctx.restoreGState()
            }
        }
        boots(inFront: false)
        paint(.mitten, sleeve(leftSide: true), opacity: 1 - cup - chin)
        paint(.mitten, sleeve(leftSide: false))
        paint(.coat, chest)
        boots(inFront: true)

        let hinge = Self.point(305, 110)
        paint(.tail, head.translatedBy(x: hinge.x, y: hinge.y).rotated(by: hat)
            .translatedBy(x: -hinge.x, y: -hinge.y))
        paint(.face, head)
        for part in [SantaSprites.Part.eyeL, .eyeR] {
            let p = part == .eyeL ? Self.point(193, 208) : Self.point(258, 211)
            let eye = head.translatedBy(x: p.x + look.x * 0.95, y: p.y + look.y * 0.68 - lid * 0.8)
                .scaledBy(x: 1, y: max(0.03, 1 - lid)).translatedBy(x: -p.x, y: -p.y)
            paint(part, eye, opacity: min(1, (1 - lid) * 3))
            if lid > 0.5 {
                ctx.saveGState()
                ctx.concatenate(head)
                ctx.setAlpha((lid - 0.5) * 2)
                ctx.setStrokeColor(NSColor(srgbRed: 0.30, green: 0.14, blue: 0.10, alpha: 1).cgColor)
                ctx.setLineWidth(1.35)
                ctx.setLineCap(.round)
                ctx.move(to: CGPoint(x: p.x - 3.7, y: p.y))
                ctx.addQuadCurve(to: CGPoint(x: p.x + 3.7, y: p.y), control: CGPoint(x: p.x, y: p.y - 2.7))
                ctx.strokePath()
                ctx.restoreGState()
            }
        }
        if glasses > 0.001 {
            ctx.saveGState()
            ctx.concatenate(head)
            ctx.translateBy(x: 0, y: 4 * (1 - glasses))
            ctx.setAlpha(glasses)
            spectacles()
            ctx.restoreGState()
        }
        paint(.chin, chest.translatedBy(x: -tilt * 6, y: nod * 0.65 - (1 - chin) * 5), opacity: chin)
        paint(.cocoa, mug, opacity: cup)
    }
}

struct SantaSprites {
    enum Part: String, CaseIterable { case bootL, bootR, coat, mitten, cocoa, chin, face, tail, eyeL, eyeR }
    let layers: [Part: (image: CGImage, frame: CGRect)]

    init() {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Resources/Sprites")
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Sprites")
        var result: [Part: (CGImage, CGRect)] = [:]
        for part in Part.allCases {
            let name = part.rawValue + ".png"
            let url = [bundled, source].compactMap { $0?.appendingPathComponent(name) }
                .first { FileManager.default.fileExists(atPath: $0.path) }
            guard let url, let file = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateImageAtIndex(file, 0, nil) else { continue }
            // Crop once, keeping each joint's coordinates in the original canvas.
            let bounds: CGRect
            switch part {
            case .bootL, .bootR: bounds = CGRect(x: 150, y: 408, width: 170, height: 98)
            case .coat: bounds = CGRect(x: 130, y: 242, width: 214, height: 198)
            case .mitten: bounds = CGRect(x: 275, y: 275, width: 120, height: 135)
            case .chin, .cocoa: bounds = CGRect(x: 92, y: 252, width: 120, height: 130)
            case .face: bounds = CGRect(x: 135, y: 50, width: 220, height: 265)
            case .tail: bounds = CGRect(x: 280, y: 50, width: 140, height: 185)
            case .eyeL, .eyeR: bounds = CGRect(x: 170, y: 188, width: 115, height: 45)
            }
            guard let crop = image.cropping(to: bounds) else { continue }
            let k = SantaRig.art.width / 512
            let origin = SantaRig.point(bounds.minX, bounds.maxY)
            result[part] = (crop, CGRect(origin: origin, size: CGSize(width: bounds.width * k, height: bounds.height * k)))
        }
        layers = result
    }
}
