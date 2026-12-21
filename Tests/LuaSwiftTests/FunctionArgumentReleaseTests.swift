//
//  FunctionArgumentReleaseTests.swift
//  LuaSwiftTests
//
//  Created by Christian C. Berclaz on 2026-12-22.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//

import XCTest
@testable import LuaSwift

/// The modules must not keep the Lua functions that a script passes to them.
final class FunctionArgumentReleaseTests: XCTestCase {

    /// Run `call`, which may use the function `f`, and tell whether `f` can be
    /// garbage collected afterwards.
    private func isCollected(after call: String, in engine: LuaEngine) throws -> Bool? {
        try engine.evaluate("""
            local weak = setmetatable({}, {__mode = "v"})
            do
                local offset = 1  -- an upvalue, so that Lua creates a new function
                local f = function(x) return type(x) == "table" and {x[1] - offset} or x - offset end
                weak[1] = f
                \(call)
            end
            collectgarbage()
            collectgarbage()
            return weak[1] == nil
            """).boolValue
    }

    func testArgumentsAreReleasedAtAnyDepthAndAfterAnError() throws {
        let engine = try LuaEngine()
        engine.registerFunctionReleasingArguments(name: "use") { _ in .nil }
        engine.registerFunctionReleasingArguments(name: "fail") { _ in
            throw LuaError.callbackError("rejected")
        }
        for call in ["use(f)", "use(1, {f})", "use({a = {b = f}})", "pcall(fail, f)"] {
            XCTAssertEqual(try isCollected(after: call, in: engine), true, call)
        }
    }

    func testTheCheckDetectsAKeptFunction() throws {
        let engine = try LuaEngine()
        engine.registerFunction(name: "keep") { _ in .nil }
        XCTAssertEqual(try isCollected(after: "keep(f)", in: engine), false)
    }

    #if LUASWIFT_NUMERICSWIFT
    func testNumericModulesReleaseTheFunctionsOfTheCaller() throws {
        let engine = try LuaEngine()
        try ModuleRegistry.install(in: engine)
        try engine.run("luaswift.extend_stdlib()")
        let calls = [
            "math.integrate.quad(f, 0, 1)",
            "math.integrate.romberg(f, 0, 1)",
            "math.optimize.minimize_scalar(f, {bracket = {0, 4}})",
            "math.optimize.root_scalar(f, {bracket = {0, 5}})",
            "math.optimize.least_squares(f, {0})",
            "math.optimize.least_squares(function(p) return {p[1]} end, {0}, {jac = function(p) return {f(p)} end})"
        ]
        for call in calls {
            XCTAssertEqual(try isCollected(after: call, in: engine), true, call)
        }
    }
    #endif
}
