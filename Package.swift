// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "DataFlow",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "DataFlow", targets: ["DataFlow"])],
    targets: [
        .executableTarget(name: "DataFlow"),
        .executableTarget(name: "DataFlowContent"),
        .testTarget(name: "DataFlowTests", dependencies: ["DataFlow"]),
        .testTarget(name: "ContentTests", dependencies: ["DataFlowContent"])
    ]
)
