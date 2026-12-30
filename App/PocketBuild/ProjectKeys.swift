import ProjectImporter
import Security
import SwiftUI

/// Keys to private projects on GitHub, one for each project. They're kept in the Keychain and never leave this iPhone, except to GitHub.
enum ProjectKey {
    private static let kind: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "PocketBuild Project Keys"]
    /// Before 0.17, there was one for all projects.
    private static let shared: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "PocketBuild GitHub", kSecAttrAccount: "token"]

    private static func place(_ project: String) -> [CFString: Any] { kind.merging([kSecAttrAccount: project]) { $1 } }

    static func saved(for project: String) -> String? { read(place(project)) }

    private static func read(_ place: [CFString: Any]) -> String? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(place.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The projects that have one.
    static var projects: [String] {
        var found: CFTypeRef?
        let query = kind.merging([kSecReturnAttributes: true, kSecMatchLimit: kSecMatchLimitAll]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let items = found as? [[String: Any]] else { return [] }
        return items.compactMap { $0[kSecAttrAccount as String] as? String }.sorted()
    }

    /// Returns what went wrong, if anything did. An empty key deletes the saved one.
    @discardableResult
    static func save(_ key: String, for project: String) -> String? {
        SecItemDelete(place(project) as CFDictionary)
        guard !key.isEmpty else { return nil }
        let item = place(project).merging([kSecValueData: Data(key.utf8), kSecAttrAccessible: access(inBackground: UpdateNotices.includesProjects)]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        return status == errSecSuccess ? nil : "iOS didn't save the key (error \(status))"
    }

    /// Looking for updates in the background also happens while the iPhone is locked. Without that, the keys can stay locked too.
    private static func access(inBackground: Bool) -> CFString {
        inBackground ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly : kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    }
    static func allowInBackground(_ isAllowed: Bool) { SecItemUpdate(kind as CFDictionary, [kSecAttrAccessible: access(inBackground: isAllowed)] as CFDictionary) }

    static func deleteAll() { for place in [kind, shared] { SecItemDelete(place as CFDictionary) } }

    /// Gives the key from before 0.17 to the projects that need it.
    static func moveShared(to projects: [SavedProject]) async {
        guard let key = read(shared) else { return }
        for project in projects where saved(for: project.name) == nil {
            guard let source = ProjectSource.read(from: project.folder) else { continue }
            do {
                if try await RepositoryImporter.branches(of: source.location, token: key).neededToken, save(key, for: project.name) != nil { return }
            } catch let error as ImportError where error.isHidden {
                // It isn't for this one.
            } catch { return } // Probably offline. It's tried again next time.
        }
        SecItemDelete(shared as CFDictionary)
    }
}

/// The key of one project.
struct ProjectKeyView: View {
    let project: String
    let onChange: () -> Void
    @State private var key = ""
    @State private var isSaved = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                if isSaved {
                    Label("This project has a key", systemImage: "checkmark.circle")
                    Button("Delete Key", role: .destructive) { save("") }
                }
                KeyField(key: $key, project: project)
                Button(isSaved ? "Replace" : "Save") { save(key.trimmingCharacters(in: .whitespacesAndNewlines)) }.disabled(key.isEmpty)
                if let problem { Text(problem).foregroundStyle(.red) }
            } footer: {
                Text("It's used to update \(project) and to download its private packages. It's kept in this iPhone's Keychain and only sent to GitHub.")
            }
            KeyInstructions()
        }
        .navigationTitle("Key")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { isSaved = ProjectKey.saved(for: project) != nil }
    }

    private func save(_ text: String) {
        problem = ProjectKey.save(text, for: project)
        key = ""
        isSaved = ProjectKey.saved(for: project) != nil
        onChange()
    }
}

/// A place to paste a key, or to use the one from another project.
struct KeyField: View {
    @Binding var key: String
    var project: String?

    var body: some View {
        SecureField("Paste the key", text: $key)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        let others = ProjectKey.projects.filter { $0 != project }
        if !others.isEmpty {
            Menu("Use the key from…", systemImage: "key") {
                ForEach(others, id: \.self) { name in Button(name) { key = ProjectKey.saved(for: name) ?? "" } }
            }
        }
    }
}

struct KeyInstructions: View {
    var body: some View {
        Section {
            Text("1. Open GitHub's token page below.\n2. Under Repository access, choose Only select repositories and pick the project.\n3. Under Permissions, give Contents read-only access.\n4. Generate the token, copy it and paste it here.")
            ExternalLink(title: "Open GitHub", address: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
        } header: { Text("How to get a key") } footer: {
            Text("For someone else's project, ask them to do this and to send you the key privately. They can cancel it at any time.")
        }
    }
}
