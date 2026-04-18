// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "PerfecTempEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "PerfecTempEngine", targets: ["PerfecTempEngine"]),
    ],
    targets: [
        .target(name: "PerfecTempEngine"),
        .testTarget(
            name: "PerfecTempEngineTests",
            dependencies: ["PerfecTempEngine"]
        ),
    ]
)
