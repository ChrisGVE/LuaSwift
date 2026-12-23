//
//  ArrayOrderingTests.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-12-23.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Context: NaN in the functions of ArrayModule that sort, search or select
//  (issue #44), documented functions that did not exist (issue #45), and
//  counts and operands for which the module differed from NumPy (issue #48).
//  The expected results are those of NumPy, with positions counted from 1.
//

#if LUASWIFT_ARRAYSWIFT

  import XCTest

  @testable import LuaSwift

  final class ArrayOrderingTests: XCTestCase {
    private var engine: LuaEngine!

    override func setUpWithError() throws {
      engine = try LuaEngine()
      try ModuleRegistry.install(in: engine)
      try engine.run("""
        np = luaswift.array
        nan = 0/0
        mixed = np.array({nan, 1, nan, 0})
        m = np.array({{nan, 1}, {0, nan}, {2, 3}})

        -- "2: 1 nan" for an array, "1" for a number
        function show(v)
            local function text(x) return x ~= x and "nan" or string.format("%g", x) end
            if type(v) == "number" then return text(v) end
            local sizes, items = {}, {}
            for i, n in ipairs(v:shape()) do sizes[i] = text(n) end
            for i, x in ipairs(v:flatten():tolist()) do items[i] = text(x) end
            return table.concat(sizes, "x") .. ": " .. table.concat(items, " ")
        end
        """)
    }

    override func tearDown() { engine = nil }

    private func check(
      _ expression: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line
    ) {
      XCTAssertEqual(
        try engine.evaluate("return show(\(expression))").stringValue, expected, expression,
        file: file, line: line)
    }

    private func checkError(
      _ expression: String, _ text: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
      let message = try engine.evaluate(
        "local ok, e = pcall(function() return \(expression) end); return ok and 'no error' or tostring(e)"
      ).stringValue ?? ""
      XCTAssertTrue(message.contains(text), "\(expression): \(message)", file: file, line: line)
    }

    // MARK: - NaN (issue #44)

    func testSortPutsNaNLast() {
      check("np.sort(mixed)", "4: 0 1 nan nan")
      check("np.sort(m, 1)", "3x2: 0 1 2 3 nan nan")
      check("np.sort(m, 2)", "3x2: 1 nan 0 nan 2 3")
    }

    func testArgsortPutsNaNLastAndKeepsTheOrderOfEqualValues() {
      check("np.argsort(mixed)", "4: 4 2 1 3")
      check("np.argsort(np.array({2, 1, 2, 1}))", "4: 2 4 1 3")
      check("np.argsort(np.zeros({0}))", "0: ")
    }

    /// The axis was ignored.
    func testArgsortAlongAnAxis() throws {
      check("np.argsort(m, 1)", "3x2: 2 1 3 3 1 2")
      check("np.argsort(m, 2)", "3x2: 2 1 1 2 1 2")
      XCTAssertEqual(try engine.evaluate("return np.argsort(m, 1):dtype()").stringValue, "int64")
      try checkError("np.argsort(m, 3)", "axis out of range")
    }

    func testSearchsortedTreatsNaNAsTheLargestValue() {
      check("np.searchsorted(np.array({0, 1, nan}), nan)", "3")
      check("np.searchsorted(np.array({0, 1, nan}), nan, 'right')", "4")
      check("np.searchsorted(np.array({0, 1, nan, nan}), 2)", "3")
      check("np.searchsorted(np.array({0, 1, nan, nan}), 1, 'right')", "3")
      check("np.searchsorted(np.array({0, 1, 2}), nan)", "4")
    }

    func testQuantilesOfDataWithNaNAreNaN() {
      check("np.median(np.array({nan, 1, 3}))", "nan")
      check("np.median(np.array({1, 3, nan}))", "nan")
      check("np.median(m, 2)", "3: nan nan 2.5")
      check("np.percentile(np.array({1, nan, 3}), 0)", "nan")
      check("np.quantile(m, 0.5, 2)", "3: nan nan 2.5")
      check("np.quantile(np.array({4, 1, 3, 2}), 0.5)", "2.5")
    }

    func testExtremesDoNotDependOnThePositionOfNaN() {
      for data in ["{nan, 1, 3}", "{1, nan, 3}", "{3, 1, nan}"] {
        for function in ["min", "max", "ptp"] {
          check("np.\(function)(np.array(\(data)))", "nan")
        }
      }
      check("np.min(m, 2)", "3: nan nan 2")
      check("np.max(m, 1)", "2: nan nan")
      check("np.ptp(m, 2)", "3: nan nan 1")
      check("np.ptp(np.array({4, 1, 3}))", "3")
    }

    func testPositionsOfExtremesAreThoseOfTheFirstNaN() {
      for function in ["argmin", "argmax"] {
        check("np.\(function)(np.array({3, nan, 1, nan}))", "2")
        check("np.\(function)(m, 1)", "2: 1 2")
        check("np.\(function)_array(np.array({3, nan, 1}))", "1: 2")
      }
      check("np.argmin(m, 2)", "3: 1 2 1")
      check("np.argmax(m, 2)", "3: 1 2 2")
      check("np.argmax_array(np.array({3, 5, 1}))", "1: 2")
      check("np.argmin_array(np.array({3, 5, 1}))", "1: 3")
    }

    // MARK: - Documented names (issue #45)

    func testAngleAndNegative() {
      check("np.negative(np.array({1, -2, 3}))", "3: -1 2 -3")
      check(
        "np.angle(np.complex_array(np.array({1, 0}), np.array({0, 1}))) / math.pi", "2: 0 0.5")
    }

    func testAngleOfRealNumbers() {
      check("np.angle(np.array({1, -1, nan, 0})) / math.pi", "4: 0 1 nan 0")
    }

    func testRandomIntegers() throws {
      try engine.run("r = np.random.randint(-2, 3, {20, 50})")
      check("np.unique(r)", "5: -2 -1 0 1 2")
      check("np.random.randint(4, 5, {2, 2})", "2x2: 4 4 4 4")
      check("np.random.randint(0, 9, {0})", "0: ")
      XCTAssertEqual(try engine.evaluate("return r:dtype()").stringValue, "int64")
      try checkError("np.random.randint(3, 3, {2})", "greater than low")
      try checkError("np.random.randint(0, 1.5, {2})", "requires integers")
      try checkError("np.random.randint(0, 2, {-1})", "negative size")
      try checkError("np.random.randint(0, 2)", "shape")
    }

    // MARK: - Speed

    /// Each element read used to convert the whole array, so the time grew with the square of
    /// the size. A regression shows as a test that runs very long.
    func testLargeIntegerAndBooleanArrays() {
      check("np.sum(np.logical_and(np.ones({20000}, 'bool'), 1))", "20000")
      check("np.max(np.cumsum(np.ones({20000}, 'int64')))", "20000")
      check("np.sum(np.ones({200, 100}, 'int64') + np.ones({100}, 'int64'))", "40000")
      check("np.concatenate({np.ones({20000}, 'int64'), np.ones({1}, 'int64')}):size()", "20001")
      check("np.max(np.argsort(np.ones({20000, 1}, 'int64'), 1))", "20000")
    }

    // MARK: - Differences from NumPy (issue #48)

    func testDiffOfTooFewElementsIsEmpty() {
      check("np.diff(np.array({1, 2}), 2)", "0: ")
      check("np.diff(np.array({1, 2}), 2^62)", "0: ")
      check("np.diff(np.zeros({0}))", "0: ")
      check("np.diff(np.zeros({2, 3}), 4, 1)", "0x3: ")
      check("np.diff(np.array({1, 4, 9}), 2)", "1: 2")
    }

    func testBincountRefusesANegativeMinimumLength() throws {
      try checkError("np.bincount(np.array({1}), nil, -1)", "must not be negative")
    }

    func testBoolOperationsAcceptNumbersAndBooleans() throws {
      try engine.run("flags = np.array({{0, 2}, {3, 0}})")
      check("np.logical_and(flags, 1)", "2x2: 0 1 1 0")
      check("np.logical_or(false, flags)", "2x2: 0 1 1 0")
      check("np.logical_xor(flags, true)", "2x2: 1 0 0 1")
      check("flags:logical_and(0)", "2x2: 0 0 0 0")
      try checkError("np.logical_and(flags, 'x')", "expected array table")
    }
  }

#endif  // LUASWIFT_ARRAYSWIFT
