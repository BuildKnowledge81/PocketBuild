import Core
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Opens from the share sheet of any app that shares text.
class ShareController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let item = (extensionContext?.inputItems.first as? NSExtensionItem)?.attachments?.first
        let screen = UIHostingController(rootView: ShareScreen(item: item) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(screen)
        screen.view.frame = view.bounds
        screen.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(screen.view)
        screen.didMove(toParent: self)
    }
}

struct ShareScreen: View {
    let item: NSItemProvider?
    let done: () -> Void
    @State private var text = "Loading…"

    var body: some View {
        NavigationStack {
            Form { Text(text) }
                .navigationTitle("Save to Widget App")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: done) }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { Store.note = text; done() } }
                }
        }
        .task {
            let loaded = try? await item?.loadItem(forTypeIdentifier: UTType.plainText.identifier)
            text = loaded as? String ?? (loaded as? Data).map { String(decoding: $0, as: UTF8.self) } ?? "This isn't text"
        }
    }
}
