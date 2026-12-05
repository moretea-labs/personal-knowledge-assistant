// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LeafspanShared",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(name: "LeafspanShared", targets: ["LeafspanShared"])
    ],
    targets: [
        .target(
            name: "LeafspanShared",
            resources: [.copy("Resources/RichRender")],
            linkerSettings: [
                .linkedLibrary("z")
            ]
        ),
        .testTarget(
            name: "LeafspanSharedTests",
            dependencies: ["LeafspanShared"]
        )
    ]
)
