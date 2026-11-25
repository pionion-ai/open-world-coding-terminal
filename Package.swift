// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Sundown",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0"),
    ],
    targets: [
        .target(name: "SundownCore"),
        .executableTarget(
            name: "Sundown",
            dependencies: ["SundownCore", .product(name: "SwiftTerm", package: "SwiftTerm")]
        ),
        .executableTarget(name: "sundown-hook"),
        .testTarget(name: "SundownCoreTests", dependencies: ["SundownCore"]),
    ]
)
