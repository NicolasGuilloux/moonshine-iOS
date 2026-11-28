// swift-tools-version:5.9
//
// Unit tests of the Sunlight client (Core/Sunlight, Foundation only),
// without the app: `cd Moonshine && swift test`. The app compiles the same
// files itself; this package is not part of the Xcode project.

import PackageDescription

let package = Package(
    name: "SunlightKit",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "SunlightKit", path: "Core/Sunlight"),
        .testTarget(name: "SunlightKitTests", dependencies: ["SunlightKit"], path: "Tests/SunlightKitTests"),
    ],
    swiftLanguageVersions: [.v5]
)
