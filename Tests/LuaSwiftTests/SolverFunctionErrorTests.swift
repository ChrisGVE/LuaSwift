//
//  SolverFunctionErrorTests.swift
//  LuaSwiftTests
//
//  Created by Christian C. Berclaz on 2026-12-22.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//

#if LUASWIFT_NUMERICSWIFT
import XCTest
@testable import LuaSwift

/// `math.optimize` and `math.integrate` must report the errors of the functions
/// that a script passes to them (#37).
final class SolverFunctionErrorTests: XCTestCase {
    private var engine: LuaEngine!

    override func setUpWithError() throws {
        engine = try LuaEngine()
        try ModuleRegistry.install(in: engine)
        try engine.run("luaswift.extend_stdlib()")
    }

    /// Calls that use the function `f`; `one` is a valid function.
    private let scalarCalls = [
        "integrate.quad(f, 0, 1)",
        "integrate.dblquad(f, 0, 1, 0, 1)",
        "integrate.dblquad(one, 0, 1, f, 1)",
        "integrate.dblquad(one, 0, 1, 0, f)",
        "integrate.tplquad(f, 0, 1, 0, 1, 0, 1)",
        "integrate.tplquad(one, 0, 1, f, 1, 0, 1)",
        "integrate.tplquad(one, 0, 1, 0, f, 0, 1)",
        "integrate.tplquad(one, 0, 1, 0, 1, f, 1)",
        "integrate.tplquad(one, 0, 1, 0, 1, 0, f)",
        "integrate.fixed_quad(f, 0, 1)",
        "integrate.romberg(f, 0, 1)",
        "optimize.minimize_scalar(f, {bracket = {0, 4}})",
        "optimize.minimize_scalar(f, {method = 'golden', bracket = {0, 4}})",
        "optimize.root_scalar(f, {bracket = {0, 5}})",
        "optimize.root_scalar(f, {method = 'newton', x0 = 1})",
        "optimize.root_scalar(f, {method = 'secant', x0 = 1, x1 = 2})",
        "optimize.minimize(f, {1, 1})",
        "optimize.curve_fit(f, {1, 2, 3}, {1, 2, 3}, {1})"
    ]
    private let vectorCalls = [
        "integrate.solve_ivp(f, {0, 1}, {1})",
        "integrate.odeint(f, {1}, {0, 1})",
        "optimize.root(f, {1, 1})",
        "optimize.least_squares(f, {1, 1})",
        "optimize.least_squares(f, {1}, {bounds = {lower = {0}, upper = {2}}})"
    ]

    private func assertRaises(
        _ message: String, _ call: String, f: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try engine.run("""
            local function one() return 1 end
            local f = \(f)
            math.\(call)
            """), "\(call) with \(f)", file: file, line: line) { error in
            XCTAssertTrue("\(error)".contains(message), "\(call) raised: \(error)", file: file, line: line)
        }
    }

    func testAnErrorInTheFunctionReachesTheScript() {
        for call in scalarCalls + vectorCalls {
            assertRaises("broken model", call, f: "function() error('broken model') end")
        }
    }

    func testAReturnValueOfTheWrongTypeIsAnError() {
        for call in scalarCalls {
            assertRaises("must return a number", call, f: "function() end")
        }
        for call in vectorCalls {
            assertRaises("must return an array of numbers", call, f: "function() end")
            assertRaises("must return an array of numbers", call, f: "function() return {1, 'a'} end")
        }
    }

    func testAnErrorAfterSomeValidCallsReachesTheScript() {
        assertRaises("outside the domain", "integrate.quad(f, 0, 1)",
                     f: "function(x) if x < 0.1 then error('outside the domain') end return x end")
        assertRaises("outside the domain", "integrate.quad(f, 0, 1)", f: """
            function(x) if x < 0.1 then error('outside the domain') end return {re = x, im = x} end
            """)
        assertRaises("outside the domain", "optimize.curve_fit(f, {1, 2, 3}, {1, 2, 3}, {1})",
                     f: "function(x, a) if x > 2 then error('outside the domain') end return a * x end")
    }

    func testTheFunctionIsNotCalledAgainAfterAnError() throws {
        let calls = try engine.evaluate("""
            local calls = 0
            pcall(math.integrate.romberg, function() calls = calls + 1 error("stop") end, 0, 1)
            return calls
            """)
        XCTAssertEqual(calls.numberValue, 1)
    }

    func testAScriptCanStillCountAnErrorAsZero() throws {
        let value = try engine.evaluate("""
            return (math.integrate.quad(function(x)
                local ok, y = pcall(function() if x < 0.5 then error("undefined") end return 1 end)
                return ok and y or 0
            end, 0, 1))
            """)
        XCTAssertEqual(try XCTUnwrap(value.numberValue), 0.5, accuracy: 1e-3)
    }

    func testTheInstructionLimitStopsASolver() {
        engine.setInstructionLimit(100_000)
        XCTAssertThrowsError(try engine.run(
            "math.integrate.quad(function(x) while true do end end, 0, 1)")) { error in
            guard case LuaError.instructionLimitExceeded = error else {
                return XCTFail("Expected .instructionLimitExceeded, got \(error)")
            }
        }
    }
}
#endif
