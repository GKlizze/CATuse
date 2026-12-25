// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CATuse",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CatCore", resources: [.copy("Resources/cat.glb")], swiftSettings: [.unsafeFlags(["-O"])]),
        .target(name: "CatRender", dependencies: ["CatCore"]),
        .target(name: "CatSound", dependencies: ["CatCore"], resources: [.copy("Resources/sounds")], swiftSettings: [.unsafeFlags(["-O"])]),
        .executableTarget(name: "CATuse", dependencies: ["CatCore", "CatRender", "CatSound"]),
        .executableTarget(name: "catsheet", dependencies: ["CatCore", "CatRender", "CatSound"]),
        .testTarget(name: "CatCoreTests", dependencies: ["CatCore"]),
        .testTarget(name: "CatRenderTests", dependencies: ["CatCore", "CatRender"]),
        .testTarget(name: "CatSoundTests", dependencies: ["CatCore", "CatSound"]),
        .testTarget(name: "CATuseTests", dependencies: ["CATuse"]),
    ],
    swiftLanguageModes: [.v5]
)
