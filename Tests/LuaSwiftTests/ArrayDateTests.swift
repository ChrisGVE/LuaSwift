//
//  ArrayDateTests.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-12-22.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Context: Date arrays (dtype "date") of ArrayModule, whose elements are
//  LuaDate objects on the Lua side and seconds since 1970 in storage.
//

#if LUASWIFT_ARRAYSWIFT

  import XCTest

  @testable import LuaSwift

  final class ArrayDateTests: XCTestCase {
    private var engine: LuaEngine!

    override func setUpWithError() throws {
      engine = try LuaEngine()
      try ModuleRegistry.install(in: engine)
      try engine.run("""
        np = luaswift.array
        date = require("date")
        function iso(d) return d:fmt("${iso}") end
        function join(a)
            local out = {}
            for i, d in ipairs(a:tolist()) do out[i] = type(d) == "table" and iso(d) or string.format("%g", d) end
            return table.concat(out, " ")
        end
        days = np.array({"2026-12-22", "2026-12-20", "2026-12-21"}, {dtype = "date"})
        """)
    }

    override func tearDown() { engine = nil }

    private func check(
      _ expression: String, _ expected: String, file: StaticString = #filePath, line: UInt = #line
    ) {
      XCTAssertEqual(
        try engine.evaluate("return tostring(\(expression))").stringValue, expected, expression,
        file: file, line: line)
    }

    private func checkError(
      _ code: String, contains text: String, file: StaticString = #filePath, line: UInt = #line
    ) throws {
      let message = try engine.evaluate(
        "local ok, e = pcall(function() \(code) end); return ok and 'no error' or tostring(e)"
      ).stringValue ?? ""
      XCTAssertTrue(message.contains(text), "\(code): \(message)", file: file, line: line)
    }

    // MARK: Creation and reading

    func testTextSecondsAndObjectsAreAccepted() {
      check(
        "join(np.array({'2026-12-22T17:30:00Z', 1797960600, date('2026-12-22T17:30:00')}, {dtype = 'date'}))",
        "2026-12-22T17:30:00 2026-12-22T17:30:00 2026-12-22T17:30:00")
      check("np.array({0}, 'date'):dtype()", "date")
    }

    func testDateObjectsNeedNoDtype() {
      check("np.array({date('2026-12-22')}):dtype()", "date")
      check("np.array({{date('2026-12-22')}, {date('2026-12-23')}}):dtype()", "date")
      check("np.array({1, 2}):dtype()", "float64")
    }

    func testElementsAreLuaDateObjects() {
      check("iso(days:get(1):addmonths(1))", "2027-01-22T00:00:00")
      check("iso(days:get(1))", "2026-12-22T00:00:00")
      check("days:get(1) == date('2026-12-22')", "true")
    }

    func testTextForms() {
      for (text, expected) in [
        ("2026-12-22", "2026-12-22T00:00:00"),
        ("2026-12-22T17:30", "2026-12-22T17:30:00"),
        ("2026-12-22 17:30:05", "2026-12-22T17:30:05"),
        ("2026-12-22T17:30:00+01:00", "2026-12-22T16:30:00"),
        ("2026-12-22T17:30:00-0530", "2026-12-22T23:00:00"),
        ("2026-12-22T00:30:00+02", "2026-12-21T22:30:00"),
        ("2024-02-29", "2024-02-29T00:00:00"),
        ("1850-06-01T12:00:00Z", "1850-06-01T12:00:00"),
      ] {
        check("join(np.array({'\(text)'}, 'date'))", expected)
      }
    }

    func testMicrosecondsSurvive() {
      for text in ["2026-12-22T17:30:00.123456", "1969-12-31T23:59:59.999999", "1900-01-01T00:00:00.000001"] {
        check("np.array({'\(text)Z'}, 'date'):get(1) == date('\(text)')", "true")
        check("np.array({date('\(text)')}):get(1) == date('\(text)')", "true")
      }
    }

    func testImpossibleDatesAreRejected() throws {
      for text in [
        "2026-13-01", "2026-02-30", "2025-02-29", "2026-00-10", "2026-12-00", "2026-12-22T24:00",
        "2026-12-22T10:60", "2026-12-22T10:00:61", "2026-12-22T10:00+25:00", "2026-12-22x",
        "22.12.2026", "not a date", "",
      ] {
        try checkError("np.array({'\(text)'}, 'date')", contains: "not an ISO 8601 date")
      }
      try checkError("np.array({0/0}, 'date')", contains: "not a date")
      try checkError("np.array({math.huge}, 'date')", contains: "not a date")
      try checkError("np.array({true}, 'date')", contains: "not a date")
    }

    func testOtherDtypesOfArray() throws {
      check("np.array({1, 2}, {dtype = 'complex128'}):dtype()", "complex128")
      check("np.array({1.7, 2}, {dtype = 'int64'}):get(1) == 1", "true")
      check("np.array({0, 3}, {dtype = 'bool'}):get(2) == 1", "true")
      check("np.array({1}, {}):dtype()", "float64")
      try checkError("np.array({1}, {dtype = 'datetime'})", contains: "unknown dtype")
      try checkError("np.array({0/0}, {dtype = 'int64'})", contains: "int64")
    }

    func testSetAndFull() throws {
      check("join(days:copy():set(1, '2027-01-01'))", "2027-01-01T00:00:00 2026-12-20T00:00:00 2026-12-21T00:00:00")
      check("iso(days:copy():set(1, date('2027-01-01')):get(1))", "2027-01-01T00:00:00")
      try checkError("days:copy():set(1, 'soon')", contains: "not an ISO 8601 date")
      check("join(np.full({2}, '2026-12-22', 'date'))", "2026-12-22T00:00:00 2026-12-22T00:00:00")
      check("join(np.zeros({1}, 'date'))", "1970-01-01T00:00:00")
    }

    // MARK: Arithmetic

    func testArithmetic() throws {
      check("join(days + 86400)", "2026-12-23T00:00:00 2026-12-21T00:00:00 2026-12-22T00:00:00")
      check("join(86400 + days)", "2026-12-23T00:00:00 2026-12-21T00:00:00 2026-12-22T00:00:00")
      check("join(days - 86400)", "2026-12-21T00:00:00 2026-12-19T00:00:00 2026-12-20T00:00:00")
      check("(days - days):dtype()", "float64")
      check("join((days - date('2026-12-20')) / 86400)", "2 0 1")
      check("join(np.diff(days) / 86400)", "-2 1")
      check(
        "join(np.array({'2026-12-30'}, 'date') + np.arange(0, 3) * 86400)",
        "2026-12-30T00:00:00 2026-12-31T00:00:00 2027-01-01T00:00:00")
      try checkError("return days + days", contains: "cannot add two dates")
      try checkError("return 5 - days", contains: "cannot subtract a date from a number")
      try checkError("return days + 0/0", contains: "not a date")
    }

    // MARK: Comparison, order and selection

    func testComparison() throws {
      check("join(np.greater(days, date('2026-12-20')))", "1 0 1")
      check("join(np.less_equal(days, '2026-12-21'))", "0 1 1")
      check("join(np.equal(days, days))", "1 1 1")
      check("days == days:copy()", "true")
      check("np.zeros({1}, 'date') == np.zeros({1})", "false")
      try checkError("return np.less(days, np.array({1, 2, 3}))", contains: "cannot mix dates")
      try checkError("return np.less(np.array({1}), date('2026-12-20'))", contains: "cannot mix dates")
    }

    func testOrder() {
      check("join(np.sort(days))", "2026-12-20T00:00:00 2026-12-21T00:00:00 2026-12-22T00:00:00")
      check("np.argsort(days) == np.argsort(np.array({22, 20, 21}))", "true")
      check("iso(days:min())", "2026-12-20T00:00:00")
      check("iso(np.max(days))", "2026-12-22T00:00:00")
      check("join(np.array({{'2026-12-22', '2026-12-20'}}, 'date'):min(2))", "2026-12-20T00:00:00")
      check("days:argmax() == 1", "true")
      check("np.ptp(days) == 2 * 86400", "true")
      check("np.searchsorted(np.sort(days), '2026-12-21') == np.searchsorted(np.array({20, 21, 22}), 21)", "true")
    }

    func testSelectionAndShape() {
      let all = "2026-12-22T00:00:00 2026-12-20T00:00:00 2026-12-21T00:00:00"
      check("join(days:copy())", all)
      check("join(days:reshape({3, 1}):flatten())", all)
      check("join(days:reshape({3, 1}):T():squeeze())", all)
      check("join(days:slice(2, 3))", "2026-12-20T00:00:00 2026-12-21T00:00:00")
      check("days:slice(100):dtype() .. ' ' .. #days:slice(100):tolist()", "date 0")
      check("join(np.getmask(days, np.greater(days, '2026-12-21')))", "2026-12-22T00:00:00")
      check("join(np.gather(days, {3}))", "2026-12-21T00:00:00")
      check("iso(np.get_neg(days, -1))", "2026-12-21T00:00:00")
      check("join(np.flip(days))", "2026-12-21T00:00:00 2026-12-20T00:00:00 2026-12-22T00:00:00")
      check("join(np.concatenate({np.gather(days, {1}), np.gather(days, {2})}))", "2026-12-22T00:00:00 2026-12-20T00:00:00")
      check("np.stack({days, days}):dtype()", "date")
      check("join(np.split(days, 3)[2])", "2026-12-20T00:00:00")
      check("join(np.delete(days, 1))", "2026-12-20T00:00:00 2026-12-21T00:00:00")
      check("join(np.where(np.less(days, '2026-12-21'), date('2027-01-01'), days))",
        "2026-12-22T00:00:00 2027-01-01T00:00:00 2026-12-21T00:00:00")
      check("join(np.maskset(days:copy(), np.less(days, '2026-12-21'), '2027-01-01'))",
        "2026-12-22T00:00:00 2027-01-01T00:00:00 2026-12-21T00:00:00")
      check("join(np.insert(np.gather(days, {1}), 1, '2026-01-01'))", "2026-01-01T00:00:00 2026-12-22T00:00:00")
    }

    func testSets() throws {
      check("join(np.unique(np.array({'2026-12-22', '2026-12-20', '2026-12-22'}, 'date')))",
        "2026-12-20T00:00:00 2026-12-22T00:00:00")
      check("select(1, np.unique(days, true)):dtype() .. ' ' .. select(2, np.unique(days, true)):dtype()", "date float64")
      check("join(np.intersect1d(days, np.gather(days, {1})))", "2026-12-22T00:00:00")
      check("join(np.in1d(days, np.gather(days, {1})))", "1 0 0")
      try checkError("return np.concatenate({days, np.array({1})})", contains: "cannot mix dates")
    }

    // MARK: Everything else

    func testOtherOperationsRejectDates() throws {
      for code in [
        "days * 2", "-days", "days:sum()", "days:mean()", "np.sqrt(days)", "np.median(days)",
        "np.cumsum(days)", "days:dot(days)", "np.fft.fft(days)", "np.zeros_like(days)",
        "np.logical_not(days)",
      ] {
        try checkError("return \(code)", contains: "does not support dates")
      }
    }

    func testDateModuleIsLoadedOnlyWhenNeeded() throws {
      let engine = try LuaEngine()
      try ModuleRegistry.install(in: engine)
      try engine.run("package.preload['luaswift.date'] = function() error('loaded') end")
      XCTAssertEqual(
        try engine.evaluate("return luaswift.array.array({1, 2}):sum()").numberValue, 3)
    }
  }

#endif  // LUASWIFT_ARRAYSWIFT
