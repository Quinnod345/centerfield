// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CenterField",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "CenterFieldCore", targets: ["CenterFieldCore"]),
        .executable(name: "CenterField", targets: ["CenterField"]),
        .executable(name: "CenterFieldRelay", targets: ["CenterFieldRelay"]),
        .executable(name: "CenterFieldProbe", targets: ["CenterFieldProbe"])
    ],
    targets: [
        .target(name: "CenterFieldDSP", linkerSettings: [.linkedFramework("CoreAudio"), .linkedFramework("Accelerate")]),
        .target(name: "CenterFieldCore", dependencies: ["CenterFieldDSP"], linkerSettings: [
            .linkedFramework("AppKit"), .linkedFramework("AudioToolbox"), .linkedFramework("CoreAudio")
        ]),
        .executableTarget(name: "CenterField", dependencies: ["CenterFieldCore", "CenterFieldDSP"], resources: [.copy("Guide.md")]),
        .executableTarget(name: "CenterFieldRelay", dependencies: ["CenterFieldCore"]),
        .executableTarget(name: "CenterFieldProbe", dependencies: ["CenterFieldCore", "CenterFieldDSP"]),
        .testTarget(name: "CenterFieldCoreTests", dependencies: ["CenterFieldCore", "CenterFieldDSP"]),
        .testTarget(name: "CenterFieldTests", dependencies: ["CenterField", "CenterFieldCore"])
    ],
    cxxLanguageStandard: .cxx17
)
