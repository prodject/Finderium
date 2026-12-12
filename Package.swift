// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Finderium",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "Finderium", targets: ["FinderiumApp"])],
    targets: [
        .target(name: "FinderiumCore"),
        .executableTarget(name: "FinderiumApp", dependencies: ["FinderiumCore"], exclude: ["FinderiumApp.entitlements"]),
        .executableTarget(name: "FinderiumCoreTests", dependencies: ["FinderiumCore"], path: "Tests/FinderiumCoreTests")
    ]
)
