// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RayFind",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "RayFind", targets: ["RayFind"])
    ],
    targets: [
        .executableTarget(
            name: "RayFind",
            path: "Sources/RayFind",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedLibrary("sqlite3")
            ]
        )
    ]
)
