// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LibriKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "LibriKit", targets: ["LibriKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.12.0"),
    ],
    targets: [
        .target(
            name: "LibriKit",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(name: "LibriKitTests", dependencies: ["LibriKit"]),
    ]
)
