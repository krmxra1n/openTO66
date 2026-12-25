// swift-tools-version: 5.9
import PackageDescription

// Apple platformlarında CryptoKit kullanılır ve hiçbir dış bağımlılık yoktur.
// Linux'ta (Mac olmadan çekirdek testi) aynı API'yi swift-crypto sağlar.
#if os(Linux)
let packageDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0")
]
let coreDependencies: [Target.Dependency] = [
    .product(name: "Crypto", package: "swift-crypto")
]
#else
let packageDependencies: [Package.Dependency] = []
let coreDependencies: [Target.Dependency] = []
#endif

let package = Package(
    name: "OpenTo66WatchCore",
    platforms: [.watchOS(.v10), .macOS(.v13)],
    products: [
        .library(name: "OpenTo66WatchCore", targets: ["OpenTo66WatchCore"])
    ],
    dependencies: packageDependencies,
    targets: [
        .target(name: "OpenTo66WatchCore", dependencies: coreDependencies),
        .testTarget(name: "OpenTo66WatchCoreTests", dependencies: ["OpenTo66WatchCore"]),
    ]
)
