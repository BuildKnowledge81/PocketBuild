import SwiftUI
import UIKit

enum Checks {
    @MainActor static var all: [(name: String, passed: Bool)] {
        [
            ("PDF images are the right size and way up", pdf()),
            ("SVG images are drawn", UIImage(named: "Drop").map { $0.size == CGSize(width: 24, height: 32) && color(of: $0, x: 0.5, y: 0.6)[3] > 200 } ?? false),
            ("Custom symbols are drawn", UIImage(named: "pocket").map { color(of: $0, x: 0.5, y: 0.75)[3] > 200 && color(of: $0, x: 0.5, y: 0.45)[3] < 50 } ?? false),
            ("Images take on a color", UIImage(named: "Drop")?.renderingMode == .alwaysTemplate),
            ("Images are found by their Swift names", swiftNames()),
            ("Dark mode has its own image", dark()),
            ("The app has its icons", icons()),
            ("Buttons have the app's own color", accent(.light, [0.6, 0.2, 0.8]) && accent(.dark, [1, 0.6, 0.8])),
        ]
    }

    private static func image(_ style: UIUserInterfaceStyle) -> UIImage? {
        guard let flag = UIImage(named: "Flag") else { return nil }
        let traits = UITraitCollection(traitsFrom: [UITraitCollection(userInterfaceStyle: style), UITraitCollection(displayScale: flag.scale)])
        return flag.imageAsset?.image(with: traits) ?? flag
    }

    private static func pdf() -> Bool {
        guard let flag = image(.light), flag.size == CGSize(width: 40, height: 20) else { return false }
        let left = color(of: flag, x: 0.25, y: 0.5), top = color(of: flag, x: 0.75, y: 0.25), bottom = color(of: flag, x: 0.75, y: 0.75)
        return left[0] > 200 && left[2] < 50 && top[1] > 200 && top[0] < 50 && bottom[3] < 50
    }

    @MainActor private static func swiftNames() -> Bool {
        let drop = ImageRenderer(content: Image(.drop)).uiImage
        return drop?.size == CGSize(width: 24, height: 32)
    }

    private static func dark() -> Bool {
        guard let flag = image(.dark) else { return false }
        let left = color(of: flag, x: 0.25, y: 0.5)
        return left[2] > 200 && left[0] < 50
    }

    private static func accent(_ style: UIUserInterfaceStyle, _ expected: [CGFloat]) -> Bool {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        UIColor(Color.accentColor).resolvedColor(with: UITraitCollection(userInterfaceStyle: style)).getRed(&red, green: &green, blue: &blue, alpha: nil)
        return zip([red, green, blue], expected).allSatisfy { abs($0 - $1) < 0.02 }
    }

    private static func icons() -> Bool {
        let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any]
        return icons?["CFBundlePrimaryIcon"] != nil && (icons?["CFBundleAlternateIcons"] as? [String: Any])?["Night"] != nil
            && UIImage(named: "AppIcon60x60") != nil
    }

    /// Red, green, blue and alpha of one place in an image, from 0 to 255.
    private static func color(of image: UIImage, x: CGFloat, y: CGFloat) -> [UInt8] {
        guard let image = image.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [0, 0, 0, 0] }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        context.draw(image, in: CGRect(x: -(x * width).rounded(.down), y: (y * height).rounded(.down) + 1 - height, width: width, height: height))
        return context.data.map { data in (0..<4).map { data.load(fromByteOffset: $0, as: UInt8.self) } } ?? [0, 0, 0, 0]
    }
}
