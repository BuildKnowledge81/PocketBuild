import ProjectImporter
import SwiftUI
import UIKit

/// A small iPhone or Apple TV. Apple's symbols have empty space at their sides, which would keep them from lining up with the text below.
struct PlatformLogo: View {
    let platform: Platform
    @MainActor private static var made: [Platform: UIImage] = [:]

    var body: some View {
        if let image = Self.image(for: platform) {
            Image(uiImage: image).foregroundStyle(.secondary).accessibilityLabel(platform.name)
        }
    }

    @MainActor private static func image(for platform: Platform) -> UIImage? {
        if let image = made[platform] { return image }
        let image = trimmed(platform == .appleTV ? "appletv" : "iphone")
        made[platform] = image
        return image
    }

    private static func trimmed(_ name: String) -> UIImage? {
        guard let symbol = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(textStyle: .title3)) else { return nil }
        let format = UIGraphicsImageRendererFormat.preferred()
        format.preferredRange = .standard
        let drawn = UIGraphicsImageRenderer(size: symbol.size, format: format).image { _ in symbol.draw(in: CGRect(origin: .zero, size: symbol.size)) }
        guard let picture = drawn.cgImage, picture.width > 0,
              let context = CGContext(data: nil, width: picture.width, height: picture.height, bitsPerComponent: 8, bytesPerRow: picture.width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return symbol }
        context.draw(picture, in: CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        guard let data = context.data else { return symbol }
        let pixels = data.bindMemory(to: UInt8.self, capacity: picture.width * picture.height)
        let columns = (0..<picture.width).filter { x in (0..<picture.height).contains { pixels[$0 * picture.width + x] > 40 } }
        guard let first = columns.first, let last = columns.last,
              let part = picture.cropping(to: CGRect(x: first, y: 0, width: last - first + 1, height: picture.height)) else { return symbol }
        return UIImage(cgImage: part, scale: drawn.scale, orientation: .up).withRenderingMode(.alwaysTemplate)
    }
}
