// swift-tools-version:6.0
// kite-filter-tool: the filter-list converter Kite.app runs as a separate program
// (Contents/Helpers/kite-filter-tool). GPL-3.0-only. Build: swift build -c release
import PackageDescription

let vendored: [SwiftSetting] = [.swiftLanguageMode(.v5)]

let package = Package(
    name: "kite-filter-tool",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "kite-filter-tool", targets: ["kite-filter-tool"])],
    targets: [
        .target(name: "Punycode", path: "ThirdParty/PunycodeSwift/Sources", exclude: ["Punycode.h"], swiftSettings: vendored),
        .target(name: "PublicSuffixList", path: "ThirdParty/swift-psl/Sources/PublicSuffixList", swiftSettings: vendored),
        .target(name: "ContentBlockerConverter", dependencies: ["Punycode", "PublicSuffixList"],
                path: "ThirdParty/SafariConverterLib/Sources/ContentBlockerConverter", swiftSettings: vendored),
        .target(name: "FilterEngine", dependencies: ["ContentBlockerConverter", "PublicSuffixList"],
                path: "ThirdParty/SafariConverterLib/Sources/FilterEngine", swiftSettings: vendored),
        .executableTarget(name: "kite-filter-tool", dependencies: ["ContentBlockerConverter", "FilterEngine", "PublicSuffixList"],
                          path: "Tools/kite-filter-tool", exclude: ["LICENSE"], swiftSettings: vendored,
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-dead_strip"], .when(configuration: .release))]),
    ]
)
