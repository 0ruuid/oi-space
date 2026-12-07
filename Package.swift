// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "OiSpace",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.7.1")],
    targets: [
        // Rules and data logic with no SwiftUI, so tests run without the app.
        .target(name: "OiSpaceKit", dependencies: [
            .product(name: "cmark-gfm", package: "swift-cmark"),
            .product(name: "cmark-gfm-extensions", package: "swift-cmark")
        ]),
        .executableTarget(
            name: "OiSpace",
            dependencies: ["OiSpaceKit"]
        ),
        .testTarget(name: "OiSpaceKitTests", dependencies: ["OiSpaceKit"]),
    ]
)
