//
//  BundledLuaModulesTests.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-12-20.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Context: `require` of the pure-Lua modules as a user of the package sees it
//  (#33): no packagePath into the source tree, unlike SerializeModuleTests.
//

import CryptoKit
import XCTest

@testable import LuaSwift

final class BundledLuaModulesTests: XCTestCase {
  private func makeEngine(_ configuration: LuaEngineConfiguration = .default) throws -> LuaEngine {
    let engine = try LuaEngine(configuration: configuration)
    try ModuleRegistry.install(in: engine)
    return engine
  }

  func testRequireWorksUnderEveryDocumentedName() throws {
    for configuration in [LuaEngineConfiguration.default, .unrestricted] {
      let engine = try makeEngine(configuration)
      for name in [
        "compat", "luaswift.compat", "serialize", "luaswift.serialize", "date", "luaswift.date",
      ] {
        XCTAssertEqual(
          try engine.evaluate("return type(require('\(name)'))").stringValue, "table", name)
      }
    }
  }

  func testModulesWorkInSandbox() throws {
    let engine = try makeEngine()
    XCTAssertEqual(
      try engine.evaluate("return 'Lua ' .. require('compat').version == _VERSION").boolValue, true)
    XCTAssertEqual(
      try engine.evaluate("""
        local s = require('serialize')
        return s.decode(s.encode({name = 'test'})).name
        """).stringValue, "test")
  }

  func testBothNamesGiveTheSameModule() throws {
    let engine = try makeEngine()
    XCTAssertEqual(
      try engine.evaluate("return require('compat') == require('luaswift.compat')").boolValue, true)
  }

  func testUnknownModuleStillFails() throws {
    let engine = try makeEngine()
    XCTAssertEqual(
      try engine.evaluate("return (pcall(require, 'no_such_module'))").boolValue, false)
  }

  /// The bundled searcher is last, so it cannot replace a module of the host.
  func testHostModuleTakesPrecedence() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("luaswift-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try "return {origin = 'host'}".write(
      to: directory.appendingPathComponent("compat.lua"), atomically: true, encoding: .utf8)

    let engine = try makeEngine(.init(sandboxed: true, packagePath: directory.path, memoryLimit: 0))
    XCTAssertEqual(
      try engine.evaluate("return require('compat').origin").stringValue, "host")
    XCTAssertEqual(
      try engine.evaluate("return type(require('serialize'))").stringValue, "table")
  }

  // MARK: - LuaDate

  /// LuaDate ships as its authors released it. NOTICE records the same checksum.
  func testLuaDateIsTheUnmodifiedRelease() {
    let digest = SHA256.hash(data: Data(PackageResources.date_lua))
    XCTAssertEqual(
      digest.map { String(format: "%02x", $0) }.joined(),
      "8dc37dc4ed19c5265e46728c54335baba8f211f0122e8568412411dd1a0c06cd")
  }

  func testLuaDateInSandbox() throws {
    let engine = try makeEngine()
    let cases = [
      ("date('2026-12-22T17:30:00+01:00'):fmt('${iso}')", "2026-12-22T16:30:00"),
      ("date(1797960600):fmt('${iso}')", "2026-12-22T17:30:00"),
      ("date('2026-12-22'):adddays(10):fmt('%Y-%m-%d')", "2027-01-01"),
      ("string.format('%d', date('2026-12-22T17:30:00.123456Z'):getticks())", "123456"),
      ("string.format('%d', date.diff('2026-12-22', '2026-12-20'):spandays())", "2"),
      ("tostring(date('2026-12-22') > date('2026-12-20'))", "true"),
    ]
    for (expression, expected) in cases {
      XCTAssertEqual(
        try engine.evaluate("local date = require('date'); return \(expression)").stringValue,
        expected, expression)
    }
  }

  func testLuaDateIsNotAGlobal() throws {
    let engine = try makeEngine()
    XCTAssertEqual(
      try engine.evaluate("require('date'); return rawget(_G, 'date') == nil").boolValue, true)
  }
}
