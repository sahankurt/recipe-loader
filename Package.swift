// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "RecipeLoader",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic: no camera, no UI. Everything safety-critical lives here so it can be tested.
        .target(name: "RecipeCore", resources: [.copy("camera-layouts.json")], linkerSettings: [.linkedLibrary("z")]),
        .executableTarget(name: "RecipeLoader", dependencies: ["RecipeCore"]),
        // File-only checker: edits a settings file on disk. Never talks to a camera.
        .executableTarget(name: "slotcheck", dependencies: ["RecipeCore"]),
        .testTarget(name: "RecipeCoreTests", dependencies: ["RecipeCore"]),
    ]
)
