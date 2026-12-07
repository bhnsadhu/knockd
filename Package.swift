// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Knockd",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "knockd", targets: ["knockd"]),
        .executable(name: "KnockdApp", targets: ["KnockdApp"]),
    ],
    targets: [
        .target(name: "KnockCore"),
        .executableTarget(
            name: "knockd",
            dependencies: ["KnockCore"],
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]
        ),
        .executableTarget(
            name: "KnockdApp",
            dependencies: ["KnockCore"],
            linkerSettings: [.linkedFramework("ServiceManagement")]
        ),
        .testTarget(name: "KnockCoreTests", dependencies: ["KnockCore"]),
        .testTarget(name: "KnockdAppTests", dependencies: ["KnockdApp", "KnockCore"]),
    ],
    swiftLanguageModes: [.v5]
)
