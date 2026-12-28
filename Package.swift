// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Desktudio",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(path: "SuiteColors")
    ],
    targets: [
        .executableTarget(
            name: "Desktudio",
            dependencies: ["SuiteColors"],
            path: "Sources/Desktudio"
        )
    ]
)
