// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PocketBuild",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "PocketBuildKit", targets: ["ProjectImporter", "ProjectBuilder"])],
    targets: [
        .target(name: "Catcher"),
        .target(name: "ProjectImporter", dependencies: ["Catcher"]),
        .target(name: "ProjectBuilder", dependencies: ["ProjectImporter"]),
        .executableTarget(name: "pocketbuild", dependencies: ["ProjectImporter"]),
        .testTarget(name: "ProjectImporterTests", dependencies: ["ProjectImporter"]),
        .testTarget(name: "ProjectBuilderTests", dependencies: ["ProjectBuilder"]),
    ]
)
