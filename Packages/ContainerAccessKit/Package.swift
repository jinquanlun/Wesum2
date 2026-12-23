// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "ContainerAccessKit",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "ContainerAccessKit", targets: ["ContainerAccessKit"]),
        .library(name: "CHotd0g", targets: ["CHotd0g"]),
    ],
    targets: [
        // 唯一接触 hotd0g / splork / worse_query 的 ObjC/C 层。
        // 源码来自 lostfnm/hotd0g（GPL-3.0）、huami1314/splork（GPL-3.0）、forcequitOS/worse_query（GPL-3.0）。
        .target(
            name: "CHotd0g",
            path: "Sources/CHotd0g",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include"),
            ],
            linkerSettings: [
                .linkedFramework("FileProvider"),
                .linkedFramework("Foundation"),
                .linkedFramework("Security"),
            ]
        ),
        .target(
            name: "ContainerAccessKit",
            dependencies: ["CHotd0g"],
            path: "Sources/ContainerAccessKit"
        ),
    ]
)
