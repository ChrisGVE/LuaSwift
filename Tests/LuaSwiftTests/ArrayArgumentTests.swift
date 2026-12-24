//
//  ArrayArgumentTests.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-12-23.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Context: Unusual arguments of ArrayModule (issue #40). Each of them used to
//  end the process, so a regression shows as a crash of the test run. The
//  expected results are those of NumPy. The second part tests complex arrays
//  in the functions that move elements, and joining and splitting 1-D arrays.
//

#if LUASWIFT_ARRAYSWIFT

  import XCTest

  @testable import LuaSwift

  final class ArrayArgumentTests: XCTestCase {
    private var engine: LuaEngine!

    override func setUpWithError() throws {
      engine = try LuaEngine()
      try ModuleRegistry.install(in: engine)
      try engine.run("""
        np = luaswift.array
        nan = 0/0
        a = np.array({1, 2, 3, 4})
        m = np.array({{1, 2}, {3, 4}})
        none = np.zeros({0})
        c = np.complex_array(np.array({1, 2, 3, 4}), np.array({5, 6, 7, 8}))
        cm = np.complex_array(m, np.array({{5, 6}, {7, 8}}))

        local function numbers(a)
            local out = {}
            for i, x in ipairs(a:flatten():tolist()) do out[i] = x ~= x and "nan" or string.format("%g", x) end
            return table.concat(out, " ")
        end
        -- "2x2: 1 2 3 4", for a complex array "2x2: 1 2 3 4 | 5 6 7 8"
        local function show(v)
            if type(v) == "number" then return v ~= v and "nan" or string.format("%g", v) end
            if v._data then
                local sizes = {}
                for i, n in ipairs(v:shape()) do sizes[i] = string.format("%d", n) end
                local text = table.concat(sizes, "x") .. ": " .. numbers(v:real())
                if v:iscomplex() then text = text .. " | " .. numbers(v:imag()) end
                return text
            end
            local out = {}
            for i, item in ipairs(v) do out[i] = show(item) end
            return table.concat(out, "; ")
        end
        _G.show = show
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

    // MARK: - Shapes and sizes

    func testNegativeSizesRaiseAnError() throws {
      for call in [
        "np.zeros({-1})", "np.zeros(-1)", "np.zeros({-1}, 'int64')", "np.ones({-2, -2})",
        "np.ones({-1}, 'bool')", "np.full({-1}, 1)", "np.full({-1}, 1, 'int64')", "np.empty({-1})",
        "np.eye(-1)", "np.eye(2, -1)", "np.identity(-1)", "np.random.rand({-1})",
        "np.random.randn({-1})", "a:reshape({-2, -2})", "np.tile(a, -1)", "np.tile(a, {2, -1})",
      ] {
        try checkError(call, "negative size")
      }
      try checkError("np.pad(a, -3)", "negative or too large")
      try checkError("np.pad(a, {-9, 0})", "negative or too large")
      try checkError("np.pad(m, {{1, 1}, {0, -5}})", "negative or too large")
    }

    func testSizesBeyondTheMemoryRaiseAnError() throws {
      for call in [
        "np.zeros({1e10, 1e10})", "np.zeros({1e15})", "np.zeros({0, 1e10, 1e10})",
        "np.ones({1e15}, 'int64')", "np.full({1e15}, 1)", "np.empty({1e15})", "np.eye(1e10)",
        "np.identity(1e10)", "np.random.rand({1e15})", "np.random.randn({1e15})",
        "np.arange(0, 1e18, 1)", "np.linspace(0, 1, 1e15)", "np.tile(a, 1e15)", "np.tile(a, 9e18)",
        "np.rep(a, 1e15)", "np.rep(m, 1e15, 1)", "np.rep(m, 9e18, 2)", "np.pad(a, 1e8 * 1e7)",
        "np.diag(a, 1e8)", "np.diag(a, -2^63)", "np.bincount(np.array({1e18}))",
        "np.bincount(a, nil, 1e15)", "np.histogram(a, 1e15)", "np.fft.fftfreq(1e15)",
      ] {
        try checkError(call, "too large")
      }
      try checkError("np.arange(0, 1e300, 1)", "too many values")
      try checkError("np.arange(0, 1/0)", "finite")
      try checkError("np.arange(nan, 1)", "finite")
      try checkError("np.zeros((function() local s = {} for i = 1, 65 do s[i] = 1 end return s end)())",
        "more than 64 dimensions")
    }

    func testResultsOfBroadcastingBeyondTheMemoryRaiseAnError() throws {
      try engine.run("row = np.zeros({1, 200000}); column = np.zeros({200000, 1}); flat = np.zeros({200000})")
      for call in ["row + column", "np.outer(flat, flat)", "np.dot(column, row)"] {
        try checkError(call, "too large")
      }
    }

    func testShapesMustConsistOfIntegers() throws {
      try checkError("np.zeros({2, 1.5})", "only integers")
      try checkError("np.zeros({2, 1e300})", "only integers")
      try checkError("np.zeros({})", "invalid shape")
      try checkError("np.eye(2, 1e300)", "must be an integer")
      try checkError("np.linspace(0, 1, 2.5)", "must be an integer")
    }

    func testTablesOfDifferentDepthRaiseAnError() throws {
      for table in ["{1, {2, 3}}", "{{1, 2}, 3}", "{{1}, {{2}}}", "{{1, 2}, {3}}"] {
        try checkError("np.array(\(table))", "inconsistent dimensions")
        try checkError("np.array(\(table), 'int64')", "inconsistent dimensions")
      }
      try checkError(
        "np.array({'2026-12-22', {'2026-12-23', '2026-12-24'}}, 'date')", "inconsistent dimensions")
      try checkError("np.array({1, {}})", "empty or non-array table")
      check("np.array({{{1, 2}}, {{3, 4}}})", "2x1x2: 1 2 3 4")
    }

    func testArraysOfAScriptWithAWrongShapeRaiseAnError() throws {
      for shape in ["{-2, -2}", "{1e10, 1e10}", "{3}"] {
        let array = "np._wrap({shape = \(shape), data = {1, 2, 3, 4}, dtype = 'float64'})"
        try checkError("np.sum(\(array))", "array: ")
        try checkError("np.logical_not(\(array))", "array: ")
      }
    }

    func testEmptyArraysStayPossible() {
      check("np.zeros({0})", "0: ")
      check("np.zeros({0, 3})", "0x3: ")
      check("np.tile(a, 0)", "0: ")
      check("np.arange(5, 0)", "0: ")
    }

    // MARK: - Ranges

    /// Adding up 0.1 gave eleven values.
    func testArangeDoesNotAddUpRoundingErrors() {
      check("np.arange(0, 1, 0.1):size()", "10")
      check("np.arange(5, 0, -2)", "3: 5 3 1")
      // A step below the precision of the start value never ended
      check("np.arange(1e18, 1e18 + 512, 128):size()", "4")
      check("np.arange(1e18, 1e18 + 128, 32):size()", "4")
    }

    // MARK: - Indices and axes

    func testIndicesOutOfRangeRaiseAnError() throws {
      try checkError("a:get(1e300)", "must be integers")
      try checkError("a:get(-2^63)", "out of bounds")
      try checkError("a:set(-2^63, 1)", "out of bounds")
      try checkError("np.roll(a, 2^63)", "must be an integer")
      try checkError("np.gather(a, {5})", "out of bounds")
      try checkError("np.gather(a, {0})", "out of bounds")
      try checkError("np.gather(a, {-5})", "out of bounds")
      try checkError("np.insert(m, 9, 5, 1)", "out of bounds")
      try checkError("np.insert(m, 0, 5, 1)", "out of bounds")
      try checkError("np.delete(m, 9, 1)", "out of bounds")
      try checkError("m:transpose({9, 1})", "every axis once")
      try checkError("m:transpose({1, 1})", "every axis once")
      check("np.gather(a, {-1, 1})", "2: 4 1")
      check("np.insert(m, 3, 5, 1)", "3x2: 1 2 3 4 5 5")
    }

    func testAxesOutOfRangeRaiseAnError() throws {
      for function in [
        "sum", "mean", "std", "var", "min", "max", "argmin", "argmax", "prod", "median", "ptp",
        "cumsum", "cumprod", "sort", "flip",
      ] {
        try checkError("np.\(function)(m, -2^63)", "axis out of")
        try checkError("np.\(function)(m, 3)", "axis out of")
      }
      for axis in ["0", "4", "-2^63"] {
        try checkError("np.stack({a, a}, \(axis))", "axis out of bounds")
        try checkError("np.concatenate({a, a}, \(axis))", "axis out of bounds")
        try checkError("np.split(a, 2, \(axis))", "axis out of bounds")
        try checkError("np.gradient(m, 1, \(axis))", "axis out of bounds")
        try checkError("np.diff(m, 1, \(axis))", "axis out of bounds")
        try checkError("np.rep(m, 2, \(axis))", "axis out of bounds")
        try checkError("np.roll(m, 1, \(axis))", "axis out of bounds")
      }
      check("np.stack({a, a}, 2):shape()", "4; 2")
    }

    /// `any` and `all` counted the axis from 0, and ignored one that is not an integer.
    func testAnyAndAllCountTheAxisFromOne() throws {
      try engine.run("flags = np.array({{0, 1, 0}, {0, 1, 1}})")
      check("np.any(flags, 1)", "3: 0 1 1")
      check("np.any(flags, 2)", "2: 1 1")
      check("np.all(flags, 1)", "3: 0 1 0")
      check("np.all(flags, 2)", "2: 0 0")
      for function in ["any", "all"] {
        for axis in ["0", "3", "-2^63"] {
          try checkError("np.\(function)(flags, \(axis))", "axis out of bounds")
        }
        try checkError("np.\(function)(flags, 1.5)", "must be an integer")
        try checkError("np.\(function)(flags, 'x')", "must be an integer")
      }
    }

    func testDeletingEverythingGivesAnEmptyArray() {
      check("np.delete(np.array({1, 2, 3}), {1, 2, 3}, 1)", "0: ")
      check("np.delete(m, {1, 2}, 1)", "0x2: ")
      check("np.delete(m, {1, 2}, 2)", "2x0: ")
      check("np.delete(c, {1, 2, 3, 4}, 1)", "0:  | ")
    }

    func testDiagonalsOutsideOfTheMatrixAreEmpty() {
      for offset in ["9", "-9", "2", "-2", "2^62", "-2^63"] {
        check("np.diagonal(m, \(offset))", "0: ")
        check("np.diag(m, \(offset))", "0: ")
        check("np.trace(m, \(offset))", "0")
      }
      check("np.diagonal(m, 1)", "1: 2")
      check("np.diagonal(m, -1)", "1: 3")
      check("np.diagonal(np.array({{1, 2, 3}, {4, 5, 6}}), 1)", "2: 2 6")
      check("np.eye(2, 2, 2^62)", "2x2: 0 0 0 0")
      check("np.eye(2, 2, -2^63)", "2x2: 0 0 0 0")
    }

    // MARK: - Splitting

    func testSplitFollowsNumPyForUnusualIndices() throws {
      try checkError("np.split(a, 0)", "must be positive")
      try checkError("np.split(a, -1)", "must be positive")
      try checkError("np.split(a, 3)", "not evenly divisible")
      try checkError("np.split(a, 'x')", "table of integers")
      check("np.split(a, {9})", "4: 1 2 3 4; 0: ")
      check("np.split(a, {3, 1})", "3: 1 2 3; 0: ; 3: 2 3 4")
      check("np.split(a, {-1})", "3: 1 2 3; 1: 4")
      check("np.split(a, {1, 3})", "1: 1; 2: 2 3; 1: 4")
    }

    // MARK: - Statistics

    func testHistogramChecksBinsAndValues() throws {
      try checkError("np.histogram(a, 0)", "must be positive")
      try checkError("np.histogram(a, -1)", "must be positive")
      try checkError("np.histogram(np.array({nan, 1}), 3)", "NaN")
      try checkError("np.histogram(np.array({1/0, 1}), 3)", "cannot divide the range")
      try checkError("np.histogram(np.array({0, 5e-324}), 10)", "cannot divide the range")
      try checkError("np.histogram(a, 2, {4, 1})", "cannot divide the range")
      check("(np.histogram(np.array({nan, 1, 4}), 3, {1, 4}))", "3: 1 0 1")
      check("(np.histogram(a, 2))", "2: 2 2")
    }

    func testStatisticsOfNaNAndOfEmptyArrays() throws {
      try checkError("np.percentile(a, nan)", "between 0 and 100")
      try checkError("np.quantile(a, nan)", "between 0 and 1")
      try checkError("np.bincount(np.array({nan}))", "non-negative integers")
      try checkError("np.bincount(np.array({1e300}))", "non-negative integers")
      check("np.median(none)", "nan")
      check("np.median(np.zeros({2, 0}), 2)", "2: nan nan")
      check("np.roll(none, 1)", "0: ")
      check("np.roll(np.zeros({0, 2}), 1, 1)", "0x2: ")
      for function in ["cumsum", "cumprod", "sort"] {
        check("np.\(function)(none, 1)", "0: ")
        check("np.\(function)(np.zeros({2, 0}), 1)", "2x0: ")
      }
      check("np.dot(np.zeros({2, 0}), np.zeros({0, 2}))", "2x2: 0 0 0 0")
      check("np.dot(np.zeros({2, 0}), none)", "2: 0 0")
    }

    func testBincountOfAnEmptyArray() {
      check("np.bincount(none)", "0: ")
      check("np.bincount(none, nil, 3)", "3: 0 0 0")
    }

    func testUniqueCountsAllNaNAsOneValue() {
      check("{np.unique(np.array({nan, 2, 1, nan, 2}), true, true, true)}",
        "3: 1 2 nan; 3: 3 2 1; 5: 3 2 1 3 2; 3: 1 2 2")
      check("np.unique(none)", "0: ")
    }

    func testSignalsMustNotBeEmpty() throws {
      for function in ["correlate", "convolve"] {
        try checkError("np.\(function)(a, none)", "must not be empty")
        try checkError("np.\(function)(none, a)", "must not be empty")
      }
      try checkError("np.pad(none, 1, 'wrap')", "empty array")
      try checkError("np.pad(none, 1, 'edge')", "empty array")
      try checkError("np.pad(a, 1, 'unknown')", "mode must be")
      check("np.pad(none, 1)", "2: 0 0")
      check("np.pad(a, {1, 2})", "7: 0 1 2 3 4 0 0")
      check("np.pad(m, {{1, 0}})", "3x2: 0 0 1 2 3 4")
    }

    // MARK: - Masks and transforms

    func testMasksMustFitTheArray() throws {
      try checkError("np.getmask(a, np.array({1, 0}))", "mask has 2 elements")
      try checkError("np.maskset(a, np.array({1, 0}), 5)", "mask has 2 elements")
      try checkError("np.logical_and(a, np.array({1, 0}))", "cannot broadcast")
      try checkError("np.logical_or(a, np.array({1, 0}))", "cannot broadcast")
      try checkError("np.logical_xor(a, np.array({1, 0}))", "cannot broadcast")
      check("np.logical_and(m, np.array({1, 0}))", "2x2: 1 0 1 0")
    }

    func testTransformsCheckTheirInput() throws {
      try checkError("np.fft.fft(cm)", "must be 1-D")
      try checkError("np.fft.ifft(cm)", "must be 1-D")
      try checkError("np.fft.rfft(m)", "must be 1-D")
      try checkError("np.fft.fft2(c)", "must be 2-D")
      try checkError("np.fft.ifft2(c)", "must be 2-D")
      try checkError("np.fft.rfft(none)", "must not be empty")
      try checkError("np.fft.fft(np.complex_array(none, none))", "must not be empty")
      try checkError("np.fft.fftfreq(1e300)", "requires n")
      try checkError("np.fft.fftfreq(nan)", "requires n")
    }

    // MARK: - Complex arrays

    func testFunctionsThatMoveElementsKeepTheImaginaryPart() {
      check("np.concatenate({c, a})", "8: 1 2 3 4 1 2 3 4 | 5 6 7 8 0 0 0 0")
      check("np.stack({a, c}, 1)", "2x4: 1 2 3 4 1 2 3 4 | 0 0 0 0 5 6 7 8")
      check("np.split(c, 2)", "2: 1 2 | 5 6; 2: 3 4 | 7 8")
      check("np.tile(c, 2)", "8: 1 2 3 4 1 2 3 4 | 5 6 7 8 5 6 7 8")
      check("np.rep(cm, 2, 1)", "4x2: 1 2 1 2 3 4 3 4 | 5 6 5 6 7 8 7 8")
      check("np.flip(c)", "4: 4 3 2 1 | 8 7 6 5")
      check("np.roll(c, 1)", "4: 4 1 2 3 | 8 5 6 7")
      check("np.delete(c, 2)", "3: 1 3 4 | 5 7 8")
      check("np.pad(c, 1)", "6: 0 1 2 3 4 0 | 0 5 6 7 8 0")
      check("np.pad(c, 1, 'constant', 9)", "6: 9 1 2 3 4 9 | 0 5 6 7 8 0")
      check("np.diagonal(cm)", "2: 1 4 | 5 8")
      check("c:reshape({2, 2})", "2x2: 1 2 3 4 | 5 6 7 8")
      check("cm:flatten()", "4: 1 2 3 4 | 5 6 7 8")
      check("cm:T()", "2x2: 1 3 2 4 | 5 7 6 8")
      check("c:expand_dims(0)", "1x4: 1 2 3 4 | 5 6 7 8")
      check("c:expand_dims(0):squeeze()", "4: 1 2 3 4 | 5 6 7 8")
      check("c:copy()", "4: 1 2 3 4 | 5 6 7 8")
      check("np.where(np.array({1, 0, 1, 0}), c, 9)", "4: 1 9 3 9 | 5 0 7 0")
    }

    func testInsertStoresComplexValues() {
      check("np.insert(c, 1, 9)", "5: 9 1 2 3 4 | 0 5 6 7 8")
      check(
        "np.insert(a, 1, np.complex_array(np.array({9}), np.array({7})))",
        "5: 9 1 2 3 4 | 7 0 0 0 0")
      // `luaswift.complex` is part of the build with NumericSwift
      #if LUASWIFT_NUMERICSWIFT
        check("np.insert(a, 1, require('luaswift.complex').new(9, 7))", "5: 9 1 2 3 4 | 7 0 0 0 0")
      #endif
    }

    // MARK: - Joining and splitting 1-D arrays

    func testStackingOneDimensionalArrays() {
      check("np.hstack({a, a})", "8: 1 2 3 4 1 2 3 4")
      check("np.vstack({a, a})", "2x4: 1 2 3 4 1 2 3 4")
      check("np.vstack({m, np.array({5, 6})})", "3x2: 1 2 3 4 5 6")
      check("np.hstack({m, m})", "2x4: 1 2 1 2 3 4 3 4")
      check("np.hsplit(a, 2)", "2: 1 2; 2: 3 4")
      check("np.hsplit(m, 2)", "2x1: 1 3; 2x1: 2 4")
      check("np.vstack({c, c})", "2x4: 1 2 3 4 1 2 3 4 | 5 6 7 8 5 6 7 8")
    }
  }

#endif  // LUASWIFT_ARRAYSWIFT
