//
//  MemoryLimitTests.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-01-09.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//

import XCTest
@testable import LuaSwift

/// Tests for memory limit enforcement in LuaEngine and Swift modules.
final class MemoryLimitTests: XCTestCase {

    // MARK: - Memory Limit Scope Documentation

    /// Documents that memoryLimit only applies to Swift module allocations, NOT Lua VM.
    ///
    /// Lua strings, tables, and other Lua-native objects can grow without bound
    /// even with memoryLimit set. Only Swift-backed modules (array, linalg, etc.)
    /// respect this limit via trackAllocation(). To bound Lua VM memory, set
    /// `vmMemoryLimit`, which installs a custom allocator — see
    /// VMMemoryLimitTests.swift for that side of the picture.
    func testMemoryLimitAppliesToSwiftModulesOnly() throws {
        // Set a very low memory limit (1KB)
        let engine = try LuaEngine(configuration: .init(
            sandboxed: true,
            packagePath: nil,
            memoryLimit: 1024
        ))

        // Lua table and string allocations are NOT limited
        // This should succeed even though we're creating more than 1KB of data
        XCTAssertNoThrow(try engine.evaluate("""
            local t = {}
            for i = 1, 1000 do
                t[i] = string.rep('x', 100)  -- 100KB+ of string data
            end
            return #t
        """))

        // Verify the allocated bytes tracker is still at 0 (Lua didn't track)
        XCTAssertEqual(engine.allocatedBytes, 0,
            "Lua VM allocations should not be tracked by memoryLimit")
    }

    // MARK: - LuaEngine Memory Tracking

    func testEngineMemoryTrackingProperties() throws {
        let engine = try LuaEngine()

        // Initially no memory allocated
        XCTAssertEqual(engine.allocatedBytes, 0)
    }

    func testEngineTrackAllocationWithNoLimit() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 0))

        // Should not throw when no limit
        XCTAssertNoThrow(try engine.trackAllocation(bytes: 1_000_000))
        XCTAssertEqual(engine.allocatedBytes, 1_000_000)
    }

    func testEngineTrackAllocationWithLimit() throws {
        // Set 1KB limit
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 1024))

        // Allocation under limit should succeed
        XCTAssertNoThrow(try engine.trackAllocation(bytes: 512))
        XCTAssertEqual(engine.allocatedBytes, 512)
    }

    func testEngineTrackAllocationExceedsLimit() throws {
        // Set 1KB limit
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 1024))

        // Allocation exceeding limit should throw
        XCTAssertThrowsError(try engine.trackAllocation(bytes: 2048)) { error in
            guard case LuaError.memoryError(let message) = error else {
                XCTFail("Expected memoryError")
                return
            }
            XCTAssertTrue(message.contains("Memory limit exceeded"))
        }
    }

    func testEngineMultipleAllocationsAccumulate() throws {
        // Set 1KB limit
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 1024))

        // First allocation
        try engine.trackAllocation(bytes: 400)
        XCTAssertEqual(engine.allocatedBytes, 400)

        // Second allocation
        try engine.trackAllocation(bytes: 400)
        XCTAssertEqual(engine.allocatedBytes, 800)

        // Third allocation should fail (exceeds limit)
        XCTAssertThrowsError(try engine.trackAllocation(bytes: 400)) { error in
            guard case LuaError.memoryError = error else {
                XCTFail("Expected memoryError")
                return
            }
        }

        // Allocated bytes should not have increased
        XCTAssertEqual(engine.allocatedBytes, 800)
    }

    func testEngineDeallocationTracking() throws {
        let engine = try LuaEngine()

        try engine.trackAllocation(bytes: 1000)
        XCTAssertEqual(engine.allocatedBytes, 1000)

        engine.trackDeallocation(bytes: 400)
        XCTAssertEqual(engine.allocatedBytes, 600)

        // Deallocation should not go below zero
        engine.trackDeallocation(bytes: 1000)
        XCTAssertEqual(engine.allocatedBytes, 0)
    }

    func testEngineResetMemoryTracker() throws {
        let engine = try LuaEngine()

        try engine.trackAllocation(bytes: 5000)
        XCTAssertEqual(engine.allocatedBytes, 5000)

        engine.resetMemoryTracker()
        XCTAssertEqual(engine.allocatedBytes, 0)
    }

    // MARK: - Config Hardening (#25, CR-026/028)

    /// `LuaEngineConfiguration()` with no arguments equals `.default`
    /// (all init parameters are defaulted).
    func testConfigurationDefaultInitMatchesDefault() {
        let bare = LuaEngineConfiguration()
        XCTAssertEqual(bare.sandboxed, true)
        XCTAssertNil(bare.packagePath)
        XCTAssertEqual(bare.memoryLimit, 0)
        XCTAssertEqual(bare.vmMemoryLimit, 0)

        let def = LuaEngineConfiguration.default
        XCTAssertEqual(bare.sandboxed, def.sandboxed)
        XCTAssertEqual(bare.memoryLimit, def.memoryLimit)
        XCTAssertEqual(bare.vmMemoryLimit, def.vmMemoryLimit)
    }

    /// A single overriding parameter leaves the rest at their defaults.
    func testConfigurationPartialOverride() {
        let config = LuaEngineConfiguration(memoryLimit: 4096)
        XCTAssertEqual(config.sandboxed, true)
        XCTAssertNil(config.packagePath)
        XCTAssertEqual(config.memoryLimit, 4096)
        XCTAssertEqual(config.vmMemoryLimit, 0)
    }

    /// A byte count that would overflow the running total surfaces as a
    /// `memoryError` rather than wrapping to a small/negative total that would
    /// silently defeat the limit (overflow-safe accumulation).
    func testTrackAllocationOverflowThrows() throws {
        let engine = try LuaEngine()  // no limit configured

        // Push the running total near Int.max, then add enough to overflow.
        try engine.trackAllocation(bytes: Int.max - 10)
        XCTAssertThrowsError(try engine.trackAllocation(bytes: 100)) { error in
            guard case LuaError.memoryError = error else {
                return XCTFail("Expected .memoryError on overflow, got \(error)")
            }
        }
        // The failed allocation must not have mutated the total.
        XCTAssertEqual(engine.allocatedBytes, Int.max - 10)
    }

    /// A zero-byte allocation is valid and a no-op against any limit.
    func testTrackAllocationZeroBytes() throws {
        let engine = try LuaEngine(configuration: LuaEngineConfiguration(memoryLimit: 100))
        XCTAssertNoThrow(try engine.trackAllocation(bytes: 0))
        XCTAssertEqual(engine.allocatedBytes, 0)
    }

    // MARK: - ArrayModule Memory Tracking

    #if LUASWIFT_ARRAYSWIFT
    func testArrayZerosRespectsMemoryLimit() throws {
        // Each Double is 8 bytes. 100 doubles = 800 bytes.
        // Set limit to 400 bytes (50 doubles max)
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try ArrayModule.install(in: engine)

        // Creating array of 100 elements (800 bytes) should fail
        XCTAssertThrowsError(try engine.run("luaswift.array.zeros({100})")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"), "Error: \(failure.message)")
        }
    }

    func testArrayZerosSucceedsUnderLimit() throws {
        // 10 doubles = 80 bytes, set limit to 200 bytes
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 200))
        try ArrayModule.install(in: engine)

        // Creating array of 10 elements should succeed
        let result = try engine.evaluate("""
            local a = luaswift.array.zeros({10})
            return a:size()
        """)

        XCTAssertEqual(result.numberValue, 10)
    }

    func testArrayOnesRespectsMemoryLimit() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try ArrayModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("luaswift.array.ones({100})")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }

    func testArrayFullRespectsMemoryLimit() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try ArrayModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("luaswift.array.full({100}, 3.14)")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }

    func testArrayLinspaceRespectsMemoryLimit() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try ArrayModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("luaswift.array.linspace(0, 1, 100)")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }

    func testArrayRandRespectsMemoryLimit() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try ArrayModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("luaswift.array.random.rand({100})")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }

    func testArrayEyeRespectsMemoryLimit() throws {
        // 10x10 = 100 doubles = 800 bytes
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try ArrayModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("luaswift.array.eye(10)")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }
    #endif  // LUASWIFT_ARRAYSWIFT

    // MARK: - LinAlgModule Memory Tracking

    #if LUASWIFT_NUMERICSWIFT
    func testLinalgZerosRespectsMemoryLimit() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try LinAlgModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("luaswift.linalg.zeros(10, 10)")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }

    func testLinalgOnesRespectsMemoryLimit() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try LinAlgModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("luaswift.linalg.ones(10, 10)")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }

    func testLinalgEyeRespectsMemoryLimit() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try LinAlgModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("luaswift.linalg.eye(10)")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }

    func testLinalgDiagRespectsMemoryLimit() throws {
        // Creating 20x20 matrix from 20 element vector = 400 doubles = 3200 bytes
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 1600))
        try LinAlgModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("""
            local v = {1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20}
            luaswift.linalg.diag(v)
        """)) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }

    func testLinalgLinspaceRespectsMemoryLimit() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 400))
        try LinAlgModule.install(in: engine)

        XCTAssertThrowsError(try engine.run("luaswift.linalg.linspace(0, 1, 100)")) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }
    #endif  // LUASWIFT_NUMERICSWIFT

    // MARK: - Multiple Operations

    #if LUASWIFT_ARRAYSWIFT
    func testMultipleArrayOperationsRespectCumulativeLimit() throws {
        // Each 10-element array is 80 bytes
        // Set limit to allow 2 arrays but not 3
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 200))
        try ArrayModule.install(in: engine)

        // First two arrays should succeed
        let result = try engine.evaluate("""
            local a = luaswift.array.zeros({10})  -- 80 bytes
            local b = luaswift.array.ones({10})   -- 80 bytes (total 160)
            return a:size() + b:size()
        """)

        XCTAssertEqual(result.numberValue, 20)

        // Third array should fail
        XCTAssertThrowsError(try engine.run("""
            luaswift.array.zeros({10})  -- Would exceed 200 byte limit
        """)) { error in
            guard case LuaError.runtimeFailure(let failure) = error else {
                XCTFail("Expected runtimeFailure, got \(error)")
                return
            }
            XCTAssertTrue(failure.message.contains("Memory limit exceeded"))
        }
    }

    func testNoMemoryLimitAllowsLargeAllocations() throws {
        // Default configuration has no limit
        let engine = try LuaEngine()
        try ArrayModule.install(in: engine)

        // Large array should succeed
        let result = try engine.evaluate("""
            local a = luaswift.array.zeros({1000, 100})  -- 100,000 elements = 800KB
            return a:size()
        """)

        XCTAssertEqual(result.numberValue, 100_000)
    }
    #endif  // LUASWIFT_ARRAYSWIFT

    // MARK: - Memory Tracking State

    #if LUASWIFT_ARRAYSWIFT
    func testAllocatedBytesIsTrackedCorrectly() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 10000))
        try ArrayModule.install(in: engine)

        // Initial state
        XCTAssertEqual(engine.allocatedBytes, 0)

        // After creating array
        try engine.run("""
            test_arr = luaswift.array.zeros({100})  -- 800 bytes
        """)

        XCTAssertEqual(engine.allocatedBytes, 800)
    }

    func testResetTrackerAllowsNewAllocations() throws {
        let engine = try LuaEngine(configuration: .init(sandboxed: true, packagePath: nil, memoryLimit: 500))
        try ArrayModule.install(in: engine)

        // Fill up to limit
        try engine.run("""
            local a = luaswift.array.zeros({50})  -- 400 bytes
        """)

        // Reset tracker
        engine.resetMemoryTracker()
        XCTAssertEqual(engine.allocatedBytes, 0)

        // New allocation should succeed
        let result = try engine.evaluate("""
            local b = luaswift.array.zeros({50})
            return b:size()
        """)

        XCTAssertEqual(result.numberValue, 50)
    }
    #endif  // LUASWIFT_ARRAYSWIFT
}
