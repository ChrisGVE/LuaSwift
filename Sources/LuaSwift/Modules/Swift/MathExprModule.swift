//
//  MathExprModule.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-01-04.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//

#if LUASWIFT_NUMERICSWIFT
import Foundation
import NumericSwift

/// Swift-backed mathematical expression module for LuaSwift.
///
/// Provides tokenization and parsing of mathematical expressions for evaluation.
/// Supports standard math operators, functions, constants, and variables.
///
/// ## Usage
///
/// ```lua
/// local mathexpr = require("luaswift.mathexpr")
///
/// -- Tokenize an expression
/// local tokens = eval.tokenize("sin(x) + 2*pi")
///
/// -- Evaluate with variables
/// local result = eval.eval("x^2 + 2*x + 1", {x = 3})  -- 16
///
/// -- Create a function from expression
/// local f = eval.compile("sin(x)")
/// print(f(0))        -- 0
/// print(f(math.pi))  -- ~0
/// ```
public struct MathExprModule: LuaSwiftModule {
    /// The module's stable identifier (see ``LuaSwiftModule/moduleName``).
    public static let moduleName = "MathExprModule"


    // MARK: - AST to Lua Conversion

    /// Convert a MathLexExpression from NumericSwift to a Lua table representation.
    ///
    /// Only the arithmetic/function/variable/constant subset is mapped; calculus
    /// and set-theory nodes fall through to an "unknown" placeholder so the Lua
    /// side can detect them without crashing.
    private static func astToLua(_ ast: MathLexExpression) -> LuaValue {
        switch ast {
        case .integer(let n):
            return .table(["type": .string("number"), "value": .number(Double(n))])
        case .float(let v):
            let num = v ?? Double.nan
            return .table(["type": .string("number"), "value": .number(num)])
        case .constant(let c):
            // Map MathLexConstant enum to the lowercase names the Lua eval_ast expects
            let constName: String
            switch c {
            case .pi: constName = "pi"
            case .e: constName = "e"
            case .i, .j, .k: constName = "i"
            case .infinity: constName = "inf"
            case .negInfinity: constName = "-inf"
            case .nan: constName = "nan"
            }
            return .table(["type": .string("constant"), "name": .string(constName)])
        case .variable(let name):
            return .table(["type": .string("variable"), "name": .string(name)])
        case .unary(.neg, let operand):
            // The Lua tree walkers (evaluation, equation solving, steps) know
            // negation as `0 - x`; only hand-built trees carry a "unary" node.
            return .table([
                "type": .string("binop"),
                "op": .string("-"),
                "left": .table(["type": .string("number"), "value": .number(0)]),
                "right": astToLua(operand)
            ])
        case .unary(let op, let operand):
            // Map NumericSwift UnaryOp enum to the symbol strings the Lua eval_ast expects
            let opSym: String
            switch op {
            case .neg: opSym = "-"
            case .pos: opSym = "+"
            case .factorial: opSym = "!"
            case .transpose: opSym = "T"
            }
            return .table([
                "type": .string("unary"),
                "op": .string(opSym),
                "operand": astToLua(operand)
            ])
        case .binary(let op, let left, let right):
            // Map NumericSwift BinaryOp enum to the symbol strings the Lua eval_ast expects
            let opSym: String
            switch op {
            case .add: opSym = "+"
            case .sub: opSym = "-"
            case .mul: opSym = "*"
            case .div: opSym = "/"
            case .pow: opSym = "^"
            case .mod: opSym = "%"
            case .plusMinus: opSym = "±"
            case .minusPlus: opSym = "∓"
            }
            return .table([
                "type": .string("binop"),
                "op": .string(opSym),
                "left": astToLua(left),
                "right": astToLua(right)
            ])
        case .function(let name, let args):
            return .table([
                "type": .string("call"),
                "name": .string(name),
                "args": .array(args.map { astToLua($0) })
            ])
        case .rational(let num, let den):
            return .table([
                "type": .string("binop"),
                "op": .string("/"),
                "left": astToLua(num),
                "right": astToLua(den)
            ])
        case .complex(let re, let im):
            // Represent as re + im*i binop
            return .table([
                "type": .string("binop"),
                "op": .string("+"),
                "left": astToLua(re),
                "right": .table([
                    "type": .string("binop"),
                    "op": .string("*"),
                    "left": astToLua(im),
                    "right": .table(["type": .string("constant"), "name": .string("i")])
                ])
            ])
        default:
            return .table(["type": .string("unknown")])
        }
    }

    /// Convert a Lua table representation back to MathLexExpression.
    ///
    /// Reconstructs the arithmetic subset of the AST that can be round-tripped.
    private static func luaToAst(_ value: LuaValue) throws -> MathLexExpression {
        guard case .table(let table) = value,
              let typeValue = table["type"],
              let typeName = typeValue.stringValue else {
            throw LuaError.callbackError("Invalid AST node: missing type")
        }

        switch typeName {
        case "number":
            guard let n = table["value"]?.numberValue else {
                throw LuaError.callbackError("Invalid number node: missing value")
            }
            return .float(n)

        case "constant":
            guard let name = table["name"]?.stringValue else {
                throw LuaError.callbackError("Invalid constant node: missing name")
            }
            // Accept both lowercase symbols ("pi", "e") and MathLexConstant rawValues ("Pi", "E")
            let mathConst: MathLexConstant
            switch name.lowercased() {
            case "pi": mathConst = .pi
            case "e": mathConst = .e
            case "i", "j", "k": mathConst = .i
            case "inf", "infinity": mathConst = .infinity
            case "-inf", "-infinity", "neginf": mathConst = .negInfinity
            case "nan": mathConst = .nan
            default:
                // Fall back to variable for unrecognised constant names
                return .variable(name)
            }
            return .constant(mathConst)

        case "variable":
            guard let name = table["name"]?.stringValue else {
                throw LuaError.callbackError("Invalid variable node: missing name")
            }
            return .variable(name)

        case "unary":
            guard let opStr = table["op"]?.stringValue,
                  let operandValue = table["operand"] else {
                throw LuaError.callbackError("Invalid unary node: missing op or operand")
            }
            // Accept both symbol strings ("-", "+") and rawValue names ("Neg", "Pos")
            let unaryOp: UnaryOp
            switch opStr {
            case "-", "Neg": unaryOp = .neg
            case "+", "Pos": unaryOp = .pos
            case "!", "Factorial": unaryOp = .factorial
            case "T", "Transpose": unaryOp = .transpose
            default:
                throw LuaError.callbackError("Unknown unary op: \(opStr)")
            }
            let operand = try luaToAst(operandValue)
            return .unary(op: unaryOp, operand: operand)

        case "binop":
            guard let opStr = table["op"]?.stringValue,
                  let leftValue = table["left"],
                  let rightValue = table["right"] else {
                throw LuaError.callbackError("Invalid binop node: missing op, left, or right")
            }
            // Accept both symbol strings ("+", "-") and rawValue names ("Add", "Sub")
            let binaryOp: BinaryOp
            switch opStr {
            case "+", "Add": binaryOp = .add
            case "-", "Sub": binaryOp = .sub
            case "*", "Mul": binaryOp = .mul
            case "/", "Div": binaryOp = .div
            case "^", "Pow": binaryOp = .pow
            case "%", "Mod": binaryOp = .mod
            case "±", "PlusMinus": binaryOp = .plusMinus
            case "∓", "MinusPlus": binaryOp = .minusPlus
            default:
                throw LuaError.callbackError("Unknown binary op: \(opStr)")
            }
            let left = try luaToAst(leftValue)
            let right = try luaToAst(rightValue)
            return .binary(op: binaryOp, left: left, right: right)

        case "call":
            guard let name = table["name"]?.stringValue,
                  let argsValue = table["args"] else {
                throw LuaError.callbackError("Invalid call node: missing name or args")
            }
            var args: [MathLexExpression] = []
            if case .array(let argsArray) = argsValue {
                for arg in argsArray {
                    args.append(try luaToAst(arg))
                }
            } else if case .table(let argsTable) = argsValue {
                for i in 1...Swift.max(1, argsTable.count) {
                    if let arg = argsTable[String(i)] {
                        args.append(try luaToAst(arg))
                    }
                }
            }
            return .function(name: name, args: args)

        default:
            throw LuaError.callbackError("Unknown AST node type: \(typeName)")
        }
    }

    // MARK: - Registration

    /// Register the math expression module with a LuaEngine.
    /// - Throws: An error if the module's Lua setup code fails to run.
    public static func install(in engine: LuaEngine) throws {
        // Core callbacks using NumericSwift's MathExpr
        engine.registerFunction(name: "_luaswift_mathexpr_tokenize", callback: tokenizeCallback)
        // parse_string: takes a string, returns AST table (primary API in 0.2.1)
        engine.registerFunction(name: "_luaswift_mathexpr_parse_string", callback: parseStringCallback)
        // parse: legacy token-array path stubbed for compat; delegates to string if string given
        engine.registerFunction(name: "_luaswift_mathexpr_parse", callback: parseCallback)
        engine.registerFunction(name: "_luaswift_mathexpr_evaluate", callback: evaluateCallback)
        engine.registerFunction(name: "_luaswift_mathexpr_to_string", callback: toStringCallback)
        engine.registerFunction(name: "_luaswift_mathexpr_substitute", callback: substituteCallback)
        engine.registerFunction(name: "_luaswift_mathexpr_find_variables", callback: findVariablesCallback)

        // Set up the luaswift.mathexpr namespace
        try engine.run(mathExprLuaWrapper)
    }

    /// Deprecated alias for ``install(in:)`` that swallows setup failures.
    ///
    /// - Parameter engine: The Lua engine to register with
    @available(*, deprecated, message: "Use install(in:) which surfaces setup failures; register(in:) swallows them.", renamed: "install(in:)")
    public static func register(in engine: LuaEngine) {
        do { try install(in: engine) } catch {
            #if DEBUG
                print("[LuaSwift] MathExprModule setup failed: \(error)")
            #endif
        }
    }

    // MARK: - Callbacks

    // MARK: - Built-in tokenizer (NumericSwift 0.2.1 removed the public API)

    /// Token types produced by the built-in tokenizer.
    private enum ExprToken {
        case number(Double)
        case imaginary(Double)
        case `operator`(String)
        case function(String)
        case variable(String)
        case constant(String)
        case lparen
        case rparen
        case comma
    }

    /// Known mathematical constants (case-sensitive matching after lowercasing).
    private static let knownConstants: Set<String> = ["pi", "e", "inf", "nan", "i", "j", "k"]

    /// Known mathematical function names.
    private static let knownFunctions: Set<String> = [
        "sin", "cos", "tan", "asin", "acos", "atan", "atan2",
        "sinh", "cosh", "tanh", "asinh", "acosh", "atanh",
        "sqrt", "cbrt", "exp", "log", "log2", "log10", "ln",
        "abs", "sign", "floor", "ceil", "round", "trunc",
        "pow", "min", "max", "clamp", "lerp", "rad", "deg",
        "mod", "gcd", "lcm", "factorial"
    ]

    /// Tokenize a mathematical expression string.
    ///
    /// Handles: numbers (integer/decimal/scientific/imaginary), operators
    /// (`+` `-` `*` `/` `^` `%`), parentheses, commas, named identifiers
    /// (constants + functions + variables).
    private static func tokenize(_ expression: String) throws -> [ExprToken] {
        var tokens: [ExprToken] = []
        var idx = expression.startIndex
        let end = expression.endIndex

        while idx < end {
            let ch = expression[idx]

            // Skip whitespace
            if ch.isWhitespace {
                idx = expression.index(after: idx)
                continue
            }

            // Operators
            if "+-*/^%".contains(ch) {
                tokens.append(.operator(String(ch)))
                idx = expression.index(after: idx)
                continue
            }

            // Parentheses / comma
            if ch == "(" { tokens.append(.lparen); idx = expression.index(after: idx); continue }
            if ch == ")" { tokens.append(.rparen); idx = expression.index(after: idx); continue }
            if ch == "," { tokens.append(.comma);  idx = expression.index(after: idx); continue }

            // Numbers (integer, decimal, scientific notation, optional imaginary suffix)
            if ch.isNumber || (ch == "." && {
                let next = expression.index(after: idx)
                return next < end && expression[next].isNumber
            }()) {
                var numStr = ""
                while idx < end && (expression[idx].isNumber || expression[idx] == ".") {
                    numStr.append(expression[idx])
                    idx = expression.index(after: idx)
                }
                // Scientific notation: e+3 / e-3 / e3
                if idx < end && (expression[idx] == "e" || expression[idx] == "E") {
                    let eIdx = idx
                    numStr.append(expression[idx])
                    idx = expression.index(after: idx)
                    if idx < end && (expression[idx] == "+" || expression[idx] == "-") {
                        numStr.append(expression[idx])
                        idx = expression.index(after: idx)
                    }
                    if idx < end && expression[idx].isNumber {
                        while idx < end && expression[idx].isNumber {
                            numStr.append(expression[idx])
                            idx = expression.index(after: idx)
                        }
                    } else {
                        // Not valid scientific: backtrack 'e'
                        numStr.removeLast()
                        idx = eIdx
                    }
                }
                guard let value = Double(numStr) else {
                    throw LuaError.callbackError("tokenize: invalid number '\(numStr)'")
                }
                // Imaginary suffix: 2i
                if idx < end && expression[idx] == "i" {
                    tokens.append(.imaginary(value))
                    idx = expression.index(after: idx)
                } else {
                    tokens.append(.number(value))
                }
                continue
            }

            // Identifiers: letters/underscore followed by alphanumeric/underscore
            if ch.isLetter || ch == "_" {
                var name = ""
                while idx < end && (expression[idx].isLetter || expression[idx].isNumber
                                    || expression[idx] == "_") {
                    name.append(expression[idx])
                    idx = expression.index(after: idx)
                }
                // Imaginary suffix on identifier (rare: "ni" patterns already handled above)
                let lower = name.lowercased()
                if knownConstants.contains(lower) {
                    tokens.append(.constant(lower))
                } else if knownFunctions.contains(lower) {
                    tokens.append(.function(lower))
                } else {
                    tokens.append(.variable(name))
                }
                continue
            }

            // Unknown character — skip with warning
            idx = expression.index(after: idx)
        }
        return tokens
    }

    /// Convert an `ExprToken` to a Lua table representation.
    private static func tokenToLua(_ token: ExprToken) -> LuaValue {
        switch token {
        case .number(let n):
            return .table(["type": .string("number"), "value": .number(n)])
        case .imaginary(let n):
            return .table(["type": .string("imaginary"), "value": .number(n)])
        case .operator(let op):
            return .table(["type": .string("operator"), "value": .string(op)])
        case .function(let name):
            return .table(["type": .string("function"), "value": .string(name)])
        case .variable(let name):
            return .table(["type": .string("variable"), "value": .string(name)])
        case .constant(let name):
            return .table(["type": .string("constant"), "value": .string(name)])
        case .lparen:
            return .table(["type": .string("lparen")])
        case .rparen:
            return .table(["type": .string("rparen")])
        case .comma:
            return .table(["type": .string("comma")])
        }
    }

    /// Tokenize an expression string into a Lua array of token tables.
    private static let tokenizeCallback: ([LuaValue]) throws -> LuaValue = { args in
        guard let expression = args.first?.stringValue else {
            throw LuaError.callbackError("eval.tokenize requires a string argument")
        }
        let tokens = try tokenize(expression)
        return .array(tokens.map { tokenToLua($0) })
    }

    /// Parse a string expression into an AST (Lua table representation).
    private static let parseStringCallback: ([LuaValue]) throws -> LuaValue = { args in
        guard let expression = args.first?.stringValue else {
            throw LuaError.callbackError("eval.parse_string requires a string argument")
        }
        do {
            let ast = try MathExpr.parse(expression)
            return astToLua(ast)
        } catch let error as MathExprError {
            throw LuaError.callbackError("eval.parse_string error: \(error.description)")
        }
    }

    /// Reconstruct an expression string from a Lua token-table array.
    ///
    /// Used by ``parseCallback`` when a token array is passed.
    private static func tokensToExprString(_ tokensValue: LuaValue) -> String? {
        let tokensArray: [LuaValue]
        if case .array(let arr) = tokensValue {
            tokensArray = arr
        } else if case .table(let tbl) = tokensValue {
            tokensArray = (1...Swift.max(1, tbl.count)).compactMap { tbl[String($0)] }
        } else {
            return nil
        }
        var parts: [String] = []
        for token in tokensArray {
            guard case .table(let t) = token,
                  let typeName = t["type"]?.stringValue else { continue }
            switch typeName {
            case "number":
                if let n = t["value"]?.numberValue {
                    if n == Foundation.floor(n) && !n.isInfinite {
                        parts.append(String(Int64(n)))
                    } else {
                        parts.append(String(n))
                    }
                }
            case "imaginary":
                if let n = t["value"]?.numberValue { parts.append("\(n)i") }
            case "operator":
                if let op = t["value"]?.stringValue { parts.append(op) }
            case "function":
                if let name = t["value"]?.stringValue { parts.append(name) }
            case "variable":
                if let name = t["value"]?.stringValue { parts.append(name) }
            case "constant":
                if let name = t["value"]?.stringValue { parts.append(name) }
            case "lparen":  parts.append("(")
            case "rparen":  parts.append(")")
            case "comma":   parts.append(",")
            default: break
            }
        }
        return parts.joined(separator: " ")
    }

    /// Parse a token array or expression string into an AST Lua table.
    ///
    /// Accepts both a token-table array (backward compat) and a bare string.
    private static let parseCallback: ([LuaValue]) throws -> LuaValue = { args in
        guard let first = args.first else {
            throw LuaError.callbackError("eval.parse requires a string or token array")
        }
        // Direct string: parse immediately
        if let expr = first.stringValue {
            do {
                let ast = try MathExpr.parse(expr)
                return astToLua(ast)
            } catch let error as MathExprError {
                throw LuaError.callbackError("eval.parse error: \(error.description)")
            }
        }
        // Token array: reconstruct expression string, then parse
        if let expr = tokensToExprString(first), !expr.isEmpty {
            do {
                let ast = try MathExpr.parse(expr)
                return astToLua(ast)
            } catch let error as MathExprError {
                throw LuaError.callbackError("eval.parse (from tokens) error: \(error.description)")
            }
        }
        throw LuaError.callbackError("eval.parse: invalid argument (expected string or token array)")
    }

    /// Evaluate an expression string or AST table with variable bindings.
    ///
    /// Accepts either a string expression or a Lua AST table as first argument.
    private static let evaluateCallback: ([LuaValue]) throws -> LuaValue = { args in
        guard args.count >= 1 else {
            throw LuaError.callbackError("eval.evaluate requires expression or AST argument")
        }

        let ast: MathLexExpression
        if let expr = args[0].stringValue {
            // Convenience: accept bare expression string
            do {
                ast = try MathExpr.parse(expr)
            } catch let error as MathExprError {
                throw LuaError.callbackError("eval.evaluate parse error: \(error.description)")
            }
        } else {
            ast = try luaToAst(args[0])
        }

        var variables: [String: Double] = [:]
        if args.count >= 2, case .table(let varsTable) = args[1] {
            for (key, value) in varsTable {
                if let n = value.numberValue { variables[key] = n }
            }
        }

        do {
            let result = try MathExpr.evaluate(ast, variables: variables)
            return .number(result)
        } catch let error as MathExprError {
            throw LuaError.callbackError("eval.evaluate error: \(error.description)")
        }
    }

    /// Operator precedence for binop string reconstruction.
    private static func binopPrecedence(_ op: String) -> Int {
        switch op {
        case "+", "-": return 1
        case "*", "/", "%": return 2
        case "^": return 3
        default: return 0
        }
    }

    /// Reconstruct an expression string from a Lua AST table.
    ///
    /// Adds parentheses only where precedence requires it (left-to-right evaluation).
    private static func luaAstToString(_ value: LuaValue, parentPrec: Int = 0) -> String {
        guard case .table(let table) = value,
              let typeName = table["type"]?.stringValue else { return "?" }
        switch typeName {
        case "number":
            if let n = table["value"]?.numberValue {
                if n == Foundation.floor(n) && !n.isInfinite && !n.isNaN {
                    return String(Int64(n))
                }
                return String(n)
            }
            return "?"
        case "imaginary":
            if let n = table["value"]?.numberValue { return "\(n)i" }
            return "?"
        case "constant":
            return table["name"]?.stringValue ?? "?"
        case "variable":
            return table["name"]?.stringValue ?? "?"
        case "unary":
            let op = table["op"]?.stringValue ?? "-"
            if let operand = table["operand"] {
                let s = luaAstToString(operand, parentPrec: 10)
                return "\(op)\(s)"
            }
            return "?"
        case "binop":
            let op = table["op"]?.stringValue ?? "?"
            let myPrec = binopPrecedence(op)
            let left  = table["left"].map  { luaAstToString($0, parentPrec: myPrec) } ?? "?"
            let right = table["right"].map { luaAstToString($0, parentPrec: myPrec + 1) } ?? "?"
            let expr = "\(left) \(op) \(right)"
            return myPrec < parentPrec ? "(\(expr))" : expr
        case "call":
            let name = table["name"]?.stringValue ?? "?"
            var argStrs: [String] = []
            if case .array(let argsArr)? = table["args"] {
                argStrs = argsArr.map { luaAstToString($0, parentPrec: 0) }
            }
            return "\(name)(\(argStrs.joined(separator: ", ")))"
        default:
            return "?"
        }
    }

    /// Convert an expression string or AST table to a normalised plain-text form.
    private static let toStringCallback: ([LuaValue]) throws -> LuaValue = { args in
        guard args.count >= 1 else {
            throw LuaError.callbackError("eval.to_string requires a string or AST argument")
        }
        if let expr = args[0].stringValue {
            do {
                let result = try MathExpr.toString(expr)
                return .string(result)
            } catch let error as MathExprError {
                throw LuaError.callbackError("eval.to_string error: \(error.description)")
            }
        }
        // AST table input: reconstruct from Lua AST representation
        return .string(luaAstToString(args[0]))
    }

    /// Substitute variables in an AST with values or sub-expressions.
    private static let substituteCallback: ([LuaValue]) throws -> LuaValue = { args in
        guard args.count >= 2 else {
            throw LuaError.callbackError("eval.substitute requires AST and substitutions")
        }

        let ast = try luaToAst(args[0])

        var substitutions: [String: MathLexExpression] = [:]
        if case .table(let subsTable) = args[1] {
            for (key, value) in subsTable {
                if let n = value.numberValue {
                    substitutions[key] = .float(n)
                } else if let s = value.stringValue {
                    do {
                        substitutions[key] = try MathExpr.parse(s)
                    } catch {
                        throw LuaError.callbackError(
                            "Invalid substitution expression for '\(key)'")
                    }
                } else if case .table = value {
                    substitutions[key] = try luaToAst(value)
                }
            }
        }

        let result = MathExpr.substitute(ast, with: substitutions)
        return astToLua(result)
    }

    /// Find all variable names in an expression string or AST table.
    private static let findVariablesCallback: ([LuaValue]) throws -> LuaValue = { args in
        guard args.count >= 1 else {
            throw LuaError.callbackError("eval.find_variables requires expression or AST argument")
        }

        let ast: MathLexExpression
        if let expr = args[0].stringValue {
            do {
                ast = try MathExpr.parse(expr)
            } catch let error as MathExprError {
                throw LuaError.callbackError("eval.find_variables parse error: \(error.description)")
            }
        } else {
            ast = try luaToAst(args[0])
        }

        let variables = MathExpr.findVariables(in: ast)
        return .array(variables.sorted().map { .string($0) })
    }

    // MARK: - Lua Wrapper Code

    private static let mathExprLuaWrapper = """
    -- Create math.eval module
    if not luaswift then luaswift = {} end

    -- Store references to Swift functions (NumericSwift MathExpr)
    local _tokenize = _luaswift_mathexpr_tokenize          -- stub: returns {}
    local _parse_string = _luaswift_mathexpr_parse_string  -- primary: string → AST
    local _parse = _luaswift_mathexpr_parse                -- legacy compat
    local _evaluate = _luaswift_mathexpr_evaluate
    local _to_string = _luaswift_mathexpr_to_string
    local _substitute = _luaswift_mathexpr_substitute
    local _find_variables = _luaswift_mathexpr_find_variables

    -- Create the eval module with callable metatable
    local eval_mt = {
        __call = function(self, expr, vars)
            return self._evaluate(expr, vars)
        end
    }
    local eval = setmetatable({}, eval_mt)

    -- The partner of every closed brace: position of "{" -> position of "}"
    local function matchBraces(expr)
        local partner, open = {}, {}
        for position, brace in expr:gmatch("()([{}])") do
            if brace == "{" then
                open[#open + 1] = position
            elseif #open > 0 then
                partner[open[#open]] = position
                open[#open] = nil
            end
        end
        return partner
    end

    local latexFunctions = {"sin", "cos", "tan", "asin", "acos", "atan",
                            "sinh", "cosh", "tanh", "asinh", "acosh", "atanh",
                            "log", "ln", "exp", "sqrt"}

    -- Greek letters (both as constants and variables)
    local greekLetters = {"pi", "theta", "alpha", "beta", "gamma", "delta", "epsilon",
                          "lambda", "mu", "sigma", "phi", "omega"}

    -- LaTeX to standard notation preprocessor
    --
    -- Groups in braces can contain each other to any depth. They are not converted from the
    -- inside out, because a script could then exhaust the stack of the host with a deep
    -- expression, or its time with a long one. Instead the text around each group, such as
    -- \\frac{ and }, is replaced where it stands, and what is inside stays in place.
    function eval.latexToStandard(latex)
        local expr = latex
        local partner = matchBraces(expr)
        local edits = {}  -- first position -> {last position, new text}

        local function replace(first, last, text)
            edits[first] = {last, text}
        end

        -- Replace a prefix that ends with "{", and the partner of that brace
        local function convertGroups(pattern, opening, closing)
            for first, brace in expr:gmatch(pattern) do
                if partner[brace] then
                    replace(first, brace, opening)
                    replace(partner[brace], partner[brace], closing)
                end
            end
        end

        -- \\frac{a}{b} -> (a)/(b)
        for first, brace in expr:gmatch("()\\\\frac%s*(){") do
            local middle = partner[brace]
            local second = middle and expr:match("^%s*(){", middle + 1)
            if second and partner[second] then
                replace(first, brace, "(")
                replace(middle, second, ")/(")
                replace(partner[second], partner[second], ")")
            end
        end

        -- \\sqrt[n]{x} -> (x)^(1/(n)). The index n contains no bracket, so it has no
        -- such root itself and this converts one level only.
        for first, n, brace in expr:gmatch("()\\\\sqrt%s*%[([^%[%]]+)%]%s*(){") do
            if partner[brace] then
                replace(first, brace, "(")
                replace(partner[brace], partner[brace],
                        ")^(1/(" .. eval.latexToStandard(n) .. "))")
            end
        end

        -- \\sin{x} -> sin(x)
        for _, func in ipairs(latexFunctions) do
            convertGroups("()\\\\" .. func .. "%s*(){", func .. "(", ")")
        end

        -- x^{n} -> x^(n)
        convertGroups("()%^%s*(){", "^(", ")")

        -- x_{i} -> x_i (as variable name)
        convertGroups("[a-zA-Z]()_%s*(){", "_", "")

        -- An edit inside the index of a root is passed over: the index is converted already
        local pieces, position = {}, 1
        for first = 1, #expr do
            local edit = edits[first]
            if edit and first >= position then
                pieces[#pieces + 1] = expr:sub(position, first - 1)
                pieces[#pieces + 1] = edit[2]
                position = edit[1] + 1
            end
        end
        pieces[#pieces + 1] = expr:sub(position)
        expr = table.concat(pieces)

        -- Remove the backslash of function names and Greek letters
        for _, names in ipairs({latexFunctions, greekLetters}) do
            for _, name in ipairs(names) do
                expr = expr:gsub("\\\\" .. name .. "([^a-zA-Z])", name .. "%1")
                expr = expr:gsub("\\\\" .. name .. "$", name)
            end
        end

        -- \\left( and \\left[ -> (, \\right) and \\right] -> )
        expr = expr:gsub("\\\\left%s*[%(%[]", "(")
        expr = expr:gsub("\\\\right%s*[%)%]]", ")")
        expr = expr:gsub("\\\\left%s*{", "{")
        expr = expr:gsub("\\\\right%s*}", "}")

        return expr
    end

    -- Detect if expression contains LaTeX notation
    local function isLatex(expr)
        -- Check for LaTeX patterns
        return expr:match("\\\\") ~= nil
    end

    -- Convert a string that contains LaTeX notation, return anything else as it is
    local function withoutLatex(input)
        if type(input) == "string" and isLatex(input) then
            return eval.latexToStandard(input)
        end
        return input
    end

    -- The same for the values of a table, which stays unchanged itself
    local function withoutLatexValues(values)
        local converted = {}
        for name, value in pairs(values or {}) do
            converted[name] = withoutLatex(value)
        end
        return converted
    end

    -- Lua 5.1 ignores the base of math.log
    local log = math.log
    if _VERSION == "Lua 5.1" then
        log = function(x, base)
            return base and math.log(x) / math.log(base) or math.log(x)
        end
    end

    -- Constants for evaluation.
    -- Note: 'i', 'j', 'k' are NOT in this table to avoid conflicts with loop
    -- variables (e.g. for i=1,n). The imaginary unit is handled as a special
    -- case in the AST evaluator when a "constant" node has name "i"/"j"/"k".
    eval.constants = {
        pi = math.pi,
        e = math.exp(1),
        inf = math.huge,
        nan = 0/0
    }

    -- Built-in functions for evaluation
    eval.functions = {
        -- Trigonometric
        sin = math.sin, cos = math.cos, tan = math.tan,
        asin = math.asin, acos = math.acos, atan = math.atan,
        atan2 = math.atan2 or function(y, x) return math.atan(y, x) end,
        sinh = function(x) return (math.exp(x) - math.exp(-x)) / 2 end,
        cosh = function(x) return (math.exp(x) + math.exp(-x)) / 2 end,
        tanh = function(x) return (math.exp(2*x) - 1) / (math.exp(2*x) + 1) end,
        -- Inverse hyperbolic
        asinh = function(x) return math.log(x + math.sqrt(x*x + 1)) end,
        acosh = function(x) return math.log(x + math.sqrt(x*x - 1)) end,
        atanh = function(x) return 0.5 * math.log((1 + x) / (1 - x)) end,
        -- Exponential and logarithmic
        exp = math.exp, log = log, log10 = math.log10,
        log2 = function(x) return math.log(x) / math.log(2) end,
        ln = math.log,
        -- Power and roots
        sqrt = math.sqrt,
        cbrt = function(x) return x >= 0 and x^(1/3) or -((-x)^(1/3)) end,
        pow = function(x, y) return x^y end,
        -- Absolute value and sign
        abs = math.abs,
        sign = function(x) return x > 0 and 1 or (x < 0 and -1 or 0) end,
        floor = math.floor, ceil = math.ceil,
        round = function(x) return math.floor(x + 0.5) end,
        trunc = function(x) return x >= 0 and math.floor(x) or math.ceil(x) end,
        -- Min/max and interpolation
        min = math.min, max = math.max,
        clamp = function(x, lo, hi) return math.min(math.max(x, lo), hi) end,
        lerp = function(a, b, t) return a + (b - a) * t end,
        -- Angle conversion
        rad = math.rad, deg = math.deg
    }

    -- Tokenize expression (calls Swift)
    function eval.tokenize(expr)
        return _tokenize(withoutLatex(expr))
    end

    -- Swift-backed parse (uses NumericSwift MathExpr.parse)
    -- Returns AST from tokens array
    function eval.parse_swift(tokens)
        return _parse(withoutLatex(tokens))
    end

    -- Swift-backed evaluate (uses NumericSwift MathExpr.evaluate)
    -- Evaluates AST with optional variable bindings (real numbers only)
    function eval.evaluate_swift(ast, vars)
        return _evaluate(withoutLatex(ast), vars or {})
    end

    -- Swift-backed to_string (uses NumericSwift MathExpr.toString)
    -- Converts AST back to expression string
    function eval.to_string_swift(ast)
        return _to_string(withoutLatex(ast))
    end

    -- Swift-backed substitute (uses NumericSwift MathExpr.substitute)
    -- Substitutes variables in AST with values or expressions
    function eval.substitute_swift(ast, substitutions)
        return _substitute(ast, withoutLatexValues(substitutions))
    end

    -- Swift-backed find_variables (uses NumericSwift MathExpr.findVariables)
    -- Returns array of variable names in AST
    function eval.find_variables_swift(ast)
        return _find_variables(withoutLatex(ast))
    end

    -- Find all variable names in an AST (delegates to Swift/NumericSwift)
    function eval.find_variables(ast)
        return _find_variables(withoutLatex(ast))
    end

    -- Convenience function: parse and evaluate expression using Swift
    -- For real-valued expressions without complex numbers
    function eval.eval_swift(expr, vars)
        return _evaluate(withoutLatex(expr), vars or {})
    end

    -- Parse expression string or token array to AST (delegates to Swift/NumericSwift).
    -- In NumericSwift 0.2.1 the public token-array parse was removed; the Swift
    -- parseCallback reconstructs the expression string from token tables internally.
    function eval.parse(expr_or_tokens)
        -- Call the Swift parseCallback which handles both strings and token arrays
        return _parse(withoutLatex(expr_or_tokens))
    end

    -- Alias: parse_string takes a plain expression string and returns an AST table
    function eval.parse_string(expr)
        return _parse_string(withoutLatex(expr))
    end

    -- Helper to check if value is a complex table
    local function is_complex(v)
        return type(v) == "table" and v.re ~= nil and v.im ~= nil
    end

    -- Helper to normalize value to complex
    local function to_complex(v)
        if is_complex(v) then return v end
        return {re = v, im = 0}
    end

    -- Complex arithmetic helpers
    local function complex_add(a, b)
        a, b = to_complex(a), to_complex(b)
        return {re = a.re + b.re, im = a.im + b.im}
    end

    local function complex_sub(a, b)
        a, b = to_complex(a), to_complex(b)
        return {re = a.re - b.re, im = a.im - b.im}
    end

    local function complex_mul(a, b)
        a, b = to_complex(a), to_complex(b)
        return {re = a.re * b.re - a.im * b.im, im = a.re * b.im + a.im * b.re}
    end

    local function complex_div(a, b)
        a, b = to_complex(a), to_complex(b)
        local denom = b.re * b.re + b.im * b.im
        return {re = (a.re * b.re + a.im * b.im) / denom, im = (a.im * b.re - a.re * b.im) / denom}
    end

    -- Lua 5.3+ uses math.atan(y, x) instead of math.atan2(y, x)
    local function atan2(y, x)
        if math.atan2 then
            return math.atan2(y, x)
        else
            return math.atan(y, x)
        end
    end

    local function complex_pow(a, n)
        -- Handles both real and complex exponents.
        -- Complex exponent (n has a non-zero imaginary part): uses a^n = exp(n * log(a)).
        -- Real exponent: uses De Moivre's formula r^n * (cos(n*theta) + i*sin(n*theta)).
        a = to_complex(a)
        if is_complex(n) then
            -- Complex exponent: a^n = exp(n * log(a))
            local r = math.sqrt(a.re * a.re + a.im * a.im)
            local theta = atan2(a.im, a.re)
            local log_a = {re = math.log(r), im = theta}
            local n_log_a = complex_mul(n, log_a)
            local exp_re = math.exp(n_log_a.re)
            return {re = exp_re * math.cos(n_log_a.im), im = exp_re * math.sin(n_log_a.im)}
        else
            -- Real exponent: use De Moivre's formula
            local r = math.sqrt(a.re * a.re + a.im * a.im)
            local theta = atan2(a.im, a.re)
            local rn = r ^ n
            return {re = rn * math.cos(n * theta), im = rn * math.sin(n * theta)}
        end
    end

    -- Simplify complex result: return real if imaginary is negligible
    local function simplify_complex(v)
        if is_complex(v) and math.abs(v.im) < 1e-14 then
            return v.re
        end
        return v
    end

    local valid_operators = {
        ["+"] = true, ["-"] = true, ["*"] = true,
        ["/"] = true, ["^"] = true
    }

    -- The parser also accepts operators that have no evaluation, such as %
    local function check_operator(op)
        if not valid_operators[op] then
            error("unsupported operator: " .. tostring(op))
        end
    end

    -- Evaluate an AST node
    function eval.eval_ast(ast, vars)
        vars = vars or {}

        if ast.type == "number" then
            return ast.value
        elseif ast.type == "imaginary" then
            -- Imaginary literal: ni -> {re=0, im=n}
            return {re = 0, im = ast.value}
        elseif ast.type == "constant" then
            -- Special case: imaginary unit i/j/k — but only when not shadowed by a variable.
            -- If vars["i"] is provided (e.g. summation index), use the variable value instead.
            if ast.name == "i" or ast.name == "j" or ast.name == "k" then
                if vars[ast.name] ~= nil then
                    return vars[ast.name]
                end
                return {re = 0, im = 1}
            end
            return eval.constants[ast.name]
        elseif ast.type == "variable" then
            return vars[ast.name] or error("undefined variable: " .. ast.name)
        elseif ast.type == "binop" then
            check_operator(ast.op)
            local left = eval.eval_ast(ast.left, vars)
            local right = eval.eval_ast(ast.right, vars)
            -- Check if either operand is complex
            if is_complex(left) or is_complex(right) then
                local result
                if ast.op == "+" then result = complex_add(left, right)
                elseif ast.op == "-" then result = complex_sub(left, right)
                elseif ast.op == "*" then result = complex_mul(left, right)
                elseif ast.op == "/" then result = complex_div(left, right)
                elseif ast.op == "^" then result = complex_pow(left, right)
                end
                return simplify_complex(result)
            else
                -- Both operands are real
                if ast.op == "+" then return left + right
                elseif ast.op == "-" then return left - right
                elseif ast.op == "*" then return left * right
                elseif ast.op == "/" then return left / right
                elseif ast.op == "^" then return left ^ right
                end
            end
        elseif ast.type == "call" then
            local func = eval.functions[ast.name]
            if not func then error("unknown function: " .. ast.name) end
            local args = {}
            for _, arg in ipairs(ast.args) do
                table.insert(args, eval.eval_ast(arg, vars))
            end
            -- Note: Can't use "table.unpack and table.unpack(args) or unpack(args)"
            -- because and/or truncates multiple return values to just one!
            local u = table.unpack or unpack
            return func(u(args))
        end
    end

    -- Resolve a single variable value on demand (lazy resolution to avoid infinite recursion)
    -- resolved_cache stores already-resolved values to avoid re-computation
    function eval._resolve_value(value, raw_scope, resolved_cache)
        resolved_cache = resolved_cache or {}

        if type(value) == "number" then
            return value
        elseif type(value) == "function" then
            -- Compiled function, call with resolved scope
            return value(resolved_cache)
        elseif type(value) == "string" then
            -- Expression string, evaluate using lazy resolution
            local ast = eval.parse(value)
            return eval._eval_ast_lazy(ast, raw_scope, resolved_cache)
        elseif type(value) == "table" then
            -- Check for nested tuple: {expr, {vars}}
            if #value == 2 and type(value[2]) == "table" then
                local expr_or_fn = value[1]
                local nested_vars = value[2]

                -- Build local scope by resolving nested vars
                local local_scope = {}
                for k, v in pairs(nested_vars) do
                    local_scope[k] = eval._resolve_value(v, nested_vars, {})
                end

                -- Evaluate the expression/function with local scope
                if type(expr_or_fn) == "function" then
                    return expr_or_fn(local_scope)
                else
                    local ast = eval.parse(expr_or_fn)
                    return eval.eval_ast(ast, local_scope)
                end
            end
            -- Otherwise it's an array for indexed access
            return value
        else
            return value
        end
    end

    -- Evaluate AST with lazy variable resolution (to handle expression-valued variables)
    function eval._eval_ast_lazy(ast, raw_scope, resolved_cache)
        resolved_cache = resolved_cache or {}

        if ast.type == "number" then
            return ast.value
        elseif ast.type == "imaginary" then
            -- Imaginary literal: ni -> {re=0, im=n}
            return {re = 0, im = ast.value}
        elseif ast.type == "constant" then
            -- Special case: imaginary unit i/j/k — shadowed by variable if present in scope.
            if ast.name == "i" or ast.name == "j" or ast.name == "k" then
                if raw_scope[ast.name] ~= nil then
                    -- Fall through to variable resolution
                    local name = ast.name
                    if resolved_cache[name] ~= nil then return resolved_cache[name] end
                    local raw_value = raw_scope[name]
                    local resolved = eval._resolve_value(raw_value, raw_scope, resolved_cache)
                    resolved_cache[name] = resolved
                    return resolved
                end
                return {re = 0, im = 1}
            end
            return eval.constants[ast.name]
        elseif ast.type == "variable" then
            local name = ast.name
            -- Check if already resolved
            if resolved_cache[name] ~= nil then
                return resolved_cache[name]
            end
            -- Get raw value and resolve it
            local raw_value = raw_scope[name]
            if raw_value == nil then
                error("undefined variable: " .. name)
            end
            -- Resolve and cache
            local resolved = eval._resolve_value(raw_value, raw_scope, resolved_cache)
            resolved_cache[name] = resolved
            return resolved
        elseif ast.type == "binop" then
            check_operator(ast.op)
            local left = eval._eval_ast_lazy(ast.left, raw_scope, resolved_cache)
            local right = eval._eval_ast_lazy(ast.right, raw_scope, resolved_cache)
            -- Check if either operand is complex
            if is_complex(left) or is_complex(right) then
                local result
                if ast.op == "+" then result = complex_add(left, right)
                elseif ast.op == "-" then result = complex_sub(left, right)
                elseif ast.op == "*" then result = complex_mul(left, right)
                elseif ast.op == "/" then result = complex_div(left, right)
                elseif ast.op == "^" then result = complex_pow(left, right)
                end
                return simplify_complex(result)
            else
                -- Both operands are real
                if ast.op == "+" then return left + right
                elseif ast.op == "-" then return left - right
                elseif ast.op == "*" then return left * right
                elseif ast.op == "/" then return left / right
                elseif ast.op == "^" then return left ^ right
                end
            end
        elseif ast.type == "call" then
            local func = eval.functions[ast.name]
            if not func then error("unknown function: " .. ast.name) end
            local args = {}
            for _, arg in ipairs(ast.args) do
                table.insert(args, eval._eval_ast_lazy(arg, raw_scope, resolved_cache))
            end
            local u = table.unpack or unpack
            return func(u(args))
        end
    end

    -- Parse LaTeX summation/product notation: \\sum_{var=start}^{end} body
    -- Returns: type ("sum" or "product"), var, start, end, body (or nil if not a summation)
    local function parseSummationNotation(expr)
        -- Pattern: \\sum_{var=start}^{end} or \\prod_{var=start}^{end}
        -- The body is everything after the ^{end} part

        -- Try to match summation: \\sum_{var=start}^{end} body
        local sumPattern = "^%s*\\\\sum%s*_%s*{%s*([%a_][%w_]*)%s*=%s*([^}]+)}%s*%^%s*{([^}]+)}%s*(.+)$"
        local prodPattern = "^%s*\\\\prod%s*_%s*{%s*([%a_][%w_]*)%s*=%s*([^}]+)}%s*%^%s*{([^}]+)}%s*(.+)$"

        local var, startVal, endVal, body = expr:match(sumPattern)
        if var then
            return "sum", var, startVal, endVal, body
        end

        var, startVal, endVal, body = expr:match(prodPattern)
        if var then
            return "product", var, startVal, endVal, body
        end

        return nil
    end

    -- Evaluate expression string with variables (supports nested scoping)
    function eval._evaluate(expr, vars)
        vars = vars or {}

        -- Check for LaTeX summation/product notation first
        local opType, sumVar, startExpr, endExpr, bodyExpr = parseSummationNotation(expr)
        if opType then
            -- Get the series module
            local series = luaswift.series or math.series
            if not series then
                error("LaTeX summation requires series module to be loaded")
            end

            -- Evaluate bounds (they might be expressions)
            local startVal = eval._evaluate(startExpr, vars)
            local endVal = eval._evaluate(endExpr, vars)

            -- Preprocess the body expression (convert LaTeX to standard)
            local processedBody = eval.latexToStandard(bodyExpr)

            -- Call the appropriate series function
            if opType == "sum" then
                return series.sum(processedBody, {
                    var = sumVar,
                    from = startVal,
                    to = endVal
                })
            else
                return series.product(processedBody, {
                    var = sumVar,
                    from = startVal,
                    to = endVal
                })
            end
        end

        -- Use lazy evaluation to handle expression-valued variables
        local ast = eval.parse(expr)
        return eval._eval_ast_lazy(ast, vars, {})
    end

    -- Alias for backward compatibility
    eval.eval = eval._evaluate

    -- Function mapping for codegen: expression function name -> Lua code
    local codegen_functions = {
        -- Standard math functions (direct mapping)
        sin = "math.sin", cos = "math.cos", tan = "math.tan",
        asin = "math.asin", acos = "math.acos", atan = "math.atan",
        atan2 = "math.atan2 or function(y,x) return math.atan(y,x) end",
        exp = "math.exp", log = "_log", log10 = "math.log10",
        sqrt = "math.sqrt", abs = "math.abs",
        floor = "math.floor", ceil = "math.ceil",
        min = "math.min", max = "math.max",
        rad = "math.rad", deg = "math.deg",
        -- Aliases
        ln = "math.log",
        -- Functions needing custom implementation in generated code
        sinh = "_sinh", cosh = "_cosh", tanh = "_tanh",
        asinh = "_asinh", acosh = "_acosh", atanh = "_atanh",
        log2 = "_log2", cbrt = "_cbrt", sign = "_sign",
        round = "_round", trunc = "_trunc",
        clamp = "_clamp", lerp = "_lerp", pow = "_pow"
    }

    -- Valid node types for AST validation
    local valid_node_types = {
        number = true, constant = true, variable = true,
        binop = true, call = true, unary = true
    }

    local valid_constants = {
        pi = true, e = true, inf = true, nan = true
    }

    -- Valid function names for AST validation
    local valid_functions = {}
    for fname, _ in pairs(eval.functions) do
        valid_functions[fname] = true
    end

    -- Validate AST for security before codegen
    function eval._validate_ast(ast)
        if type(ast) ~= "table" then
            error("invalid AST: expected table")
        end

        if not valid_node_types[ast.type] then
            error("invalid AST: unknown node type: " .. tostring(ast.type))
        end

        if ast.type == "number" then
            if type(ast.value) ~= "number" then
                error("invalid AST: number node missing numeric value")
            end
        elseif ast.type == "constant" then
            if not valid_constants[ast.name] then
                error("invalid AST: unknown constant: " .. tostring(ast.name))
            end
        elseif ast.type == "variable" then
            if type(ast.name) ~= "string" or not ast.name:match("^[%a_][%w_]*$") then
                error("invalid AST: invalid variable name")
            end
        elseif ast.type == "binop" then
            if not valid_operators[ast.op] then
                error("invalid AST: invalid operator: " .. tostring(ast.op))
            end
            eval._validate_ast(ast.left)
            eval._validate_ast(ast.right)
        elseif ast.type == "unary" then
            if ast.op ~= "-" then
                error("invalid AST: invalid unary operator: " .. tostring(ast.op))
            end
            eval._validate_ast(ast.operand)
        elseif ast.type == "call" then
            if not valid_functions[ast.name] then
                error("invalid AST: unknown function: " .. tostring(ast.name))
            end
            for _, arg in ipairs(ast.args or {}) do
                eval._validate_ast(arg)
            end
        end
    end

    -- Convert AST node to Lua code string
    function eval._ast_to_code(ast)
        if ast.type == "number" then
            -- Handle special float values
            if ast.value ~= ast.value then return "(0/0)"  -- NaN
            elseif ast.value == math.huge then return "math.huge"
            elseif ast.value == -math.huge then return "(-math.huge)"
            else return tostring(ast.value)
            end
        elseif ast.type == "constant" then
            if ast.name == "pi" then return "math.pi"
            elseif ast.name == "e" then return "math.exp(1)"
            elseif ast.name == "inf" then return "math.huge"
            elseif ast.name == "nan" then return "(0/0)"
            end
        elseif ast.type == "variable" then
            return "(v." .. ast.name .. " or error('undefined variable: " .. ast.name .. "'))"
        elseif ast.type == "binop" then
            local left = eval._ast_to_code(ast.left)
            local right = eval._ast_to_code(ast.right)
            return "(" .. left .. " " .. ast.op .. " " .. right .. ")"
        elseif ast.type == "unary" then
            local operand = eval._ast_to_code(ast.operand)
            return "(" .. ast.op .. operand .. ")"
        elseif ast.type == "call" then
            local args = {}
            for _, arg in ipairs(ast.args) do
                table.insert(args, eval._ast_to_code(arg))
            end
            local fn = codegen_functions[ast.name] or ("math." .. ast.name)
            return fn .. "(" .. table.concat(args, ", ") .. ")"
        end
        error("unknown AST node type: " .. tostring(ast.type))
    end

    -- Generate Lua code from AST
    function eval._generate_code(ast)
        local expr_code = eval._ast_to_code(ast)

        -- Generate function with helper definitions for non-standard functions
        -- Using string concatenation to avoid multiline string indentation issues
        local lines = {
            "return (function()",
            "    local _sinh = function(x) return (math.exp(x) - math.exp(-x)) / 2 end",
            "    local _cosh = function(x) return (math.exp(x) + math.exp(-x)) / 2 end",
            "    local _tanh = function(x) return (math.exp(2*x) - 1) / (math.exp(2*x) + 1) end",
            "    local _asinh = function(x) return math.log(x + math.sqrt(x*x + 1)) end",
            "    local _acosh = function(x) return math.log(x + math.sqrt(x*x - 1)) end",
            "    local _atanh = function(x) return 0.5 * math.log((1 + x) / (1 - x)) end",
            _VERSION == "Lua 5.1"
                and "    local _log = function(x, b) return b and math.log(x) / math.log(b) or math.log(x) end"
                or "    local _log = math.log",
            "    local _log2 = function(x) return math.log(x) / math.log(2) end",
            "    local _cbrt = function(x) return x >= 0 and x^(1/3) or -((-x)^(1/3)) end",
            "    local _sign = function(x) return x > 0 and 1 or (x < 0 and -1 or 0) end",
            "    local _round = function(x) return math.floor(x + 0.5) end",
            "    local _trunc = function(x) return x >= 0 and math.floor(x) or math.ceil(x) end",
            "    local _clamp = function(x, lo, hi) return math.min(math.max(x, lo), hi) end",
            "    local _lerp = function(a, b, t) return a + (b - a) * t end",
            "    local _pow = function(x, y) return x^y end",
            "",
            "    return function(v)",
            "        v = v or {}",
            "        return " .. expr_code,
            "    end",
            "end)()"
        }
        return table.concat(lines, "\\n")
    end

    -- Compile expression to a native Lua function (codegen)
    -- Input can be: string expression, tokens array, or AST
    function eval.compile(input, options)
        options = options or {}
        local ast

        if type(input) == "string" then
            ast = eval.parse(input)
        elseif type(input) == "table" then
            if input.type then
                -- Already an AST node
                ast = input
            elseif #input > 0 then
                -- Token array: parse through eval.parse (which calls the Swift parseCallback)
                ast = eval.parse(input)
            else
                error("compile: invalid input")
            end
        else
            error("compile: expected string, tokens, or AST")
        end

        -- Validate AST for security
        eval._validate_ast(ast)

        -- AST-walking function as fallback
        local function ast_walker(vars_or_x)
            if type(vars_or_x) == "number" then
                return eval.eval_ast(ast, {x = vars_or_x})
            else
                return eval.eval_ast(ast, vars_or_x or {})
            end
        end

        -- Check for non-codegen mode or if load is not available (sandbox)
        if options.codegen == false or not load then
            return ast_walker
        end

        -- Generate Lua code
        local code = eval._generate_code(ast)

        -- Try to load and return function, fall back to AST-walker on failure
        local fn, err = load(code, "compiled_expr", "t", {math = math, error = error})
        if not fn then
            -- Fall back to AST-walking if code generation fails
            return ast_walker
        end
        return fn()
    end

    -- Substitute variables in AST with expressions (delegates to Swift/NumericSwift)
    -- Accepts numbers, expression strings, or AST nodes as replacement values
    function eval.substitute(ast, vars)
        return _substitute(ast, withoutLatexValues(vars))
    end

    -- Convert AST back to expression string (delegates to Swift/NumericSwift)
    function eval.to_string(ast)
        return _to_string(withoutLatex(ast))
    end

    -- Helper to format a number for display
    local function format_number(n, precision)
        if precision then
            return string.format("%." .. precision .. "f", n)
        end
        if n == math.floor(n) then
            return tostring(math.floor(n))
        else
            local str = string.format("%.10f", n)
            str = str:gsub("0+$", ""):gsub("%.$", "")
            return str
        end
    end

    -- Helper to get operator symbol for description
    local function op_symbol(op)
        if op == "+" then return "+"
        elseif op == "-" then return "-"
        elseif op == "*" then return "×"
        elseif op == "/" then return "÷"
        elseif op == "^" then return "^"
        else return op
        end
    end

    -- Find all variables in an AST
    local function find_variables(ast, result)
        result = result or {}
        if ast.type == "variable" then
            result[ast.name] = true
        elseif ast.type == "binop" then
            find_variables(ast.left, result)
            find_variables(ast.right, result)
        elseif ast.type == "call" then
            for _, arg in ipairs(ast.args) do
                find_variables(arg, result)
            end
        end
        return result
    end

    -- Find unknowns (variables not in the provided bindings)
    local function find_unknowns(ast, vars)
        local all_vars = find_variables(ast)
        local unknowns = {}
        for name, _ in pairs(all_vars) do
            if vars[name] == nil then
                table.insert(unknowns, name)
            end
        end
        return unknowns
    end

    -- Check if expression is linear in a variable
    local function is_linear_in(ast, var_name)
        if ast.type == "number" or ast.type == "constant" then
            return true
        elseif ast.type == "variable" then
            return true  -- x is linear in x
        elseif ast.type == "binop" then
            if ast.op == "+" or ast.op == "-" then
                return is_linear_in(ast.left, var_name) and is_linear_in(ast.right, var_name)
            elseif ast.op == "*" or ast.op == "/" then
                local left_vars = find_variables(ast.left)
                local right_vars = find_variables(ast.right)
                -- Linear if variable appears in only one side (not both)
                if left_vars[var_name] and right_vars[var_name] then
                    return false  -- x * x is not linear
                end
                if ast.op == "/" and right_vars[var_name] then
                    return false  -- neither is 1 / x
                end
                return is_linear_in(ast.left, var_name) and is_linear_in(ast.right, var_name)
            elseif ast.op == "^" then
                -- x^2 is not linear, but x^1 is, and 2^x is not linear in x for solving
                local left_vars = find_variables(ast.left)
                local right_vars = find_variables(ast.right)
                if left_vars[var_name] or right_vars[var_name] then
                    -- If variable appears in base or exponent of power, not simple linear
                    return false
                end
                return true
            end
        elseif ast.type == "call" then
            -- Function calls with variable are generally non-linear
            local arg_vars = {}
            for _, arg in ipairs(ast.args) do
                local vars_in_arg = find_variables(arg)
                for k, v in pairs(vars_in_arg) do
                    arg_vars[k] = true
                end
            end
            if arg_vars[var_name] then
                return false
            end
            return true
        end
        return true
    end

    -- Extract coefficient of variable and constant term from linear expression
    -- Returns coef, const such that expr = coef * var + const
    local function extract_linear_coefficients(ast, var_name, vars)
        if ast.type == "number" then
            return 0, ast.value
        elseif ast.type == "constant" then
            return 0, eval.constants[ast.name]
        elseif ast.type == "variable" then
            if ast.name == var_name then
                return 1, 0
            else
                local val = vars[ast.name]
                if val == nil then
                    error("undefined variable: " .. ast.name)
                end
                return 0, val
            end
        elseif ast.type == "binop" then
            local left_coef, left_const = extract_linear_coefficients(ast.left, var_name, vars)
            local right_coef, right_const = extract_linear_coefficients(ast.right, var_name, vars)

            if ast.op == "+" then
                return left_coef + right_coef, left_const + right_const
            elseif ast.op == "-" then
                return left_coef - right_coef, left_const - right_const
            elseif ast.op == "*" then
                -- (a*x + b) * (c*x + d) = ac*x^2 + (ad+bc)*x + bd
                -- For linear, one of them must have coef = 0
                if left_coef == 0 then
                    return left_const * right_coef, left_const * right_const
                elseif right_coef == 0 then
                    return right_const * left_coef, left_const * right_const
                else
                    error("non-linear term in multiplication")
                end
            elseif ast.op == "/" then
                -- (a*x + b) / c where c has no x
                if right_coef ~= 0 then
                    error("cannot divide by expression containing variable")
                end
                return left_coef / right_const, left_const / right_const
            end
        elseif ast.type == "call" then
            -- For function calls, evaluate the result (which should be constant)
            local func = eval.functions[ast.name]
            if not func then error("unknown function: " .. ast.name) end
            local arg_vals = {}
            for _, arg in ipairs(ast.args) do
                table.insert(arg_vals, eval.eval_ast(arg, vars))
            end
            local u = table.unpack or unpack
            return 0, func(u(arg_vals))
        end
        return 0, 0
    end

    -- Solve linear equation: left = right for var_name
    local function solve_linear(left_ast, right_ast, var_name, vars)
        local left_coef, left_const = extract_linear_coefficients(left_ast, var_name, vars)
        local right_coef, right_const = extract_linear_coefficients(right_ast, var_name, vars)

        -- left_coef * x + left_const = right_coef * x + right_const
        -- (left_coef - right_coef) * x = right_const - left_const
        local coef = left_coef - right_coef
        local const = right_const - left_const

        if math.abs(coef) < 1e-15 then
            if math.abs(const) < 1e-15 then
                return nil, "infinite solutions (identity)"
            else
                return nil, "no solution (contradiction)"
            end
        end

        return const / coef
    end

    -- Numerical solver using Newton-Raphson method
    local function solve_numerical(left_ast, right_ast, var_name, vars, options)
        options = options or {}
        local x0 = options.initial_guess or 1
        local tolerance = options.tolerance or 1e-10
        local max_iterations = options.max_iterations or 100
        local h = 1e-8  -- For numerical derivative

        -- Define f(x) = left(x) - right(x), we want f(x) = 0
        local function f(x)
            local v = {}
            for k, val in pairs(vars) do v[k] = val end
            v[var_name] = x
            local left_val = eval.eval_ast(left_ast, v)
            local right_val = eval.eval_ast(right_ast, v)
            return left_val - right_val
        end

        -- Numerical derivative
        local function df(x)
            return (f(x + h) - f(x - h)) / (2 * h)
        end

        local x = x0
        for i = 1, max_iterations do
            local fx = f(x)
            if math.abs(fx) < tolerance then
                return x
            end
            local dfx = df(x)
            if math.abs(dfx) < 1e-15 then
                -- Try a different starting point
                x = x + 1
            else
                x = x - fx / dfx
            end
        end

        -- Return best estimate even if not converged
        return x, "may not have converged"
    end

    -- Parse equation string into left and right ASTs
    local function parse_equation(eq_str)
        -- Find the = sign
        local eq_pos = eq_str:find("=")
        if not eq_pos then
            return nil, nil, "not an equation (no = sign)"
        end

        local left_str = eq_str:sub(1, eq_pos - 1)
        local right_str = eq_str:sub(eq_pos + 1)

        if left_str:match("^%s*$") or right_str:match("^%s*$") then
            return nil, nil, "empty side in equation"
        end

        local left_ast = eval.parse(left_str)
        local right_ast = eval.parse(right_str)

        return left_ast, right_ast
    end

    -- Solve equation for a specific variable
    function eval.solve_equation(equation, vars, options)
        vars = vars or {}
        options = options or {}

        local left_ast, right_ast, err = parse_equation(equation)
        if err then
            error("equation parse error: " .. err)
        end

        -- Find unknowns
        local left_unknowns = find_unknowns(left_ast, vars)
        local right_unknowns = find_unknowns(right_ast, vars)

        -- Combine unknowns
        local unknowns = {}
        local seen = {}
        for _, u in ipairs(left_unknowns) do
            if not seen[u] then
                table.insert(unknowns, u)
                seen[u] = true
            end
        end
        for _, u in ipairs(right_unknowns) do
            if not seen[u] then
                table.insert(unknowns, u)
                seen[u] = true
            end
        end

        -- If solve_for is specified, use that
        local solve_for = options.solve_for
        if solve_for then
            if not seen[solve_for] then
                error("variable '" .. solve_for .. "' not found in equation")
            end
            unknowns = {solve_for}
        end

        if #unknowns == 0 then
            -- No unknowns, just check if equation is satisfied
            local left_val = eval.eval_ast(left_ast, vars)
            local right_val = eval.eval_ast(right_ast, vars)
            if math.abs(left_val - right_val) < 1e-10 then
                return {satisfied = true, left = left_val, right = right_val}
            else
                return {satisfied = false, left = left_val, right = right_val}
            end
        end

        if #unknowns > 1 then
            error("equation has multiple unknowns: " .. table.concat(unknowns, ", ") .. ". Specify solve_for or provide values for all but one.")
        end

        local var_name = unknowns[1]

        -- Try analytical solution for linear equations
        local is_left_linear = is_linear_in(left_ast, var_name)
        local is_right_linear = is_linear_in(right_ast, var_name)

        if is_left_linear and is_right_linear then
            local result, msg = solve_linear(left_ast, right_ast, var_name, vars)
            if result then
                return {[var_name] = result}
            else
                return {error = msg}
            end
        end

        -- Fall back to numerical solver
        local result, msg = solve_numerical(left_ast, right_ast, var_name, vars, options)
        local solution = {[var_name] = result}
        if msg then
            solution.warning = msg
        end
        return solution
    end

    -- Extract coefficients for two variables from a linear expression
    -- Returns coef_x, coef_y, constant such that expr = coef_x * var1 + coef_y * var2 + constant
    local function extract_2var_coefficients(ast, var1, var2, vars)
        if ast.type == "number" then
            return 0, 0, ast.value
        elseif ast.type == "constant" then
            return 0, 0, eval.constants[ast.name]
        elseif ast.type == "variable" then
            if ast.name == var1 then
                return 1, 0, 0
            elseif ast.name == var2 then
                return 0, 1, 0
            else
                local val = vars[ast.name]
                if val == nil then
                    error("undefined variable: " .. ast.name)
                end
                return 0, 0, val
            end
        elseif ast.type == "binop" then
            local lx, ly, lc = extract_2var_coefficients(ast.left, var1, var2, vars)
            local rx, ry, rc = extract_2var_coefficients(ast.right, var1, var2, vars)

            if ast.op == "+" then
                return lx + rx, ly + ry, lc + rc
            elseif ast.op == "-" then
                return lx - rx, ly - ry, lc - rc
            elseif ast.op == "*" then
                -- (ax + by + c) * (dx + ey + f)
                -- For linear, at most one of the sides can have non-zero coefficients
                if (lx ~= 0 or ly ~= 0) and (rx ~= 0 or ry ~= 0) then
                    error("non-linear term in multiplication (product of variables)")
                end
                if lx == 0 and ly == 0 then
                    -- Left is constant, multiply right by left constant
                    return lc * rx, lc * ry, lc * rc
                else
                    -- Right is constant, multiply left by right constant
                    return rc * lx, rc * ly, lc * rc
                end
            elseif ast.op == "/" then
                -- (ax + by + c) / d where d is constant
                if rx ~= 0 or ry ~= 0 then
                    error("cannot divide by expression containing variable")
                end
                return lx / rc, ly / rc, lc / rc
            end
        elseif ast.type == "call" then
            -- For function calls, evaluate the result (which should be constant)
            local func = eval.functions[ast.name]
            if not func then error("unknown function: " .. ast.name) end
            local arg_vals = {}
            for _, arg in ipairs(ast.args) do
                table.insert(arg_vals, eval.eval_ast(arg, vars))
            end
            local u = table.unpack or unpack
            return 0, 0, func(u(arg_vals))
        end
        return 0, 0, 0
    end

    -- Solve 2x2 linear system using Cramer's rule
    -- Equations in form: a1*x + b1*y = c1 and a2*x + b2*y = c2
    local function solve_2x2_linear(eq1_left, eq1_right, eq2_left, eq2_right, var1, var2, vars)
        -- Extract coefficients for both equations
        local l1x, l1y, l1c = extract_2var_coefficients(eq1_left, var1, var2, vars)
        local r1x, r1y, r1c = extract_2var_coefficients(eq1_right, var1, var2, vars)

        local l2x, l2y, l2c = extract_2var_coefficients(eq2_left, var1, var2, vars)
        local r2x, r2y, r2c = extract_2var_coefficients(eq2_right, var1, var2, vars)

        -- Rearrange: left = right => left - right = 0
        -- So: (l_x - r_x)*x + (l_y - r_y)*y + (l_c - r_c) = 0
        -- Or: coef_x * x + coef_y * y = -constant
        local coef1_x = l1x - r1x
        local coef1_y = l1y - r1y
        local const1 = r1c - l1c  -- moved to right side

        local coef2_x = l2x - r2x
        local coef2_y = l2y - r2y
        local const2 = r2c - l2c  -- moved to right side

        -- System: coef1_x * x + coef1_y * y = const1
        --         coef2_x * x + coef2_y * y = const2
        -- Using Cramer's rule
        local det = coef1_x * coef2_y - coef1_y * coef2_x

        if math.abs(det) < 1e-15 then
            -- System is singular (no unique solution)
            return nil, "system has no unique solution (singular matrix)"
        end

        local det_x = const1 * coef2_y - coef1_y * const2
        local det_y = coef1_x * const2 - const1 * coef2_x

        return det_x / det, det_y / det
    end

    -- Solve system of equations
    function eval.solve_system(equations, vars, options)
        vars = vars or {}
        options = options or {}

        if type(equations) == "string" then
            -- Single equation
            return eval.solve_equation(equations, vars, options)
        end

        if #equations == 1 then
            return eval.solve_equation(equations[1], vars, options)
        end

        -- Parse all equations and collect all unknowns
        local parsed_eqs = {}
        local all_unknowns = {}
        local seen_unknowns = {}

        for i, eq in ipairs(equations) do
            local left_ast, right_ast, err = parse_equation(eq)
            if err then
                error("equation " .. i .. " parse error: " .. err)
            end
            parsed_eqs[i] = {left = left_ast, right = right_ast}

            -- Find unknowns in this equation
            local eq_unknowns = find_unknowns(left_ast, vars)
            for _, u in ipairs(find_unknowns(right_ast, vars)) do
                local found = false
                for _, existing in ipairs(eq_unknowns) do
                    if existing == u then found = true; break end
                end
                if not found then
                    table.insert(eq_unknowns, u)
                end
            end

            for _, u in ipairs(eq_unknowns) do
                if not seen_unknowns[u] then
                    table.insert(all_unknowns, u)
                    seen_unknowns[u] = true
                end
            end
        end

        -- Special case: 2 equations, 2 unknowns - use direct linear solver
        if #equations == 2 and #all_unknowns == 2 then
            local var1, var2 = all_unknowns[1], all_unknowns[2]
            local eq1, eq2 = parsed_eqs[1], parsed_eqs[2]

            -- Check if both equations are linear in both variables
            local is_eq1_linear = is_linear_in(eq1.left, var1) and is_linear_in(eq1.right, var1) and
                                  is_linear_in(eq1.left, var2) and is_linear_in(eq1.right, var2)
            local is_eq2_linear = is_linear_in(eq2.left, var1) and is_linear_in(eq2.right, var1) and
                                  is_linear_in(eq2.left, var2) and is_linear_in(eq2.right, var2)

            if is_eq1_linear and is_eq2_linear then
                local x_val, y_val = solve_2x2_linear(eq1.left, eq1.right, eq2.left, eq2.right, var1, var2, vars)
                if x_val then
                    return {[var1] = x_val, [var2] = y_val}
                else
                    return {error = y_val}  -- y_val contains error message
                end
            end
        end

        -- Fall back to iterative substitution approach
        local solutions = {}
        local current_vars = {}
        for k, v in pairs(vars) do current_vars[k] = v end

        for i, eq in ipairs(equations) do
            -- Try to solve this equation with current known values
            local ok, result = pcall(function()
                return eval.solve_equation(equations[i], current_vars, options)
            end)

            if ok then
                if result.error then
                    return result
                end
                if result.satisfied ~= nil then
                    -- Skip equations that are already satisfied
                else
                    for k, v in pairs(result) do
                        if k ~= "warning" then
                            solutions[k] = v
                            current_vars[k] = v
                        end
                    end
                end
            else
                -- Equation couldn't be solved yet, might need more variables
                -- Continue and try later equations
            end
        end

        -- If we have solutions, return them
        if next(solutions) then
            return solutions
        end

        -- If we couldn't solve any equations, report error
        error("system could not be solved with available methods")
    end

    -- Evaluate AST with step tracking
    local function eval_with_steps(ast, vars, steps, config)
        vars = vars or {}
        config = config or {}

        if ast.type == "number" then
            return ast.value
        elseif ast.type == "constant" then
            return eval.constants[ast.name]
        elseif ast.type == "variable" then
            local val = vars[ast.name]
            if val == nil then
                error("undefined variable: " .. ast.name)
            end
            return val
        elseif ast.type == "binop" then
            check_operator(ast.op)
            local left = eval_with_steps(ast.left, vars, steps, config)
            local right = eval_with_steps(ast.right, vars, steps, config)
            local result
            if ast.op == "+" then result = left + right
            elseif ast.op == "-" then result = left - right
            elseif ast.op == "*" then result = left * right
            elseif ast.op == "/" then result = left / right
            elseif ast.op == "^" then result = left ^ right
            end

            if not config.combineArithmetic or config.showIntermediates then
                local prec = config.significantDigits
                table.insert(steps, {
                    operation = "binop",
                    description = format_number(left, prec) .. " " .. op_symbol(ast.op) .. " " .. format_number(right, prec),
                    operands = {left, right},
                    result = result,
                    precision = prec,
                    subexpression = format_number(left, prec) .. " " .. ast.op .. " " .. format_number(right, prec)
                })
            end

            return result
        elseif ast.type == "call" then
            local func = eval.functions[ast.name]
            if not func then error("unknown function: " .. ast.name) end
            local arg_vals = {}
            for _, arg in ipairs(ast.args) do
                table.insert(arg_vals, eval_with_steps(arg, vars, steps, config))
            end
            local u = table.unpack or unpack
            local result = func(u(arg_vals))

            local arg_strs = {}
            local prec = config.significantDigits
            for _, v in ipairs(arg_vals) do
                table.insert(arg_strs, format_number(v, prec))
            end
            table.insert(steps, {
                operation = "call",
                description = ast.name .. "(" .. table.concat(arg_strs, ", ") .. ")",
                operands = arg_vals,
                result = result,
                precision = prec,
                subexpression = ast.name .. "(" .. table.concat(arg_strs, ", ") .. ")"
            })

            return result
        end
    end

    -- Reserved option keys (not to be confused with variable names)
    local reserved_options = {
        show_steps = true,
        variables = true,
        combineArithmetic = true,
        showIntermediates = true,
        significantDigits = true,
        solve_for = true,
        initial_guess = true,
        tolerance = true,
        max_iterations = true
    }

    -- Check if a table is a variables table (has no reserved option keys)
    local function is_variables_table(t)
        if type(t) ~= "table" then return false end
        for k, _ in pairs(t) do
            if reserved_options[k] then
                return false
            end
        end
        return true
    end

    -- Solve expression with step-by-step evaluation or solve equation for unknowns
    -- API:
    --   solve(expr) - evaluate expression or solve single equation
    --   solve(expr, vars) - with variable bindings
    --   solve(expr, vars, options) - with options like initial_guess, solve_for
    --   solve({eq1, eq2, ...}) - solve system of equations
    --   solve({eq1, eq2, ...}, vars) - system with known variables
    --   solve({eq1, eq2, ...}, vars, options) - system with options
    function eval.solve(input, arg2, arg3)
        -- Case 1: Array of equations -> solve system
        if type(input) == "table" then
            local vars = arg2 or {}
            local options = arg3 or {}
            return eval.solve_system(input, vars, options)
        end

        local expr = input

        -- Case 2: Equation (contains =)
        if expr:find("=") then
            local vars, options

            if arg3 then
                -- Three-argument form: solve(equation, variables, options)
                vars = arg2 or {}
                options = arg3
            elseif arg2 then
                -- Two-argument form: determine if arg2 is vars or options
                if is_variables_table(arg2) then
                    -- arg2 is variables (no reserved keys found)
                    vars = arg2
                    options = {}
                elseif arg2.variables then
                    -- arg2 is options with embedded variables
                    vars = arg2.variables
                    options = arg2
                else
                    -- arg2 is options, extract numeric values as vars but exclude reserved
                    vars = {}
                    for k, v in pairs(arg2) do
                        if type(v) == "number" and not reserved_options[k] then
                            vars[k] = v
                        end
                    end
                    options = arg2
                end
            else
                vars = {}
                options = {}
            end

            return eval.solve_equation(expr, vars, options)
        end

        -- Case 3: Expression evaluation (original behavior)
        -- For backward compatibility, arg2 is options
        local options = arg2 or {}
        local show_steps = options.show_steps
        local vars = options.variables or {}
        local config = {
            combineArithmetic = options.combineArithmetic,
            showIntermediates = options.showIntermediates,
            significantDigits = options.significantDigits
        }

        local ast = eval.parse(expr)

        if not show_steps then
            return eval.eval_ast(ast, vars)
        end

        local steps = {}

        table.insert(steps, {
            operation = "initial",
            description = "Initial expression",
            operands = {},
            result = nil,
            precision = config.significantDigits,
            subexpression = expr
        })

        local result = eval_with_steps(ast, vars, steps, config)

        table.insert(steps, {
            operation = "result",
            description = "Final result",
            operands = {},
            result = result,
            precision = config.significantDigits,
            subexpression = format_number(result, config.significantDigits)
        })

        return steps
    end

    -- Store in luaswift namespace
    luaswift.eval = eval

    -- Make available via require
    package.loaded["luaswift.eval"] = eval

    -- Populate math.eval namespace (create if MathSciModule hasn't run yet)
    if math then
        if type(math.eval) ~= "table" then
            math.eval = {}
        end
        -- Set metatable for callable behavior
        setmetatable(math.eval, eval_mt)
        -- Copy all functions to math.eval
        for k, v in pairs(eval) do
            math.eval[k] = v
        end
    end

    -- Legacy alias for migration convenience
    luaswift.mathexpr = eval
    package.loaded["luaswift.mathexpr"] = eval
    mathexpr_module = eval

    -- Clean up global Swift function references
    _luaswift_mathexpr_tokenize = nil
    _luaswift_mathexpr_parse = nil
    _luaswift_mathexpr_evaluate = nil
    _luaswift_mathexpr_to_string = nil
    _luaswift_mathexpr_substitute = nil
    _luaswift_mathexpr_find_variables = nil
    """
}

// Note: MathExprError is provided by NumericSwift

#endif  // LUASWIFT_NUMERICSWIFT
