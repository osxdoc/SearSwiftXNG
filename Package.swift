// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SearSwiftXNGKit",
    platforms: [.macOS(.v26), .iOS(.v26)],
    products: [.library(name: "SearSwiftXNGKit", targets: ["SearSwiftXNGKit"])],
    targets: [
        // the folder must not be called "Resources", iOS can not sign the bundle then
        .target(name: "SearSwiftXNGKit", resources: [.copy("Assets")], linkerSettings: [.linkedLibrary("xml2")]),
        .testTarget(name: "SearSwiftXNGKitTests", dependencies: ["SearSwiftXNGKit"]),
    ]
)
