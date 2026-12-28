// Compiled into apps that have images in an asset catalog.
// SwiftUI only looks for named images in Apple's compiled catalogs, but PocketBuild saves them as ordinary files, which UIKit can find.
// These are chosen over SwiftUI's own because they're declared inside the app.
import SwiftUI
import UIKit

private func pocketBuildImage(_ name: String, _ bundle: Bundle?) -> UIImage {
    if let image = UIImage(named: name, in: bundle, compatibleWith: nil) { return image }
    print("PocketBuild: there's no image named \(name)")
    return UIImage()
}

extension Image {
    init(_ name: String, bundle: Bundle? = nil) { self.init(uiImage: pocketBuildImage(name, bundle)) }
    init(decorative name: String, bundle: Bundle? = nil) { self.init(uiImage: pocketBuildImage(name, bundle)) }

    @available(iOS 17.0, *)
    init(_ resource: ImageResource) {
        // Its name is private.
        let name = Mirror(reflecting: resource).children.lazy.compactMap { $0.value as? String }.first ?? ""
        self.init(uiImage: pocketBuildImage(name, nil))
    }
}
