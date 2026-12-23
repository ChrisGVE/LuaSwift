// swift-tools-version: 5.9
//
//  Copyright © 2025-2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription
import Foundation

// MARK: - Lua Version Selection
// Set LUASWIFT_LUA_VERSION environment variable to select Lua version:
//   51 = Lua 5.1.5
//   52 = Lua 5.2.4
//   53 = Lua 5.3.6
//   54 = Lua 5.4.7 (default)
//   55 = Lua 5.5.0
// Example: LUASWIFT_LUA_VERSION=53 swift build

let luaVersion = ProcessInfo.processInfo.environment["LUASWIFT_LUA_VERSION"] ?? "54"
let validVersions = ["51", "52", "53", "54", "55"]
let selectedVersion = validVersions.contains(luaVersion) ? luaVersion : "54"

// MARK: - Optional Dependencies Selection
// Set environment variables to control which optional dependencies are included:
//   LUASWIFT_INCLUDE_YAMS=0 to exclude Yams/YAML support (default: 1)
//   LUASWIFT_INCLUDE_TOMLKIT=1 to include TOMLKit/TOML support (default: 0)
//   LUASWIFT_INCLUDE_PLOTSWIFT=1 to include PlotSwift (default: 0)
//   LUASWIFT_INCLUDE_ARRAYSWIFT=1 to include ArraySwift (default: 0)
//   LUASWIFT_INCLUDE_NUMERICSWIFT=1 to include NumericSwift (default: 0)
// Example: LUASWIFT_INCLUDE_PLOTSWIFT=1 swift build

let includeYams = ProcessInfo.processInfo.environment["LUASWIFT_INCLUDE_YAMS"] != "0"
let includeTOMLKit = ProcessInfo.processInfo.environment["LUASWIFT_INCLUDE_TOMLKIT"] == "1"
let includePlotSwift = ProcessInfo.processInfo.environment["LUASWIFT_INCLUDE_PLOTSWIFT"] == "1"
let includeArraySwift = ProcessInfo.processInfo.environment["LUASWIFT_INCLUDE_ARRAYSWIFT"] == "1"
let includeNumericSwift = ProcessInfo.processInfo.environment["LUASWIFT_INCLUDE_NUMERICSWIFT"] == "1"
// Thales integration is DISABLED until the upstream package is ready: the
// pinned Thales no longer exposes puiseuxSeries/residue/convergenceRadius, so
// the opt-in build fails (issue #18). The flag is forced off here so that even
// `LUASWIFT_INCLUDE_THALES=1` is a no-op — the Thales package is never fetched,
// the `LUASWIFT_THALES` define is never set, and the `#if LUASWIFT_THALES`
// source files (ThalesModule*.swift) compile out. The wiring below is kept as a
// commented-in reference; re-enable by restoring the env-driven line:
//   let includeThales = ProcessInfo.processInfo.environment["LUASWIFT_INCLUDE_THALES"] == "1"
let includeThales = false

// Set LUASWIFT_BOUNDED_INSPECTION=1 to cap the debug inspector's per-table
// breadth (defends a debugger that inspects UNTRUSTED Lua against a
// million-entry "breadth bomb" — see LuaInspectedValue.maxInspectionBreadth).
// Default off: the inspector is unbounded and faithful (the host chooses trust).
let boundedInspection = ProcessInfo.processInfo.environment["LUASWIFT_BOUNDED_INSPECTION"] == "1"

// Map version to directory path
let cluaPath: String = {
    switch selectedVersion {
    case "51": return "Sources/CLua51"
    case "52": return "Sources/CLua52"
    case "53": return "Sources/CLua53"
    case "55": return "Sources/CLua55"
    default: return "Sources/CLua"
    }
}()

// MARK: - Source Files per Version

let lua51Sources = [
    "lapi.c", "lauxlib.c", "lbaselib.c", "lcode.c", "ldblib.c", "ldebug.c",
    "ldo.c", "ldump.c", "lfunc.c", "lgc.c", "linit.c", "liolib.c", "llex.c",
    "lmathlib.c", "lmem.c", "loadlib.c", "lobject.c", "lopcodes.c", "loslib.c",
    "lparser.c", "lstate.c", "lstring.c", "lstrlib.c", "ltable.c", "ltablib.c",
    "ltm.c", "lundump.c", "lvm.c", "lzio.c"
]

let lua52Sources = [
    "lapi.c", "lauxlib.c", "lbaselib.c", "lbitlib.c", "lcode.c", "lcorolib.c",
    "lctype.c", "ldblib.c", "ldebug.c", "ldo.c", "ldump.c", "lfunc.c", "lgc.c",
    "linit.c", "liolib.c", "llex.c", "lmathlib.c", "lmem.c", "loadlib.c",
    "lobject.c", "lopcodes.c", "loslib.c", "lparser.c", "lstate.c", "lstring.c",
    "lstrlib.c", "ltable.c", "ltablib.c", "ltm.c", "lundump.c", "lvm.c", "lzio.c"
]

let lua53Sources = [
    "lapi.c", "lauxlib.c", "lbaselib.c", "lbitlib.c", "lcode.c", "lcorolib.c",
    "lctype.c", "ldblib.c", "ldebug.c", "ldo.c", "ldump.c", "lfunc.c", "lgc.c",
    "linit.c", "liolib.c", "llex.c", "lmathlib.c", "lmem.c", "loadlib.c",
    "lobject.c", "lopcodes.c", "loslib.c", "lparser.c", "lstate.c", "lstring.c",
    "lstrlib.c", "ltable.c", "ltablib.c", "ltm.c", "lundump.c", "lutf8lib.c",
    "lvm.c", "lzio.c"
]

let lua54Sources = [
    "lapi.c", "lauxlib.c", "lbaselib.c", "lcode.c", "lcorolib.c", "lctype.c",
    "ldblib.c", "ldebug.c", "ldo.c", "ldump.c", "lfunc.c", "lgc.c", "linit.c",
    "liolib.c", "llex.c", "lmathlib.c", "lmem.c", "loadlib.c", "lobject.c",
    "lopcodes.c", "loslib.c", "lparser.c", "lstate.c", "lstring.c", "lstrlib.c",
    "ltable.c", "ltablib.c", "ltm.c", "lundump.c", "lutf8lib.c", "lvm.c", "lzio.c"
]

let lua55Sources = [
    "lapi.c", "lauxlib.c", "lbaselib.c", "lcode.c", "lcorolib.c", "lctype.c",
    "ldblib.c", "ldebug.c", "ldo.c", "ldump.c", "lfunc.c", "lgc.c", "linit.c",
    "liolib.c", "llex.c", "lmathlib.c", "lmem.c", "loadlib.c", "lobject.c",
    "lopcodes.c", "loslib.c", "lparser.c", "lstate.c", "lstring.c", "lstrlib.c",
    "ltable.c", "ltablib.c", "ltm.c", "lundump.c", "lutf8lib.c", "lvm.c", "lzio.c"
]

let cluaSources: [String] = {
    switch selectedVersion {
    case "51": return lua51Sources
    case "52": return lua52Sources
    case "53": return lua53Sources
    case "55": return lua55Sources
    default: return lua54Sources
    }
}()

// MARK: - Package Definition

let package = Package(
    name: "LuaSwift",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
        .visionOS(.v1),
        .watchOS(.v8),
        .tvOS(.v15)
    ],
    products: [
        .library(
            name: "LuaSwift",
            targets: ["LuaSwift"]
        ),
    ],
    dependencies: {
        var deps: [Package.Dependency] = [
            .package(url: "https://github.com/apple/swift-docc-plugin", from: "1.0.0"),
            // Lock-free atomics for cooperative cancellation (#22): the cancel/abort
            // flags are written from a non-VM thread and read inside the C count hook.
            // Swift's built-in Synchronization.Atomic needs iOS 18/macOS 15; this
            // package supports the iOS 15/macOS 12 floor.
            .package(url: "https://github.com/apple/swift-atomics.git", from: "1.2.0"),
        ]
        if includeYams {
            deps.append(.package(url: "https://github.com/jpsim/Yams.git", from: "5.0.0"))
        }
        if includeTOMLKit {
            deps.append(.package(url: "https://github.com/LebJe/TOMLKit.git", from: "0.6.0"))
        }
        // The 0.x packages below may change their API in a minor release, and
        // `from:` would accept any version below 1.0.0 (#31): hold each to its minor.
        if includePlotSwift {
            deps.append(.package(url: "https://github.com/ChrisGVE/PlotSwift.git", .upToNextMinor(from: "0.1.0")))
        }
        if includeArraySwift {
            deps.append(.package(url: "https://github.com/ChrisGVE/ArraySwift.git", .upToNextMinor(from: "0.2.0")))
        }
        if includeNumericSwift {
            deps.append(.package(url: "https://github.com/ChrisGVE/NumericSwift.git", .upToNextMinor(from: "0.3.0")))
        }
        if includeThales {
            deps.append(.package(url: "https://github.com/ChrisGVE/thales.git", from: "0.4.2"))
        }
        return deps
    }(),
    targets: [
        // Lua C library - version selected by LUASWIFT_LUA_VERSION env var
        .target(
            name: "CLua",
            path: cluaPath,
            sources: cluaSources,
            publicHeadersPath: "include",
            cSettings: {
                var settings: [CSetting] = [
                    .define("LUA_USE_IOS", .when(platforms: [.iOS, .macCatalyst, .visionOS, .watchOS, .tvOS])),
                    .define("LUA_USE_MACOSX", .when(platforms: [.macOS])),
                    .headerSearchPath(".")
                ]
                // Enable compatibility mode for Lua 5.2 and 5.3 to support loadstring, unpack, etc.
                if selectedVersion == "52" {
                    settings.append(.define("LUA_COMPAT_ALL"))
                }
                if selectedVersion == "53" {
                    settings.append(.define("LUA_COMPAT_5_1"))
                    settings.append(.define("LUA_COMPAT_5_2"))
                }
                return settings
            }()
        ),
        // Swift wrapper
        .target(
            name: "LuaSwift",
            dependencies: {
                var deps: [Target.Dependency] = [
                    "CLua",
                    .product(name: "Atomics", package: "swift-atomics"),
                ]
                if includeYams {
                    deps.append(.product(name: "Yams", package: "Yams"))
                }
                if includeTOMLKit {
                    deps.append(.product(name: "TOMLKit", package: "TOMLKit"))
                }
                if includePlotSwift {
                    deps.append("PlotSwift")
                }
                if includeArraySwift {
                    deps.append("ArraySwift")
                }
                if includeNumericSwift {
                    deps.append("NumericSwift")
                }
                if includeThales {
                    deps.append(.product(name: "Thales", package: "Thales"))
                }
                return deps
            }(),
            path: "Sources/LuaSwift",
            resources: [
                // Compiled into the binary, see Modules/BundledLuaModules.swift.
                .embedInCode("LuaModules/compat.lua"),
                .embedInCode("LuaModules/date.lua"),
                .embedInCode("LuaModules/serialize.lua"),
            ],
            swiftSettings: {
                var settings: [SwiftSetting] = [
                    .define("LUA_VERSION_\(selectedVersion)")
                ]
                if includeYams {
                    settings.append(.define("LUASWIFT_YAMS"))
                }
                if includeTOMLKit {
                    settings.append(.define("LUASWIFT_TOMLKIT"))
                }
                if includePlotSwift {
                    settings.append(.define("LUASWIFT_PLOTSWIFT"))
                }
                if includeArraySwift {
                    settings.append(.define("LUASWIFT_ARRAYSWIFT"))
                }
                if includeNumericSwift {
                    settings.append(.define("LUASWIFT_NUMERICSWIFT"))
                }
                if includeThales {
                    settings.append(.define("LUASWIFT_THALES"))
                }
                if boundedInspection {
                    settings.append(.define("LUASWIFT_BOUNDED_INSPECTION"))
                }
                return settings
            }(),
            linkerSettings: {
                var settings: [LinkerSetting] = []
                if includeThales,
                   let thalesLibPath = ProcessInfo.processInfo.environment["THALES_LIB_PATH"] {
                    settings.append(.unsafeFlags(["-L\(thalesLibPath)"]))
                }
                return settings
            }()
        ),
        // Tests
        .testTarget(
            name: "LuaSwiftTests",
            dependencies: ["LuaSwift"],
            swiftSettings: {
                var settings: [SwiftSetting] = [
                    .define("LUA_VERSION_\(selectedVersion)")
                ]
                if includeYams {
                    settings.append(.define("LUASWIFT_YAMS"))
                }
                if includeTOMLKit {
                    settings.append(.define("LUASWIFT_TOMLKIT"))
                }
                if includePlotSwift {
                    settings.append(.define("LUASWIFT_PLOTSWIFT"))
                }
                if includeArraySwift {
                    settings.append(.define("LUASWIFT_ARRAYSWIFT"))
                }
                if includeNumericSwift {
                    settings.append(.define("LUASWIFT_NUMERICSWIFT"))
                }
                if includeThales {
                    settings.append(.define("LUASWIFT_THALES"))
                }
                if boundedInspection {
                    settings.append(.define("LUASWIFT_BOUNDED_INSPECTION"))
                }
                return settings
            }()
        ),
    ]
)
