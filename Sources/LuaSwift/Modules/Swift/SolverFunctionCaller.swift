//
//  SolverFunctionCaller.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-12-22.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Location: Sources/LuaSwift/Modules/Swift/SolverFunctionCaller.swift
//
//  Context: Shared by OptimizeModule and IntegrateModule, which hand the
//  functions of a script to the solvers of NumericSwift.
//

#if LUASWIFT_NUMERICSWIFT
import Foundation

/// Lets a NumericSwift solver, which takes closures that cannot throw, call the
/// Lua functions of a script without hiding their errors (#37).
///
/// The first error is kept, and ``result(of:)`` throws it once the solver returns.
/// Until then every call answers zero without running Lua again: the solver's result
/// is discarded anyway, and another Lua call would clear a pending cancellation.
///
/// Use one instance for each call of a module function.
internal final class SolverFunctionCaller {
    private let engine: LuaEngine
    private var firstError: Error?

    init(engine: LuaEngine) {
        self.engine = engine
    }

    /// Run a solver that uses the closures of this caller.
    /// - Throws: The first error that one of the Lua functions raised.
    func result<Result>(of solve: () -> Result) throws -> Result {
        let result = solve()
        if let firstError { throw firstError }
        return result
    }

    /// Call the function and convert its return value; zero after an error.
    func number(_ ref: Int32, _ args: [LuaValue], convert: (LuaValue) -> Double?) -> Double {
        value(ref, args, expected: "a number", convert: convert) ?? 0
    }

    /// Call a function that returns a number.
    func number(_ ref: Int32, _ args: [Double]) -> Double {
        number(ref, args.map { .number($0) }) { $0.numberValue }
    }

    /// Call a function that returns an array of numbers.
    /// - Parameter fallbackCount: The number of zeros to return after an error.
    func vector(_ ref: Int32, _ args: [LuaValue], fallbackCount: Int) -> [Double] {
        value(ref, args, expected: "an array of numbers") { result in
            guard let elements = result.arrayValue else { return nil }
            let numbers = elements.compactMap { $0.numberValue }
            return numbers.count == elements.count ? numbers : nil
        } ?? [Double](repeating: 0, count: fallbackCount)
    }

    private func value<Value>(
        _ ref: Int32, _ args: [LuaValue], expected: String, convert: (LuaValue) -> Value?
    ) -> Value? {
        guard firstError == nil else { return nil }
        do {
            guard let value = convert(try engine.callLuaFunction(ref: ref, args: args)) else {
                throw LuaError.runtimeError("the function must return \(expected)")
            }
            return value
        } catch {
            firstError = error
            return nil
        }
    }
}

#endif  // LUASWIFT_NUMERICSWIFT
