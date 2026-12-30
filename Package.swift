// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PocketBuild",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "PocketBuildKit", targets: ["ProjectImporter", "ProjectBuilder"])],
    targets: [
        .target(name: "Catcher"),
        .target(name: "ImporterBase"),
        .target(name: "ImporterScripts", dependencies: ["ImporterBase"]),
        .target(name: "ImporterFiles", dependencies: ["Catcher", "ImporterBase"]),
        .target(name: "ImporterPictures", dependencies: ["ImporterBase"]),
        .target(name: "ProjectImporter", dependencies: ["ImporterBase", "ImporterScripts", "ImporterFiles", "ImporterPictures"]),
        .target(name: "ProjectBuilder", dependencies: ["ProjectImporter"]),
        .executableTarget(name: "pocketbuild", dependencies: ["ProjectImporter"]),
        .testTarget(name: "ProjectImporterTests", dependencies: ["ProjectImporter"]),
        .testTarget(name: "ProjectBuilderTests", dependencies: ["ProjectBuilder"]),
    ]
)
