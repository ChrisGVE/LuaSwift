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
      for name in ["compat", "luaswift.compat", "serialize", "luaswift.serialize"] {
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
}
