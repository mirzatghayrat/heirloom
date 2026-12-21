import AppKit
import SwiftUI

/// Small drawings of the things the butler puts away, made once and then only moved about.
@MainActor
enum ButlerArt {
    /// A drawing at two sizes, so that it stays crisp close by and calm far away.
    struct Drawing {
        let small: Image
        let large: Image
    }

    /// Looks within a kind: photos differ from one another, so do films.
    private static let looks: [ThingKind: Int] = [.photo: 8, .video: 8, .film: 3]
    private static var made: [String: Drawing] = [:]

    static func key(_ kind: ThingKind, _ index: Int) -> String {
        kind.rawValue + String(index * 7 % (looks[kind] ?? 1))
    }

    static func drawing(_ kind: ThingKind, _ index: Int) -> Drawing {
        let key = key(kind, index)
        if let ready = made[key] { return ready }
        let look = index * 7 % (looks[kind] ?? 1)
        let drawing = Drawing(small: render(kind, look, scale: 2.5), large: render(kind, look, scale: 6))
        made[key] = drawing
        return drawing
    }

    private static var scenes: [Int: Image] = [:]

    /// One of the landscapes as a whole picture, up to its corners.
    static func scene(_ look: Int) -> Image {
        if let ready = scenes[look] { return ready }
        let scene = render(.photo, look, scale: 40, corner: 0)
        scenes[look] = scene
        return scene
    }

    private static func render(_ kind: ThingKind, _ look: Int, scale: CGFloat, corner: CGFloat = 4) -> Image {
        let size = kind.size
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Image(systemName: "doc") }
        // From the top left down, like everything else here.
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
        draw(kind, look, corner, in: context)
        guard let image = context.makeImage() else { return Image(systemName: "doc") }
        return Image(decorative: image, scale: scale)
    }

    private static var labels: [String: (image: Image, size: CGSize)] = [:]

    /// A file's name as a picture, in one line or two, so that it can float without its letters
    /// jumping from pixel to pixel.
    static func label(_ name: String, _ ink: OKColor) -> (image: Image, size: CGSize) {
        let color = NSColor(ink.color).usingColorSpace(.sRGB) ?? .white
        let key = "\(color.redComponent)|" + name
        if let ready = labels[key] { return ready }
        if labels.count > 300 { labels = [:] }
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium), width = 124.0, height = 15.0
        let text = NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: color])
        let setter = CTTypesetterCreateWithAttributedString(text)
        var lines = [CTTypesetterCreateLine(setter, CFRange(location: 0, length: 0))]
        if CTLineGetTypographicBounds(lines[0], nil, nil, nil) > width {
            let first = max(1, CTTypesetterSuggestLineBreak(setter, 0, width))
            let rest = CTTypesetterCreateLine(setter, CFRange(location: first, length: 0))
            let dots = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: [.font: font, .foregroundColor: color]))
            lines = [CTTypesetterCreateLine(setter, CFRange(location: 0, length: first)), CTLineCreateTruncatedLine(rest, width, .middle, dots) ?? rest]
        }
        let size = CGSize(width: width + 4, height: height * Double(lines.count)), scale = 3.0
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (Image(systemName: "doc"), .zero) }
        context.scaleBy(x: scale, y: scale)
        for (index, line) in lines.enumerated() {
            let wide = CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)
            context.textPosition = CGPoint(x: (size.width - wide) / 2, y: size.height - height * Double(index) - 11.5)
            CTLineDraw(line, context)
        }
        guard let image = context.makeImage() else { return (Image(systemName: "doc"), .zero) }
        labels[key] = (Image(decorative: image, scale: scale), size)
        return labels[key]!
    }

    // sky, far hills, near hills, sun
    private static let views: [[UInt32]] = [
        [0x9cc0d4, 0x5c8aa8, 0x2c4d6b, 0xf4e7cd], [0xdccbad, 0x8a979a, 0x3f5763, 0xfff6e2], [0x6d9cbb, 0x38648d, 0x1b3350, 0xdbe8ef],
        [0xc3d2d7, 0x779fa9, 0x47757f, 0xf8ecd6], [0x33506f, 0x233c5b, 0x13243a, 0xefe3c8], [0xb5ccd6, 0x95a591, 0x55695c, 0xfdf5e4],
        [0xe2d3bd, 0xb39c84, 0x6a5f57, 0xfffaf0], [0x86aebf, 0x4d7f86, 0x2a5157, 0xeee0c8],
    ]

    private static func draw(_ kind: ThingKind, _ look: Int, _ corner: CGFloat, in c: CGContext) {
        func fill(_ hex: UInt32, _ alpha: CGFloat = 1, _ path: (CGMutablePath) -> Void) {
            let p = CGMutablePath()
            path(p)
            c.addPath(p)
            c.setFillColor(CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                                   blue: CGFloat(hex & 255) / 255, alpha: alpha))
            c.fillPath()
        }
        func box(_ hex: UInt32, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ alpha: CGFloat = 1) {
            fill(hex, alpha) { $0.addRoundedRect(in: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r) }
        }
        func shape(_ hex: UInt32, _ points: [(CGFloat, CGFloat)], _ alpha: CGFloat = 1) {
            fill(hex, alpha) { $0.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) }); $0.closeSubpath() }
        }
        let i = CGFloat(look)
        switch kind {
        case .photo, .video:
            let k = views[look % views.count]
            c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 34, height: 26), cornerWidth: corner, cornerHeight: corner, transform: nil))
            c.clip()
            box(k[0], 0, 0, 34, 26, 0)
            fill(k[3]) { $0.addEllipse(in: CGRect(x: 8 + (i * 5).truncatingRemainder(dividingBy: 19) - 2.2, y: 4.8, width: 4.4, height: 4.4)) }
            if look % 2 == 1 {
                shape(k[1], [(0, 16), (9, 9 + CGFloat(look % 3)), (17, 16), (25, 8), (34, 15), (34, 26), (0, 26)])
            } else {
                fill(k[1]) { p in
                    p.move(to: CGPoint(x: 0, y: 15)); p.addQuadCurve(to: CGPoint(x: 34, y: 15), control: CGPoint(x: 12, y: 10))
                    p.addLine(to: CGPoint(x: 34, y: 26)); p.addLine(to: CGPoint(x: 0, y: 26))
                }
            }
            fill(k[2]) { p in
                p.move(to: CGPoint(x: 0, y: 20)); p.addQuadCurve(to: CGPoint(x: 34, y: 21), control: CGPoint(x: 14, y: 16 + CGFloat(look % 4)))
                p.addLine(to: CGPoint(x: 34, y: 26)); p.addLine(to: CGPoint(x: 0, y: 26))
            }
            if kind == .video { shape(0xffffff, [(14, 8.5), (22, 13), (14, 17.5)], 0.9) }
        case .film:
            box([0xd9c19a, 0x8fb1c4, 0xa8bcae][look % 3], 0, 0, 18, 26, 3)
            let r = 4.4 - i * 0.6
            fill(0x16273a, 0.75) { $0.addEllipse(in: CGRect(x: 9 - r, y: 10 - r, width: r * 2, height: r * 2)) }
            box(0x16273a, 4, 19, 10, 1.6, 0.8, 0.75)
        case .episode:
            box(0xa9c6cd, 0, 2, 34, 21, 3.5)
            shape(0x2a4f5b, [(14.4, 8), (21.4, 12.5), (14.4, 17)])
        case .document:
            fill(0xeaf1f6) { p in
                p.move(to: CGPoint(x: 3, y: 0)); p.addLine(to: CGPoint(x: 16, y: 0)); p.addLine(to: CGPoint(x: 24, y: 8))
                p.addLine(to: CGPoint(x: 24, y: 28)); p.addQuadCurve(to: CGPoint(x: 21, y: 31), control: CGPoint(x: 24, y: 31))
                p.addLine(to: CGPoint(x: 3, y: 31)); p.addQuadCurve(to: CGPoint(x: 0, y: 28), control: CGPoint(x: 0, y: 31))
                p.addLine(to: CGPoint(x: 0, y: 3)); p.addQuadCurve(to: CGPoint(x: 3, y: 0), control: .zero)
            }
            fill(0xb4c8d8) { p in
                p.move(to: CGPoint(x: 16, y: 0)); p.addLine(to: CGPoint(x: 24, y: 8)); p.addLine(to: CGPoint(x: 18, y: 8))
                p.addQuadCurve(to: CGPoint(x: 16, y: 6), control: CGPoint(x: 16, y: 8))
            }
            for (y, w) in [(13.0, 15.0), (17.5, 15), (22, 9)] { box(0x8ba6ba, 4.5, y, w, 1.4, 0.7) }
        case .card:
            box(0xeaf1f6, 0, 0, 44, 29, 4.5)
            fill(0x8ba6ba) { $0.addEllipse(in: CGRect(x: 8, y: 7, width: 8, height: 8)) }
            fill(0x8ba6ba) { $0.addArc(center: CGPoint(x: 12, y: 23), radius: 7, startAngle: .pi, endAngle: 0, clockwise: false) }
            for (y, w) in [(8.0, 15.0), (13.5, 15), (19, 9)] { box(0x8ba6ba, 23, y, w, 1.6, 0.8) }
        case .installer:
            box(0x8fabc4, 1, 8, 26, 19, 3)
            box(0xb4cadc, 0, 2, 28, 8, 2.5)
            box(0x31506f, 10, 13.5, 8, 2.4, 1.2)
        case .folder:
            box(0x7396b4, 0, 1, 22, 15, 4.5)
            box(0x7396b4, 0, 5.5, 48, 33.5, 5)
            box(0xa9c2d6, 0, 10.5, 48, 28.5, 5)
        }
    }
}
