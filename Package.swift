// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PocketBuild",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "ProjectImporter", targets: ["ProjectImporter"])],
    targets: [
        .target(name: "ProjectImporter"),
        .executableTarget(name: "pocketbuild", dependencies: ["ProjectImporter"]),
        .testTarget(name: "ProjectImporterTests", dependencies: ["ProjectImporter"]),
    ]
)
