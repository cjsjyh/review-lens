// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ReviewLens",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ReviewLens", targets: ["ReviewLens"]),
        .executable(name: "review-cli", targets: ["review-cli"]),
    ],
    targets: [
        .target(name: "ReviewCore"),
        .executableTarget(name: "ReviewLens", dependencies: ["ReviewCore"]),
        .executableTarget(name: "review-cli", dependencies: ["ReviewCore"]),
    ]
)
