// swift-tools-version: 6.0
// SPDX-License-Identifier: GPL-3.0-only
import PackageDescription

let package = Package(
    name: "WeChatData",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "WeChatData", targets: ["WeChatData"]),
    ],
    dependencies: [
        .package(path: "../ContainerAccessKit"),
    ],
    targets: [
        // Facebook zstd 单文件解压库（BSD-3-Clause / GPLv2），见 Sources/CZstd/LICENSE。
        .target(
            name: "CZstd",
            path: "Sources/CZstd",
            publicHeadersPath: "include"
        ),
        .target(
            name: "WeChatData",
            dependencies: ["CZstd", .product(name: "ContainerAccessKit", package: "ContainerAccessKit")],
            path: "Sources/WeChatData",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CryptoKit"),
            ]
        ),
    ]
)
