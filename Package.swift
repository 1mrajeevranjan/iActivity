// swift-tools-version: 6.2
import PackageDescription

// The app itself is built, signed and distributed from iActivity.xcodeproj. This package compiles
// the same sources so `swift test` runs the test suite without Xcode.
let package = Package(
    name: "iActivity",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "iActivity", targets: ["iActivity"])
    ],
    targets: [
        .executableTarget(
            name: "iActivity",
            path: "Sources/iActivity"
        ),
        .testTarget(
            name: "iActivityTests",
            dependencies: ["iActivity"],
            path: "Tests/iActivityTests"
        )
    ]
)
