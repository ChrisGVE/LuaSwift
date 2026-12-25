# LuaSwift Documentation

[← Back to README](../README.md)

## Overview

LuaSwift is a lightweight Swift wrapper for embedding Lua in iOS and macOS applications. This documentation covers the core API, optional extension modules, and advanced usage patterns.

## Quick Navigation

| Topic | Description |
|-------|-------------|
| [Architecture](architecture.md) | How LuaSwift is structured: the LuaEngine core and its extension files, the vendored C Lua targets and version selection, module install flow, value bridging, resource limits, the sandbox model, and the optional-dependency gates |

### Core Wrapper

| Topic | Description |
|-------|-------------|
| [Core API](core-api.md) | LuaEngine, LuaValue, LuaValueServer, error handling |
| [Value Servers](value-servers.md) | Exposing Swift data to Lua (read/write) |
| [Callbacks](callbacks.md) | Registering Swift functions callable from Lua |
| [Coroutines](coroutines.md) | Creating and managing Lua coroutines |

### Advanced Usage

| Topic | Description |
|-------|-------------|
| [Threading](threading.md) | Thread safety, engine pools, async/await |
| [Engine Reuse](engine-reuse.md) | Patterns for long-running engines, state management |
| [API Stability](../Sources/LuaSwift/Documentation.docc/Articles/APIStability.md) | What may change between versions, deprecation, errors |

### Modules

| Category | Description |
|----------|-------------|
| [Module Index](modules/index.md) | Complete module reference |
| [Array](modules/array.md) | N-dimensional arrays |
| [Linear Algebra](modules/linalg.md) | Matrices, decompositions, solvers |
| [JSON](modules/json.md) | JSON encode/decode |
| [File I/O](modules/io.md) | Sandboxed file operations |
| [HTTP](modules/http.md) | HTTP client |

## Getting Started

### 1. Wrapper Only

```swift
import LuaSwift

let engine = try LuaEngine()
let result = try engine.evaluate("return 1 + 2")
print(result.numberValue!)  // 3.0
```

### 2. With Extensions

```swift
let engine = try LuaEngine()
try ModuleRegistry.install(in: engine)
try engine.run("luaswift.extend_stdlib()")

// Now all modules are available
try engine.run("""
    local m = math.linalg.matrix({{1,2},{3,4}})
    print(m:det())  -- -2
""")
```

### 3. Selective Installation

```swift
let engine = try LuaEngine()

// Install only what you need
try JSONModule.install(in: engine)
try StringXModule.install(in: engine)
```

## Architecture

For the full architecture — the `LuaEngine` core and its extension-file
decomposition, the vendored C Lua targets and version-selection mechanism, the
module install flow, value bridging, resource limits, the sandbox model, and the
optional-dependency gates (with diagrams) — see the dedicated
**[Architecture document](architecture.md)**. The tree below is a quick
orientation only.

```
LuaSwift
├── Core Wrapper (always available)
│   ├── LuaEngine        - Execute Lua code
│   ├── LuaValue         - Type-safe values
│   └── LuaValueServer   - Expose Swift data
│
└── Extension Modules (compile-time optional)
    ├── Standard Library Extensions (core)
    │   ├── stringx      → extends string.*
    │   ├── tablex       → extends table.*
    │   ├── utf8x        → extends utf8.*
    │   ├── regex        → extends string.* (ICU patterns)
    │   ├── compat       - version compatibility
    │   └── date         - dates and times (LuaDate)
    │
    ├── Data Formats (data)
    │   ├── json
    │   ├── yaml
    │   └── toml
    │
    ├── Math Namespace (math)
    │   ├── math.linalg, math.complex, math.geo
    │   ├── math.special, math.stats, math.distributions
    │   ├── math.optimize, math.integrate, math.interpolate
    │   ├── math.cluster, math.spatial, math.regress
    │   ├── math.series, math.eval, math.constants
    │   └── math.numtheory
    │
    ├── Array (array)
    │   └── array        - N-dimensional arrays
    │
    ├── Visualization (plot)
    │   └── plot         - plotting with SVG output
    │
    └── File and Network (iox, http)
        ├── iox          - sandboxed file I/O
        └── http         - HTTP client
```

## Module Dependencies

Most modules are independent, but some have dependencies:

| Module | Requires |
|--------|----------|
| math.distributions | math.special |
| math.regress | math.linalg |
| math.series | math.eval (MathExprModule) |
| math.cluster | array (internally) |
| math.spatial | array (internally) |

## Configuration Reference

The fields, their meanings, and their defaults. Every parameter carries a
default in the initializer (the signature below mirrors
`LuaEngineConfiguration.init`), so you can construct one with no arguments, set
only the fields you care about, or reach for a preset like `.default`:

```swift
LuaEngineConfiguration(
    sandboxed: Bool = true,            // removes dangerous functions
    packagePath: String? = nil,        // custom require() path
    memoryLimit: Int = 0,              // bytes for Swift modules, 0 = unlimited
    vmMemoryLimit: Int = 0,            // bytes for total Lua VM allocation, 0 = disabled
    cooperativeCancellation: Bool = true  // arm the periodic cancellation hook when no instruction limit is set
)
```

**Preset configurations:**
- `.default` - sandboxed, no memory limits (neither Swift-module nor VM)
- `.unrestricted` - full Lua access (use with caution)

## Lua Version Support

| Version | Env Variable | Notes |
|---------|--------------|-------|
| 5.4.7 | `LUASWIFT_LUA_VERSION=54` | Default, recommended |
| 5.5.0 | `55` | Latest features |
| 5.3.6 | `53` | Integer subtype |
| 5.2.4 | `52` | Goto statement |
| 5.1.5 | `51` | Maximum compatibility |

---

[← Back to README](../README.md) | [Core API →](core-api.md)
