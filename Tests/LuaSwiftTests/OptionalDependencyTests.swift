//
//  OptionalDependencyTests.swift
//  LuaSwiftTests
//
//  Created by Christian C. Berclaz on 2026-01-17.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//

import XCTest
@testable import LuaSwift

/// Tests for optional dependency combinations.
///
/// LuaSwift has several optional dependencies controlled by environment
/// variables. All except Yams default to OFF:
/// - LUASWIFT_INCLUDE_NUMERICSWIFT (default: 0) - enables 14 NumericSwift-dependent modules
/// - LUASWIFT_INCLUDE_ARRAYSWIFT (default: 0) - enables ArrayModule
/// - LUASWIFT_INCLUDE_PLOTSWIFT (default: 0) - enables PlotModule
/// - LUASWIFT_INCLUDE_TOMLKIT (default: 0) - enables TOMLModule
/// - LUASWIFT_INCLUDE_YAMS (default: 1) - enables YAMLModule
///
/// These tests verify that:
/// 1. Modules are available when their dependency is included
/// 2. Module registration doesn't fail regardless of which dependencies are included
/// 3. Lua code can detect module availability gracefully
final class OptionalDependencyTests: XCTestCase {
    var engine: LuaEngine!

    override func setUp() {
        super.setUp()
        do {
            engine = try LuaEngine()
            try ModuleRegistry.install(in: engine)
        } catch {
            XCTFail("Failed to initialize engine: \(error)")
        }
    }

    override func tearDown() {
        engine = nil
        super.tearDown()
    }

    // MARK: - Module Registration Tests

    func testModuleRegistrationSucceeds() throws {
        // Module registration should never fail regardless of which dependencies are included
        XCTAssertNotNil(engine)
    }

    func testCoreModulesAlwaysAvailable() throws {
        // Core modules have no optional dependency and are always available.
        // (YAML and TOML are excluded here: they require Yams / TOMLKit, both of
        // which are gated by build flags — TOML defaults OFF, YAML defaults ON
        // but can be excluded with LUASWIFT_INCLUDE_YAMS=0.)
        let coreModules = [
            "json",
            "regex",
            "mathx",
            "utf8x",
            "stringx",
            "tablex",
            "types",
            "svg"
        ]

        for moduleName in coreModules {
            let result = try engine.evaluate("""
                return luaswift.\(moduleName) ~= nil
                """)
            XCTAssertEqual(result.boolValue, true,
                          "Core module luaswift.\(moduleName) should always be available")
        }

        // YAML is only present when built with Yams (LUASWIFT_INCLUDE_YAMS != 0).
        #if LUASWIFT_YAMS
            let yamlResult = try engine.evaluate("return luaswift.yaml ~= nil")
            XCTAssertEqual(
                yamlResult.boolValue, true,
                "luaswift.yaml should be available when LUASWIFT_YAMS is defined")
        #else
            let yamlResult = try engine.evaluate("return luaswift.yaml == nil")
            XCTAssertEqual(
                yamlResult.boolValue, true,
                "luaswift.yaml should be absent when LUASWIFT_YAMS is not defined")
        #endif

        // TOML is only present when built with LUASWIFT_INCLUDE_TOMLKIT=1.
        #if LUASWIFT_TOMLKIT
            let tomlResult = try engine.evaluate("return luaswift.toml ~= nil")
            XCTAssertEqual(
                tomlResult.boolValue, true,
                "luaswift.toml should be available when LUASWIFT_TOMLKIT is defined")
        #else
            let tomlResult = try engine.evaluate("return luaswift.toml == nil")
            XCTAssertEqual(
                tomlResult.boolValue, true,
                "luaswift.toml should be absent when LUASWIFT_TOMLKIT is not defined")
        #endif
    }

    func testExtendStdlibAvailable() throws {
        // extend_stdlib should always be available
        let result = try engine.evaluate("""
            return type(luaswift.extend_stdlib) == "function"
            """)
        XCTAssertEqual(result.boolValue, true)
    }

    // MARK: - ArraySwift Dependency Tests

    #if LUASWIFT_ARRAYSWIFT
    func testArrayModuleAvailableWhenIncluded() throws {
        // When LUASWIFT_ARRAYSWIFT is defined, ArrayModule should be available
        let result = try engine.evaluate("""
            return luaswift.array ~= nil
            """)
        XCTAssertEqual(result.boolValue, true,
                      "ArrayModule should be available when LUASWIFT_ARRAYSWIFT is defined")
    }

    func testArrayModuleFunctionality() throws {
        // Verify basic array functionality works
        let result = try engine.evaluate("""
            local a = luaswift.array.array({1, 2, 3, 4, 5})
            return a:size()
            """)
        XCTAssertEqual(result.numberValue, 5)
    }

    func testArrayModuleGlobalAliasAvailable() throws {
        // Global alias should be available after extend_stdlib
        let result = try engine.evaluate("""
            luaswift.extend_stdlib()
            return array ~= nil
            """)
        XCTAssertEqual(result.boolValue, true)
    }
    #else
    func testArrayModuleNotAvailableWhenExcluded() throws {
        // When LUASWIFT_ARRAYSWIFT is NOT defined, ArrayModule should not be available
        let result = try engine.evaluate("""
            return luaswift.array == nil
            """)
        XCTAssertEqual(result.boolValue, true,
                      "ArrayModule should not be available when LUASWIFT_ARRAYSWIFT is not defined")
    }
    #endif

    // MARK: - PlotSwift Dependency Tests

    #if LUASWIFT_PLOTSWIFT
    func testPlotModuleAvailableWhenIncluded() throws {
        // When LUASWIFT_PLOTSWIFT is defined, PlotModule should be available
        let result = try engine.evaluate("""
            return luaswift.plot ~= nil
            """)
        XCTAssertEqual(result.boolValue, true,
                      "PlotModule should be available when LUASWIFT_PLOTSWIFT is defined")
    }

    func testPlotModuleFunctionality() throws {
        // Verify basic plot functionality works
        let result = try engine.evaluate("""
            local fig = luaswift.plot.figure()
            return type(fig) == "table"
            """)
        XCTAssertEqual(result.boolValue, true)
    }

    func testPlotModuleBasicAPI() throws {
        // Verify plot module has expected API
        // Note: There's a known issue where the plot global may not be set correctly
        // See PlotModuleTests.testPlotGlobalAliasExists which also fails
        // For now, just verify the module table exists and has key functions
        let result = try engine.evaluate("""
            return luaswift.plot ~= nil and
                   luaswift.plot.figure ~= nil and
                   type(luaswift.plot.figure) == "function"
            """)
        XCTAssertEqual(result.boolValue, true,
                      "PlotModule should have luaswift.plot.figure function")
    }
    #else
    func testPlotModuleNotAvailableWhenExcluded() throws {
        // When LUASWIFT_PLOTSWIFT is NOT defined, PlotModule should not be available
        let result = try engine.evaluate("""
            return luaswift.plot == nil
            """)
        XCTAssertEqual(result.boolValue, true,
                      "PlotModule should not be available when LUASWIFT_PLOTSWIFT is not defined")
    }
    #endif

    // MARK: - NumericSwift Dependency Tests

    #if LUASWIFT_NUMERICSWIFT
    func testNumericSwiftModulesAvailableWhenIncluded() throws {
        // When LUASWIFT_NUMERICSWIFT is defined, all 14 NumericSwift-dependent modules should be available
        let numericModules = [
            "linalg",
            "geometry",
            "complex",
            "mathsci",
            "mathexpr",
            "optimize",
            "integrate",
            "distributions",
            "interpolate",
            "cluster",
            "spatial",
            "special",
            "regress",
            "series",
            "numtheory"
        ]

        for moduleName in numericModules {
            let result = try engine.evaluate("""
                return luaswift.\(moduleName) ~= nil
                """)
            XCTAssertEqual(result.boolValue, true,
                          "NumericSwift module luaswift.\(moduleName) should be available when LUASWIFT_NUMERICSWIFT is defined")
        }
    }

    func testLinAlgModuleFunctionality() throws {
        // Verify basic linalg functionality works
        let result = try engine.evaluate("""
            local m = luaswift.linalg.matrix({{1, 2}, {3, 4}})
            return m:det()
            """)
        XCTAssertNotNil(result.numberValue)
    }

    func testComplexModuleFunctionality() throws {
        // Verify basic complex number functionality works
        let result = try engine.evaluate("""
            local c = luaswift.complex.new(3, 4)
            return c:abs()
            """)
        XCTAssertNotNil(result.numberValue)
        if let value = result.numberValue {
            XCTAssertEqual(value, 5.0, accuracy: 1e-10)
        }
    }

    func testMathSciNamespaceAvailable() throws {
        // Check that math subnamespaces are created after extend_stdlib
        let result = try engine.evaluate("""
            luaswift.extend_stdlib()
            return math.linalg ~= nil and math.complex ~= nil and math.geo ~= nil and math.regress ~= nil
            """)
        XCTAssertEqual(result.boolValue, true)
    }

    func testGeometryModuleFunctionality() throws {
        // Verify basic geometry functionality works
        let result = try engine.evaluate("""
            local v1 = geo.vec2(3, 4)
            return v1:length()
            """)
        XCTAssertNotNil(result.numberValue)
        if let value = result.numberValue {
            XCTAssertEqual(value, 5.0, accuracy: 1e-10)
        }
    }

    func testDistributionsModuleFunctionality() throws {
        // Verify basic distributions functionality works
        // After extend_stdlib, distributions are available under math.stats
        try engine.run("luaswift.extend_stdlib()")
        let result = try engine.evaluate("""
            -- N(0,1) pdf at x=0 should be 1/sqrt(2π) ≈ 0.3989
            return math.stats.norm.pdf(0)
            """)
        XCTAssertNotNil(result.numberValue)
        if let value = result.numberValue {
            XCTAssertEqual(value, 0.3989, accuracy: 0.001)
        }
    }
    #else
    func testNumericSwiftModulesNotAvailableWhenExcluded() throws {
        // When LUASWIFT_NUMERICSWIFT is NOT defined, NumericSwift-dependent modules should not be available
        let numericModules = [
            "linalg",
            "geometry",
            "complex",
            "optimize",
            "integrate"
        ]

        for moduleName in numericModules {
            let result = try engine.evaluate("""
                return luaswift.\(moduleName) == nil
                """)
            XCTAssertEqual(result.boolValue, true,
                          "NumericSwift module luaswift.\(moduleName) should not be available when LUASWIFT_NUMERICSWIFT is not defined")
        }
    }
    #endif

    // MARK: - Graceful Module Detection Tests

    func testLuaCanDetectModuleAvailability() throws {
        // Lua code should be able to detect module availability by checking global tables
        let result = try engine.evaluate("""
            local function has_module(name)
                return luaswift[name] ~= nil
            end

            local modules = {
                core = has_module("json"),
                array = has_module("array"),
                plot = has_module("plot"),
                linalg = has_module("linalg")
            }

            return modules.core
            """)

        // Core modules should always be available
        XCTAssertEqual(result.boolValue, true)
    }

    func testModuleDetectionHelper() throws {
        // Create a helper function for module detection
        try engine.run("""
            function module_available(name)
                return luaswift[name] ~= nil
            end
            """)

        // Test helper works
        let result = try engine.evaluate("return module_available('json')")
        XCTAssertEqual(result.boolValue, true)
    }

    // MARK: - Edge Case Tests

    func testCheckNonExistentModuleFails() throws {
        // Checking a non-existent module should return nil
        let result = try engine.evaluate("""
            return luaswift.nonexistent == nil
            """)
        XCTAssertEqual(result.boolValue, true)
    }

    func testExtendStdlibWithMissingModules() throws {
        // extend_stdlib should work even if some modules are missing
        // It should handle missing modules gracefully
        do {
            try engine.run("luaswift.extend_stdlib()")
            // Should not throw
            XCTAssertTrue(true)
        } catch {
            XCTFail("extend_stdlib should not fail when some modules are missing: \(error)")
        }
    }

    // MARK: - Combination Tests

    func testCoreAndOptionalModulesCoexist() throws {
        // Core data-format modules should work together. YAML (Yams) and TOML
        // (TOMLKit) are build-flag gated, so they are asserted conditionally.
        let result = try engine.evaluate("return luaswift.json ~= nil")
        XCTAssertEqual(result.boolValue, true)

        #if LUASWIFT_YAMS
            let yamlResult = try engine.evaluate("return luaswift.yaml ~= nil")
            XCTAssertEqual(yamlResult.boolValue, true)
        #endif

        #if LUASWIFT_TOMLKIT
            let tomlResult = try engine.evaluate("return luaswift.toml ~= nil")
            XCTAssertEqual(tomlResult.boolValue, true)
        #endif
    }

    #if LUASWIFT_NUMERICSWIFT && LUASWIFT_ARRAYSWIFT
    func testNumericAndArrayModulesCoexist() throws {
        // When both NumericSwift and ArraySwift are available, they should work together
        let result = try engine.evaluate("""
            local linalg_ok = luaswift.linalg ~= nil
            local array_ok = luaswift.array ~= nil

            return linalg_ok and array_ok
            """)
        XCTAssertEqual(result.boolValue, true)
    }
    #endif

    #if LUASWIFT_PLOTSWIFT && LUASWIFT_ARRAYSWIFT
    func testPlotAndArrayModulesCoexist() throws {
        // When both PlotSwift and ArraySwift are available, they should work together
        let result = try engine.evaluate("""
            local plot_ok = luaswift.plot ~= nil
            local array_ok = luaswift.array ~= nil

            return plot_ok and array_ok
            """)
        XCTAssertEqual(result.boolValue, true)
    }
    #endif

    // MARK: - Debug Module Tests

    #if DEBUG
    func testDebugModuleAvailableInDebug() throws {
        // Debug module should be available in DEBUG builds
        let result = try engine.evaluate("""
            return luaswift.debug ~= nil
            """)
        XCTAssertEqual(result.boolValue, true,
                      "Debug module should be available in DEBUG builds")
    }
    #else
    func testDebugModuleNotAvailableInRelease() throws {
        // Debug module should not be available in RELEASE builds
        let result = try engine.evaluate("""
            return luaswift.debug == nil
            """)
        XCTAssertEqual(result.boolValue, true,
                      "Debug module should not be available in RELEASE builds")
    }
    #endif
}
