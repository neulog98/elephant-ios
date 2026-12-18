// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ElephantCore",
    platforms: [.iOS("16.4"), .macOS(.v13)],
    products: [.library(name: "ElephantCore", targets: ["ElephantCore"])],
    targets: [
        .target(name: "ElephantCore"),
        .testTarget(name: "ElephantCoreTests", dependencies: ["ElephantCore"], resources: [.process("Fixtures")])
    ]
)
