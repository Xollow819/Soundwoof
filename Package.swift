// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Soundwoof",
    platforms: [.macOS("14.2")],
    products: [.executable(name: "Soundwoof", targets: ["Soundwoof"])],
    targets: [
        .target(
            name: "SoundwoofRT",
            linkerSettings: [.linkedFramework("CoreAudio"), .linkedFramework("AudioToolbox")]
        ),
        .executableTarget(name: "Soundwoof", dependencies: ["SoundwoofRT"])
    ]
)
