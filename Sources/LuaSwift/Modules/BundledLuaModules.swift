//
//  BundledLuaModules.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-12-20.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Location: Sources/LuaSwift/Modules/BundledLuaModules.swift
//
//  Context: Makes the pure-Lua modules of Sources/LuaSwift/LuaModules
//  (compat.lua, date.lua, serialize.lua) available to `require` (#33).
//  ModuleRegistry.install(in:) runs it as a finalization step. The sources are
//  embedded in the binary (`.embedInCode` in Package.swift) rather than read
//  from Bundle.module, whose accessor traps when the resource bundle is absent,
//  for example beside a command-line tool shipped as a bare executable.
//  date.lua is LuaDate, a third-party module: do not edit it, see NOTICE.
//
//  Neighbors:
//    ModuleRegistry.swift       — calls install(in:) after every module
//    LuaEngine+Sandbox.swift    — decides which `require` searchers remain
//    LuaModules/*.lua           — the embedded sources
//

import Foundation

/// Installs the pure-Lua modules shipped with the package as a `require` searcher.
enum BundledLuaModules {
  /// Append a searcher that resolves `compat`, `date` and `serialize`, and the
  /// same modules under their `luaswift.` names.
  ///
  /// The searcher goes last, so a module of the same name that the host provides
  /// through `package.preload` or `packagePath` takes precedence. A module's code
  /// is compiled here, but runs only when a script first requires it.
  ///
  /// - Parameter engine: The Lua engine to install in.
  /// - Throws: An error if the Lua setup code fails to run.
  static func install(in engine: LuaEngine) throws {
    let compat = String(decoding: PackageResources.compat_lua, as: UTF8.self)
    let date = String(decoding: PackageResources.date_lua, as: UTF8.self)
    let serialize = String(decoding: PackageResources.serialize_lua, as: UTF8.self)

    // Each source ends in `return <module>`, so it is a valid function body. The
    // sandbox removes `load`, which is why the sources are part of this chunk.
    try engine.run("""
      local loaders = {
      compat = function(...)
      \(compat)
      end,
      date = function(...)
      \(date)
      end,
      serialize = function(...)
      \(serialize)
      end,
      }

      local searchers = package.searchers or package.loaders
      local loaded = {}

      searchers[#searchers + 1] = function(name)
          local short = name:match("^luaswift%.(.+)$") or name
          local loader = loaders[short]
          if not loader then
              return "\\n\\tno bundled LuaSwift module '" .. name .. "'"
          end
          return function(...)
              -- Both names of a module give the same table.
              if loaded[short] == nil then loaded[short] = loader(...) end
              return loaded[short]
          end
      end
      """)
  }
}
