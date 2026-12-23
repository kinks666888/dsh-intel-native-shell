// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "HarnessIntelShell",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "HarnessIntelShell", targets: ["HarnessIntelShell"]),
    ],
    targets: [
        .target(name: "HarnessIntelShellCore"),
        .executableTarget(name: "HarnessIntelShell", dependencies: ["HarnessIntelShellCore"]),
        .testTarget(name: "HarnessIntelShellTests", dependencies: ["HarnessIntelShellCore"]),
    ]
)
