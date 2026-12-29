import Security
import SwiftUI

/// A key to the person's own packages on GitHub. It's kept in the Keychain and never leaves this iPhone, except to GitHub.
enum GitHubToken {
    private static let place: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword, kSecAttrService: "PocketBuild GitHub", kSecAttrAccount: "token",
    ]

    static var saved: String? {
        var found: CFTypeRef?
        guard SecItemCopyMatching(place.merging([kSecReturnData: true]) { $1 } as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Returns what went wrong, if anything did.
    static func save(_ token: String) -> String? {
        SecItemDelete(place as CFDictionary)
        guard !token.isEmpty else { return nil }
        let item = place.merging([kSecValueData: Data(token.utf8), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        let status = SecItemAdd(item as CFDictionary, nil)
        return status == errSecSuccess ? nil : "iOS didn't save the token (error \(status))"
    }
}

struct PrivatePackagesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var isSaved = GitHubToken.saved != nil
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if isSaved {
                        Label("A token is saved", systemImage: "checkmark.circle")
                        Button("Delete Token", role: .destructive) { save("") }
                    } else {
                        SecureField("GitHub token", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Save") { save(token.trimmingCharacters(in: .whitespacesAndNewlines)) }.disabled(token.isEmpty)
                    }
                    if let problem { Text(problem).foregroundStyle(.red) }
                } footer: {
                    Text("Only needed if your projects use packages from private GitHub repositories. The token is kept in this iPhone's Keychain and only sent to GitHub.")
                }
                Section("How to get one") {
                    Text("1. Open GitHub's token page below.\n2. Under Repository access, choose the private repositories.\n3. Under Permissions, give Contents read-only access.\n4. Generate the token, copy it and paste it here.")
                    Link("Open GitHub", destination: URL(string: "https://github.com/settings/personal-access-tokens/new")!)
                }
            }
            .navigationTitle("Private Packages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func save(_ text: String) {
        problem = GitHubToken.save(text)
        token = ""
        isSaved = GitHubToken.saved != nil
    }
}
