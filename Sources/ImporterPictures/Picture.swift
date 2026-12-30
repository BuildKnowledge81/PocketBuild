import Foundation
import ImporterBase

/// A PDF, SVG or ordinary picture that can be drawn at any size. Only Apple's systems can draw them, so there are none elsewhere.
protocol Picture {
    /// The size in points.
    var width: Double { get }
    var height: Double { get }
    /// - Returns: a PNG that many times as large as the picture.
    func png(scale: Double) -> Data?
}

/// Makes pictures from files. Tests use one of their own.
package struct Pictures {
    /// Takes the contents of a file and what kind it is, such as "pdf".
    var open: (Data, String) -> Picture?
    /// Draws an app icon as a square PNG with sides of this many pixels.
    package var icon: (IconDrawing, Int) -> Data?
    /// The pixels of an ordinary picture.
    var pixels: (Data) -> Bitmap? = { _ in nil }
}

#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO

extension Pictures {
    package static let system = Pictures(open: { SystemPicture($0, type: $1) }, icon: { drawing, size in SystemPicture.png(of: drawing, size: size) },
                                 pixels: SystemPicture.pixels)
}

private struct SystemPicture: Picture {
    let width: Double, height: Double
    /// Draws at the picture's own size, with the origin in the bottom left corner.
    let draw: (CGContext) -> Void

    init?(_ data: Data, type: String) {
        let size: CGSize
        switch type {
        case "pdf":
            guard let provider = CGDataProvider(data: data as CFData), let page = CGPDFDocument(provider)?.page(at: 1) else { return nil }
            let box = page.getBoxRect(.cropBox).size, isSideways = page.rotationAngle % 180 != 0
            size = isSideways ? CGSize(width: box.height, height: box.width) : box
            draw = { context in
                context.concatenate(page.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
                context.clip(to: page.getBoxRect(.cropBox))
                context.drawPDFPage(page)
            }
        case "svg":
            guard let svg = CoreSVG.shared, let document = svg.create(data as CFData, nil)?.takeRetainedValue() else { return nil }
            size = svg.size(document)
            draw = { svg.draw($0, document) }
        default:
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
            size = CGSize(width: image.width, height: image.height)
            draw = { $0.draw(image, in: CGRect(origin: .zero, size: size)) }
        }
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        (width, height) = (Double(size.width), Double(size.height))
    }

    func png(scale: Double) -> Data? {
        // Some drawings are posters. Nothing on a phone needs more than this.
        let scale = min(scale, 4096 / max(width, height))
        let across = max(1, Int((width * scale).rounded())), down = max(1, Int((height * scale).rounded()))
        guard let context = Self.context(across, down) else { return nil }
        context.scaleBy(x: CGFloat(across) / CGFloat(width), y: CGFloat(down) / CGFloat(height))
        draw(context)
        return Self.png(context)
    }

    private static func context(_ width: Int, _ height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        return context
    }

    static func pixels(_ data: Data) -> Bitmap? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width <= 8192, image.height <= 8192, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let worked = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return worked ? Bitmap(width: image.width, height: image.height, pixels: pixels) : nil
    }

    private static func png(_ context: CGContext) -> Data? {
        let data = NSMutableData()
        guard let image = context.makeImage(), let file = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, nil)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    static func png(of drawing: IconDrawing, size: Int) -> Data? {
        guard let context = context(size, size) else { return nil }
        let side = CGFloat(IconDrawing.side)
        context.scaleBy(x: CGFloat(size) / side, y: CGFloat(size) / side)
        fill(CGRect(x: 0, y: 0, width: side, height: side), with: drawing.background, in: context)
        for layer in drawing.layers {
            guard let picture = SystemPicture(layer.data, type: layer.type) else { return nil }
            let width = CGFloat(picture.width * layer.scale), height = CGFloat(picture.height * layer.scale)
            let place = CGRect(x: side / 2 + CGFloat(layer.x) - width / 2, y: side / 2 - CGFloat(layer.y) - height / 2, width: width, height: height)
            context.saveGState()
            context.setAlpha(CGFloat(layer.opacity))
            context.setBlendMode(blendModes[layer.blend] ?? .normal)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setAlpha(1)
            context.setBlendMode(.normal)
            context.saveGState()
            context.translateBy(x: place.minX, y: place.minY)
            context.scaleBy(x: CGFloat(layer.scale), y: CGFloat(layer.scale))
            picture.draw(context)
            context.restoreGState()
            if let paint = layer.fill {
                // Only where the picture already is.
                context.setBlendMode(.sourceIn)
                fill(place, with: paint, in: context)
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }
        return png(context)
    }

    private static let blendModes: [String: CGBlendMode] = [
        "multiply": .multiply, "screen": .screen, "overlay": .overlay, "darken": .darken, "lighten": .lighten, "soft-light": .softLight,
        "hard-light": .hardLight, "color-dodge": .colorDodge, "color-burn": .colorBurn, "plus-lighter": .plusLighter, "plus-darker": .plusDarker,
    ]

    private static func fill(_ place: CGRect, with fill: IconDrawing.Fill, in context: CGContext) {
        func color(_ color: IconDrawing.Color) -> CGColor? {
            let space = CGColorSpace(name: color.isWide ? CGColorSpace.displayP3 : CGColorSpace.extendedSRGB)
            return space.flatMap { CGColor(colorSpace: $0, components: color.values.map { CGFloat($0) }) }
        }
        let colors = fill.colors.compactMap(color)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let first = colors.first else { return }
        context.saveGState()
        context.clip(to: place)
        if colors.count > 1, let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) {
            func point(_ p: (x: Double, y: Double)) -> CGPoint {
                CGPoint(x: place.minX + CGFloat(p.x) * place.width, y: place.maxY - CGFloat(p.y) * place.height)
            }
            context.drawLinearGradient(gradient, start: point(fill.start), end: point(fill.stop), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        } else {
            context.setFillColor(first)
            context.fill(place)
        }
        context.restoreGState()
    }
}

/// iOS draws SVG files with this, but doesn't let apps in the App Store use it.
private struct CoreSVG {
    typealias Create = @convention(c) (CFData, CFDictionary?) -> Unmanaged<CFTypeRef>?
    typealias Size = @convention(c) (CFTypeRef) -> CGSize
    typealias Draw = @convention(c) (CGContext, CFTypeRef) -> Void
    let create: Create, size: Size, draw: Draw

    static let shared: CoreSVG? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/CoreSVG.framework/CoreSVG", RTLD_NOW),
              let create = dlsym(library, "CGSVGDocumentCreateFromData"), let size = dlsym(library, "CGSVGDocumentGetCanvasSize"),
              let draw = dlsym(library, "CGContextDrawSVGDocument") else { return nil }
        return CoreSVG(create: unsafeBitCast(create, to: Create.self), size: unsafeBitCast(size, to: Size.self), draw: unsafeBitCast(draw, to: Draw.self))
    }()
}
#else
extension Pictures {
    package static let system = Pictures(open: { _, _ in nil }, icon: { _, _ in nil })
}
#endif
