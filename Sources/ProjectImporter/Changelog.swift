import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What's new in one version, from a file with a heading for each, such as "## 1.2 (30 December 2026)", and a list below it.
public struct Release: Equatable, Identifiable, Sendable {
    public let version: String, date: String
    public fileprivate(set) var changes: [String]
    public var id: String { version }

    public static func read(_ text: String) -> [Release] {
        var result: [Release] = []
        for line in text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("## ") {
                let parts = line.dropFirst(3).split(separator: "(", maxSplits: 1)
                result.append(Release(version: (parts.first ?? "").trimmingCharacters(in: .whitespaces), date: parts.dropFirst().first?.trimmingCharacters(in: CharacterSet(charactersIn: ") ")) ?? "", changes: []))
            } else if line.hasPrefix("- "), !result.isEmpty { result[result.count - 1].changes.append(String(line.dropFirst(2))) }
        }
        return result
    }

    public func isNewer(than version: String) -> Bool { self.version.compare(version, options: .numeric) == .orderedDescending }
}

/// One change that someone saved in a repository.
public struct RepositoryChange: Equatable, Sendable {
    public let title: String, author: String
    public let date: Date?

    /// Reads GitHub's or GitLab's answer. The newest one comes first.
    static func read(_ data: Data) -> [RepositoryChange]? {
        guard let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let commits = answer["commits"] as? [[String: Any]] else { return nil }
        let reader = ISO8601DateFormatter(), exact = ISO8601DateFormatter()
        exact.formatOptions.insert(.withFractionalSeconds)
        return commits.reversed().compactMap { item in
            let commit = item["commit"] as? [String: Any], person = commit?["author"] as? [String: Any]
            let message = commit?["message"] as? String ?? item["title"] as? String ?? ""
            guard let title = message.split(whereSeparator: \.isNewline).first.map(String.init), !title.hasPrefix("Merge ") else { return nil }
            let date = person?["date"] as? String ?? item["created_at"] as? String ?? ""
            return RepositoryChange(title: title, author: person?["name"] as? String ?? item["author_name"] as? String ?? "", date: reader.date(from: date) ?? exact.date(from: date))
        }
    }
}

extension RepositoryImporter {
    /// What was changed between the version that's here and a newer one.
    public static func changes(from source: ProjectSource, to commit: String, token: String?) async throws -> [RepositoryChange] {
        guard let link = RepositoryLink(source.location), let address = changesAddress(link.location, from: source.commit, to: commit) else { throw ImportError("That isn't a link to a GitHub or GitLab repository") }
        func ask(_ token: String?) async throws -> (Data, Int?) {
            var request = PackageDownloader.request(address, token: token)
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode)
        }
        var (data, status) = try await ask(nil)
        if status != 200, token?.isEmpty == false { (data, status) = try await ask(token) }
        guard status == 200, let changes = RepositoryChange.read(data) else {
            throw ImportError([403, 429].contains(status) ? "GitHub only answers this a few times an hour. Try again later" : "The list of changes couldn't be opened. You can still update")
        }
        return changes
    }

    static func changesAddress(_ location: String, from old: String, to new: String) -> URL? {
        guard [old, new].allSatisfy({ $0.count == 40 && $0.allSatisfy(\.isHexDigit) }), let url = URL(string: location) else { return nil }
        let name = url.path.split(separator: "/").joined(separator: "/")
        if url.host == "github.com" { return URL(string: "https://api.github.com/repos/\(name)/compare/\(old)...\(new)") }
        // GitLab wants the name as one word.
        return URL(string: "https://gitlab.com/api/v4/projects/\(name.replacingOccurrences(of: "/", with: "%2F"))/repository/compare?from=\(old)&to=\(new)")
    }
}
