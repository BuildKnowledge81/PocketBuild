// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Kit",
    platforms: [.iOS(.v17)],
    products: [.library(name: "Kit", targets: ["Kit"])],
    targets: [
        .target(name: "Kit", dependencies: ["KitObjects", "KitCpp"], resources: [.process("Files"), .process("Double.metal")]),
        .target(name: "KitObjects"),
        .target(name: "KitCpp"),
    ]
)
