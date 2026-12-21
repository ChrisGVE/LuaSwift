//
//  OptimizeModule.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-01-06.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//

#if LUASWIFT_NUMERICSWIFT
import Foundation
import NumericSwift

/// Swift-backed optimization module for LuaSwift.
///
/// Provides numerical optimization functions including scalar minimization,
/// root finding, and multivariate optimization. All algorithms implemented
/// in NumericSwift library, with thin Lua bindings here.
///
/// ## Lua API
///
/// ```lua
/// luaswift.extend_stdlib()
///
/// -- Scalar minimization (Golden section / Brent's method)
/// local result = math.optimize.minimize_scalar(function(x) return (x-2)^2 end, {bracket={0,4}})
/// print(result.x, result.fun, result.success)
///
/// -- Root finding (scalar) - Bisection, Newton, Secant methods
/// local result = math.optimize.root_scalar(function(x) return x^2 - 4 end, {bracket={0,5}})
/// print(result.root, result.converged)
///
/// -- Multivariate minimization (Nelder-Mead)
/// local result = math.optimize.minimize(
///     function(x) return (x[1]-1)^2 + (x[2]-2)^2 end,
///     {0, 0}
/// )
/// print(result.x[1], result.x[2], result.fun)
/// ```
public struct OptimizeModule: LuaSwiftModule {
    /// The module's stable identifier (see ``LuaSwiftModule/moduleName``).
    public static let moduleName = "OptimizeModule"


    // MARK: - Registration

    /// Register the optimization module with a LuaEngine.
    /// - Throws: An error if the module's Lua setup code fails to run.
    public static func install(in engine: LuaEngine) throws {
        // Register Swift callbacks
        engine.registerFunctionReleasingArguments(name: "_luaswift_optimize_minimize_scalar", callback: makeMinimizeScalarCallback(engine))
        engine.registerFunctionReleasingArguments(name: "_luaswift_optimize_root_scalar", callback: makeRootScalarCallback(engine))
        engine.registerFunctionReleasingArguments(name: "_luaswift_optimize_minimize", callback: makeMinimizeCallback(engine))
        engine.registerFunctionReleasingArguments(name: "_luaswift_optimize_root", callback: makeRootCallback(engine))
        engine.registerFunctionReleasingArguments(name: "_luaswift_optimize_least_squares", callback: makeLeastSquaresCallback(engine))
        engine.registerFunctionReleasingArguments(name: "_luaswift_optimize_curve_fit", callback: makeCurveFitCallback(engine))

        // Set up Lua namespace
        try engine.run("""
            if not luaswift then luaswift = {} end
            if not luaswift.optimize then luaswift.optimize = {} end

            local optimize = luaswift.optimize

            -- minimize_scalar: Scalar function minimization
            function optimize.minimize_scalar(func, options)
                options = options or {}
                local result = _luaswift_optimize_minimize_scalar(func,
                    options.method or "brent",
                    options.bracket and options.bracket[1],
                    options.bracket and options.bracket[2],
                    options.xtol or 1e-8,
                    options.maxiter or 500)
                return result
            end

            -- root_scalar: Scalar root finding
            function optimize.root_scalar(func, options)
                options = options or {}
                local result = _luaswift_optimize_root_scalar(func,
                    options.method or "bisect",
                    options.bracket and options.bracket[1],
                    options.bracket and options.bracket[2],
                    options.x0,
                    options.x1,
                    options.xtol or 1e-8,
                    options.maxiter or 100)
                return result
            end

            -- minimize: Multivariate minimization
            function optimize.minimize(func, x0, options)
                options = options or {}
                local result = _luaswift_optimize_minimize(func, x0,
                    options.method or "Nelder-Mead",
                    options.xtol or 1e-8,
                    options.ftol or 1e-8,
                    options.maxiter)
                return result
            end

            -- root: Multivariate root finding
            function optimize.root(func, x0, options)
                options = options or {}
                local result = _luaswift_optimize_root(func, x0,
                    options.method or "hybr",
                    options.tol or 1e-8,
                    options.maxiter or 100)
                return result
            end

            -- least_squares: Nonlinear least squares with optional bounds
            function optimize.least_squares(residuals, x0, options)
                options = options or {}
                local lower = options.bounds and options.bounds.lower
                local upper = options.bounds and options.bounds.upper
                local result = _luaswift_optimize_least_squares(residuals, x0,
                    options.ftol or 1e-8,
                    options.xtol or 1e-8,
                    options.maxiter or 100,
                    lower,
                    upper,
                    options.jac)
                return result
            end

            -- curve_fit: Fit function to data
            -- Supports both f(x, params) and f(x, a, b, c, ...) calling conventions
            function optimize.curve_fit(func, xdata, ydata, p0, options)
                options = options or {}
                -- Lua 5.1 compatibility: unpack vs table.unpack
                local unpack_func = table.unpack or unpack
                -- Wrap function to support expanded form: f(x, a, b, c) -> f(x, params)
                local wrapped_func = function(x, params)
                    -- Try expanded form first (f(x, a, b, c, ...))
                    local success, result = pcall(function()
                        return func(x, unpack_func(params))
                    end)
                    if success then
                        return result
                    end
                    -- Fall back to array form (f(x, params))
                    return func(x, params)
                end
                local result = _luaswift_optimize_curve_fit(wrapped_func, xdata, ydata, p0,
                    options.ftol or 1e-8,
                    options.xtol or 1e-8,
                    options.maxiter or 100)
                -- Unpack array: [popt, pcov, info]
                return result[1], result[2], result[3]
            end

            -- Also update math.optimize if it exists
            if math then
                if not math.optimize then math.optimize = {} end
                for k, v in pairs(optimize) do
                    math.optimize[k] = v
                end
            end
            """)
    }

    /// Deprecated alias for ``install(in:)`` that swallows setup failures.
    ///
    /// - Parameter engine: The Lua engine to register with
    @available(*, deprecated, message: "Use install(in:) which surfaces setup failures; register(in:) swallows them.", renamed: "install(in:)")
    public static func register(in engine: LuaEngine) {
        do { try install(in: engine) } catch {
            #if DEBUG
                print("[LuaSwift] OptimizeModule setup failed: \(error)")
            #endif
        }
    }

    // MARK: - Lua Callbacks

    /// Helper to create a Swift closure from a Lua function reference (1D)
    private static func makeLuaFunction1D(_ engine: LuaEngine, _ funcRef: Int32) -> (Double) -> Double {
        return { x in
            do {
                let result = try engine.callLuaFunction(ref: funcRef, args: [.number(x)])
                return result.numberValue ?? 0
            } catch {
                return 0
            }
        }
    }

    /// Helper to create a Swift closure from a Lua function reference (nD)
    private static func makeLuaFunctionND(_ engine: LuaEngine, _ funcRef: Int32) -> ([Double]) -> Double {
        return { x in
            do {
                let xLua = LuaValue.array(x.map { .number($0) })
                let result = try engine.callLuaFunction(ref: funcRef, args: [xLua])
                return result.numberValue ?? 0
            } catch {
                return 0
            }
        }
    }

    /// Helper to create a Swift closure from a Lua function reference (vector-valued)
    private static func makeLuaFunctionVector(_ engine: LuaEngine, _ funcRef: Int32) -> ([Double]) -> [Double] {
        return { x in
            do {
                let xLua = LuaValue.array(x.map { .number($0) })
                let result = try engine.callLuaFunction(ref: funcRef, args: [xLua])
                if let arr = result.arrayValue {
                    return arr.compactMap { $0.numberValue }
                }
                return x
            } catch {
                return x
            }
        }
    }

    /// Factory function for minimize_scalar callback
    private static func makeMinimizeScalarCallback(_ engine: LuaEngine) -> ([LuaValue]) throws -> LuaValue {
        return { args in
            guard args.count >= 1,
                  case .luaFunction(let funcRef) = args[0] else {
                throw LuaError.runtimeError("minimize_scalar: expected function")
            }

            let method = args.count > 1 ? args[1].stringValue ?? "brent" : "brent"
            let a = args.count > 2 ? args[2].numberValue ?? -10 : -10
            let b = args.count > 3 ? args[3].numberValue ?? 10 : 10
            let xtol = args.count > 4 ? args[4].numberValue ?? optimDefaultXTol : optimDefaultXTol
            let maxiter = args.count > 5 ? Int(args[5].numberValue ?? Double(optimDefaultMaxIter)) : optimDefaultMaxIter

            let f = makeLuaFunction1D(engine, funcRef)
            let result: MinimizeScalarResult

            if method.lowercased() == "golden" {
                result = NumericSwift.goldenSection(f, a: a, b: b, xtol: xtol, maxiter: maxiter)
            } else {
                result = NumericSwift.brent(f, a: a, b: b, xtol: xtol, maxiter: maxiter)
            }

            return .table([
                "x": .number(result.x),
                "fun": .number(result.fun),
                "nfev": .number(Double(result.nfev)),
                "nit": .number(Double(result.nit)),
                "success": .bool(result.success),
                "message": .string(result.message)
            ])
        }
    }

    /// Factory function for root_scalar callback
    private static func makeRootScalarCallback(_ engine: LuaEngine) -> ([LuaValue]) throws -> LuaValue {
        return { args in
            guard args.count >= 1,
                  case .luaFunction(let funcRef) = args[0] else {
                throw LuaError.runtimeError("root_scalar: expected function")
            }

            let method = args.count > 1 ? args[1].stringValue ?? "bisect" : "bisect"
            let a = args.count > 2 ? args[2].numberValue : nil
            let b = args.count > 3 ? args[3].numberValue : nil
            let x0 = args.count > 4 ? args[4].numberValue : nil
            let x1 = args.count > 5 ? args[5].numberValue : nil
            let xtol = args.count > 6 ? args[6].numberValue ?? optimDefaultXTol : optimDefaultXTol
            let maxiter = args.count > 7 ? Int(args[7].numberValue ?? 100) : 100

            let f = makeLuaFunction1D(engine, funcRef)
            let result: RootScalarResult

            switch method.lowercased() {
            case "bisect", "brentq":
                guard let aVal = a, let bVal = b else {
                    throw LuaError.runtimeError("bisect requires bracket=[a,b]")
                }
                result = NumericSwift.bisect(f, a: aVal, b: bVal, xtol: xtol, maxiter: maxiter)
            case "newton":
                guard let x0Val = x0 else {
                    throw LuaError.runtimeError("newton requires x0")
                }
                result = NumericSwift.newton(f, x0: x0Val, xtol: xtol, maxiter: maxiter)
            case "secant":
                guard let x0Val = x0 else {
                    throw LuaError.runtimeError("secant requires x0")
                }
                result = NumericSwift.secant(f, x0: x0Val, x1: x1, xtol: xtol, maxiter: maxiter)
            default:
                // Default to bisect if bracket provided, newton if x0 provided
                if let aVal = a, let bVal = b {
                    result = NumericSwift.bisect(f, a: aVal, b: bVal, xtol: xtol, maxiter: maxiter)
                } else if let x0Val = x0 {
                    result = NumericSwift.newton(f, x0: x0Val, xtol: xtol, maxiter: maxiter)
                } else {
                    throw LuaError.runtimeError("root_scalar requires either bracket or x0")
                }
            }

            return .table([
                "root": .number(result.root),
                "iterations": .number(Double(result.iterations)),
                "function_calls": .number(Double(result.functionCalls)),
                "converged": .bool(result.converged),
                "message": .string(result.flag),
                "flag": .string(result.flag)  // Keep for compatibility
            ])
        }
    }

    /// Factory function for minimize callback
    private static func makeMinimizeCallback(_ engine: LuaEngine) -> ([LuaValue]) throws -> LuaValue {
        return { args in
            guard args.count >= 2,
                  case .luaFunction(let funcRef) = args[0],
                  let x0Table = args[1].arrayValue else {
                throw LuaError.runtimeError("minimize: expected function and x0 array")
            }

            let x0 = x0Table.compactMap { $0.numberValue }
            guard !x0.isEmpty else {
                throw LuaError.runtimeError("minimize: x0 must be non-empty")
            }

            let xtol = args.count > 3 ? args[3].numberValue ?? optimDefaultXTol : optimDefaultXTol
            let ftol = args.count > 4 ? args[4].numberValue ?? optimDefaultFTol : optimDefaultFTol
            let maxiter = args.count > 5 ? (args[5].isNil ? nil : Int(args[5].numberValue ?? 0)) : nil

            let f = makeLuaFunctionND(engine, funcRef)
            let result = NumericSwift.nelderMead(f, x0: x0, xtol: xtol, ftol: ftol, maxiter: maxiter)

            return .table([
                "x": .array(result.x.map { .number($0) }),
                "fun": .number(result.fun),
                "nfev": .number(Double(result.nfev)),
                "nit": .number(Double(result.nit)),
                "success": .bool(result.success),
                "message": .string(result.message)
            ])
        }
    }

    /// Factory function for root callback
    private static func makeRootCallback(_ engine: LuaEngine) -> ([LuaValue]) throws -> LuaValue {
        return { args in
            guard args.count >= 2,
                  case .luaFunction(let funcRef) = args[0],
                  let x0Table = args[1].arrayValue else {
                throw LuaError.runtimeError("root: expected function and x0 array")
            }

            let x0 = x0Table.compactMap { $0.numberValue }
            guard !x0.isEmpty else {
                throw LuaError.runtimeError("root: x0 must be non-empty")
            }

            let tol = args.count > 3 ? args[3].numberValue ?? optimDefaultXTol : optimDefaultXTol
            let maxiter = args.count > 4 ? Int(args[4].numberValue ?? Double(optimDefaultMaxIter)) : optimDefaultMaxIter

            let f = makeLuaFunctionVector(engine, funcRef)
            let result = NumericSwift.newtonMulti(f, x0: x0, tol: tol, maxiter: maxiter)

            return .table([
                "x": .array(result.x.map { .number($0) }),
                "fun": .array(result.fun.map { .number($0) }),
                "success": .bool(result.success),
                "message": .string(result.message),
                "nfev": .number(Double(result.nfev)),
                "nit": .number(Double(result.nit))
            ])
        }
    }

    /// Factory function for least_squares callback
    private static func makeLeastSquaresCallback(_ engine: LuaEngine) -> ([LuaValue]) throws -> LuaValue {
        return { args in
            guard args.count >= 2,
                  case .luaFunction(let funcRef) = args[0],
                  let x0Table = args[1].arrayValue else {
                throw LuaError.runtimeError("least_squares: expected residuals function and x0 array")
            }

            let x0 = x0Table.compactMap { $0.numberValue }
            guard !x0.isEmpty else {
                throw LuaError.runtimeError("least_squares: x0 must be non-empty")
            }

            let ftol = args.count > 2 ? args[2].numberValue ?? 1e-8 : 1e-8
            let xtol = args.count > 3 ? args[3].numberValue ?? 1e-8 : 1e-8
            let maxiter = args.count > 4 ? Int(args[4].numberValue ?? 100) : 100

            // Parse optional bounds
            var bounds: (lower: [Double], upper: [Double])?

            if args.count > 5, let lowerTable = args[5].arrayValue,
               args.count > 6, let upperTable = args[6].arrayValue {
                let lower = lowerTable.compactMap { $0.numberValue }
                let upper = upperTable.compactMap { $0.numberValue }
                if lower.count != x0.count {
                    throw LuaError.runtimeError("least_squares: lower bounds must have same length as x0")
                }
                if upper.count != x0.count {
                    throw LuaError.runtimeError("least_squares: upper bounds must have same length as x0")
                }
                bounds = (lower: lower, upper: upper)
            }

            let jacobianRef = try jacobianFunctionReference(args.count > 7 ? args[7] : .nil)

            let residuals = makeLuaFunctionVector(engine, funcRef)

            // Use NumericSwift's native bounds support (Projected Levenberg-Marquardt)
            let result = NumericSwift.leastSquares(residuals, x0: x0, bounds: bounds, ftol: ftol, xtol: xtol, maxiter: maxiter)

            // The solver does not return its Jacobian, so evaluate it at the solution.
            let jacobian: [[Double]]
            var nfev = result.nfev
            if let jacobianRef {
                jacobian = try callJacobianFunction(
                    engine, jacobianRef, at: result.x, residualCount: result.fun.count)
            } else {
                jacobian = finiteDifferenceJacobian(
                    engine, funcRef, at: result.x, residualCount: result.fun.count)
                nfev += 2 * result.x.count
            }

            return .table([
                "x": .array(result.x.map { .number($0) }),
                "cost": .number(result.cost),
                "fun": .array(result.fun.map { .number($0) }),
                "jac": .array(jacobian.map { row in .array(row.map { .number($0) }) }),
                "nfev": .number(Double(nfev)),
                "njev": .number(Double(result.njev + 1)),
                "success": .bool(result.success),
                "message": .string(result.message)
            ])
        }
    }

    // MARK: - Jacobian of least_squares

    /// Relative step of the finite differences, the same as in NumericSwift's solver.
    private static let finiteDifferenceStepScale = Double.ulpOfOne.squareRoot()

    /// The reference of the caller's `jac` option, or nil when the option is absent.
    private static func jacobianFunctionReference(_ option: LuaValue) throws -> Int32? {
        switch option {
        case .nil: return nil
        case .luaFunction(let ref): return ref
        default: throw LuaError.runtimeError("least_squares: jac must be a function")
        }
    }

    /// Evaluate the caller's Jacobian function at `x`.
    /// - Returns: One row per residual, one column per parameter.
    /// - Throws: The error the function raises, or an error if its result does not
    ///   have that shape.
    private static func callJacobianFunction(
        _ engine: LuaEngine, _ jacobianRef: Int32, at x: [Double], residualCount: Int
    ) throws -> [[Double]] {
        let value = try engine.callLuaFunction(ref: jacobianRef, args: [.array(x.map { .number($0) })])
        let rows = (value.arrayValue ?? []).map { row in
            (row.arrayValue ?? []).compactMap { $0.numberValue }
        }
        guard rows.count == residualCount, rows.allSatisfy({ $0.count == x.count }) else {
            throw LuaError.runtimeError(
                "least_squares: jac must return a \(residualCount) x \(x.count) array of numbers "
                    + "(one row per residual, one column per parameter)")
        }
        return rows
    }

    /// Approximate the Jacobian of the residuals at `x` with central differences.
    ///
    /// A column is NaN when the residuals next to `x` cannot be evaluated: the
    /// function raises an error there, or returns a different number of residuals.
    /// - Returns: One row per residual, one column per parameter.
    private static func finiteDifferenceJacobian(
        _ engine: LuaEngine, _ residualsRef: Int32, at x: [Double], residualCount: Int
    ) -> [[Double]] {
        func residuals(shifting parameter: Int, by step: Double) -> [Double]? {
            var shifted = x
            shifted[parameter] += step
            let args = [LuaValue.array(shifted.map { .number($0) })]
            let value = try? engine.callLuaFunction(ref: residualsRef, args: args)
            let numbers = value?.arrayValue?.compactMap { $0.numberValue }
            return numbers?.count == residualCount ? numbers : nil
        }

        var jacobian = [[Double]](
            repeating: [Double](repeating: .nan, count: x.count), count: residualCount)
        for column in x.indices {
            let step = finiteDifferenceStepScale * max(1, abs(x[column]))
            let above = residuals(shifting: column, by: step)
            let below = residuals(shifting: column, by: -step)
            guard let above, let below else { continue }
            for row in 0..<residualCount {
                jacobian[row][column] = (above[row] - below[row]) / (2 * step)
            }
        }
        return jacobian
    }

    /// Factory function for curve_fit callback
    private static func makeCurveFitCallback(_ engine: LuaEngine) -> ([LuaValue]) throws -> LuaValue {
        return { args in
            guard args.count >= 4,
                  case .luaFunction(let funcRef) = args[0],
                  let xdataTable = args[1].arrayValue,
                  let ydataTable = args[2].arrayValue,
                  let p0Table = args[3].arrayValue else {
                throw LuaError.runtimeError("curve_fit: expected func, xdata, ydata, p0")
            }

            let xdata = xdataTable.compactMap { $0.numberValue }
            let ydata = ydataTable.compactMap { $0.numberValue }
            let p0 = p0Table.compactMap { $0.numberValue }

            guard !xdata.isEmpty, !ydata.isEmpty, !p0.isEmpty else {
                throw LuaError.runtimeError("curve_fit: arrays must be non-empty")
            }
            guard xdata.count == ydata.count else {
                throw LuaError.runtimeError("curve_fit: xdata and ydata must have same length")
            }

            let ftol = args.count > 4 ? args[4].numberValue ?? 1e-8 : 1e-8
            let xtol = args.count > 5 ? args[5].numberValue ?? 1e-8 : 1e-8
            let maxiter = args.count > 6 ? Int(args[6].numberValue ?? 100) : 100

            // Create model function that calls Lua: f(params, x) -> y
            let modelFunc: ([Double], Double) -> Double = { params, x in
                do {
                    let paramsLua = LuaValue.array(params.map { .number($0) })
                    // Lua function expects (x, params) - x first, then params array
                    let result = try engine.callLuaFunction(ref: funcRef, args: [.number(x), paramsLua])
                    return result.numberValue ?? 0
                } catch {
                    return 0
                }
            }

            let (popt, pcov, info) = NumericSwift.curveFit(modelFunc, xdata: xdata, ydata: ydata, p0: p0, ftol: ftol, xtol: xtol, maxiter: maxiter)

            // Return as multiple values: popt, pcov, info
            let poptLua = LuaValue.array(popt.map { .number($0) })
            let pcovLua = LuaValue.array(pcov.map { row in
                LuaValue.array(row.map { .number($0) })
            })
            let infoLua = LuaValue.table([
                "x": .array(info.x.map { .number($0) }),
                "cost": .number(info.cost),
                "fun": .array(info.fun.map { .number($0) }),
                "nfev": .number(Double(info.nfev)),
                "njev": .number(Double(info.njev)),
                "success": .bool(info.success),
                "message": .string(info.message)
            ])

            // Return as table with multiple values for Lua to unpack
            return .array([poptLua, pcovLua, infoLua])
        }
    }
}

#endif  // LUASWIFT_NUMERICSWIFT
