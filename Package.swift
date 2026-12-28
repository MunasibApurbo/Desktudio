// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Desktudio",
    platforms: [.macOS("26.0")],
    dependencies: [
        .package(path: "Packages/MunasibSuiteUI")
    ],
    targets: [
        .executableTarget(
            name: "Desktudio",
            dependencies: ["MunasibSuiteUI"],
            path: "Sources/Desktudio"
        )
    ]
)
