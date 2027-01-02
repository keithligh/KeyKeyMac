// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KeyKeyMac",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "KeyKeyShared", targets: ["KeyKeyShared"])
    ],
    targets: [
        .systemLibrary(
            name: "KeyKeyEngineFFI",
            path: "include"
        ),
        .target(
            name: "KeyKeyShared",
            dependencies: ["KeyKeyEngineFFI"],
            path: "MacOS/Shared",
            linkerSettings: [
                .unsafeFlags(["-Lbuild/universal", "-lkeykey_engine"]),
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreFoundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("Security")
            ]
        )
    ]
)
