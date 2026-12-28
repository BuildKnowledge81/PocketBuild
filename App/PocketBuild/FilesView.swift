import SwiftUI
import UIKit

struct FolderView: View {
    let folder: URL

    private var items: [(url: URL, isFolder: Bool)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
        return urls
            .map { ($0, (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true) }
            .sorted { $0.1 != $1.1 ? $0.1 : $0.0.lastPathComponent.localizedStandardCompare($1.0.lastPathComponent) == .orderedAscending }
    }

    var body: some View {
        List(items, id: \.url) { item in
            NavigationLink {
                if item.isFolder { FolderView(folder: item.url) } else { FileView(file: item.url) }
            } label: {
                Label(item.url.lastPathComponent, systemImage: item.isFolder ? "folder" : "doc.text")
            }
        }
        .navigationTitle(folder.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct FileView: View {
    let file: URL
    @State private var text: String?
    @State private var saved = ""
    @State private var image: UIImage?
    @State private var problem: String?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().padding()
            } else if text != nil {
                CodeEditor(text: Binding(get: { text ?? "" }, set: { text = $0 }))
            } else {
                ContentUnavailableView("Can't Show This File", systemImage: "doc", description: Text(problem ?? "It isn't text or an image."))
            }
        }
        .navigationTitle(file.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let text { Button("Save") { save(text) }.disabled(text == saved) }
        }
        .onAppear(perform: load)
        .onDisappear { if let text, text != saved { save(text) } }
    }

    private func load() {
        guard text == nil, image == nil else { return }
        guard let data = try? Data(contentsOf: file) else { problem = "It couldn't be opened."; return }
        if let string = String(data: data, encoding: .utf8) {
            (text, saved) = (string, string)
        } else {
            image = UIImage(data: data)
        }
    }

    private func save(_ text: String) {
        do {
            try Data(text.utf8).write(to: file, options: .atomic)
            saved = text
        } catch { problem = error.localizedDescription }
    }
}

/// A plain text editor with the automatic changes that break code turned off.
struct CodeEditor: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text { view.text = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeEditor
        init(parent: CodeEditor) { self.parent = parent }
        func textViewDidChange(_ view: UITextView) { parent.text = view.text }
    }
}
