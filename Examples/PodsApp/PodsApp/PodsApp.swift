import MJRefresh
import SDWebImage
import SnapKit
import SSZipArchive
import SwiftUI
import SwiftyJSON
import Toolbox

@main
struct PodsAppApp: App {
    private let checks = Checks.run()

    var body: some Scene {
        WindowGroup {
            List {
                Section("Passed \(checks.filter(\.passed).count) of \(checks.count)") {
                    ForEach(checks, id: \.name) { check in
                        Label(check.name, systemImage: check.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(check.passed ? .green : .red)
                    }
                }
            }
        }
    }
}

@MainActor enum Checks {
    static func run() -> [(name: String, passed: Bool)] {
        [("SnapKit: layout", layout()),
         ("SwiftyJSON: reading", JSON(parseJSON: #"{"a": [1, {"b": "yes"}]}"#)["a"][1]["b"].stringValue == "yes"),
         ("SDWebImage: pictures", picture()),
         ("MJRefresh: its own files", refresh()),
         ("SSZipArchive: zip and unzip", zip()),
         ("Own pod: Objective-C from Swift", TBWords.answer() == 42),
         ("Own pod: Swift from Objective-C", TBNumbers().wordFromSwift() == "Hello from Swift"),
         ("Own pod: older memory rules", TBOldList().addTwice("x") == 2),
         ("Own pod: file in a bundle", TBWords.note()?.hasPrefix("Hello from a pod") == true)]
    }

    private static func layout() -> Bool {
        let outer = UIView(frame: CGRect(x: 0, y: 0, width: 200, height: 100)), inner = UIView()
        outer.addSubview(inner)
        inner.snp.makeConstraints { $0.edges.equalToSuperview().inset(10) }
        outer.layoutIfNeeded()
        return inner.frame == CGRect(x: 10, y: 10, width: 180, height: 80)
    }

    private static func picture() -> Bool {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 20)).image { UIColor.red.setFill(); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 20)) }
        guard let data = image.sd_imageData(as: .PNG), let back = UIImage.sd_image(with: data) else { return false }
        return NSData.sd_imageFormat(forImageData: data) == .PNG && back.size.width / back.size.height == 2
    }

    private static func refresh() -> Bool {
        let header = MJRefreshNormalHeader {}
        return header.arrowView?.image != nil && header.stateLabel?.text?.isEmpty == false
    }

    private static func zip() -> Bool {
        let files = FileManager.default, folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: folder) }
        do {
            try files.createDirectory(at: folder.appendingPathComponent("in"), withIntermediateDirectories: true)
            try Data("zipped".utf8).write(to: folder.appendingPathComponent("in/a.txt"))
        } catch { return false }
        let archive = folder.appendingPathComponent("a.zip").path, output = folder.appendingPathComponent("out")
        guard SSZipArchive.createZipFile(atPath: archive, withContentsOfDirectory: folder.appendingPathComponent("in").path),
              SSZipArchive.unzipFile(atPath: archive, toDestination: output.path) else { return false }
        return (try? String(contentsOf: output.appendingPathComponent("a.txt"), encoding: .utf8)) == "zipped"
    }
}
