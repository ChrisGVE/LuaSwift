# API Stability

Versioning policy and compatibility guarantees.

## Semantic Versioning

LuaSwift follows [Semantic Versioning](https://semver.org/):

- **Major** (1.0.0 → 2.0.0): Breaking API changes
- **Minor** (1.1.0 → 1.2.0): New features, backward compatible
- **Patch** (1.1.0 → 1.1.1): Bug fixes, backward compatible

The sections below are about the Swift API. They do not cover the functions that the modules give to Lua scripts. A bug fix there can change a result, or raise an error for an argument that was accepted by mistake. `CHANGELOG.md` lists these changes.

## Stability Tiers

- **Stable**: Will not change without a major version bump and deprecation period. This is every public API that is not marked as provisional or experimental.
- **Provisional**: May change in minor versions. Documented as such in DocC. At present this is the plot module, which its page calls experimental: <doc:PlotModule>.

## Deprecation Policy

When an API must change:

1. The old API is marked `@available(*, deprecated, renamed:)` or `@available(*, deprecated, message:)`
2. The replacement is available in the same release
3. The deprecated API is removed in the next major version

## Errors

The errors that a function throws are described in the *Throws* section of its documentation:

- A new case of ``LuaError`` can appear in a minor version. End a `switch` over the cases with `default`.
- The text of an error is for people and can change in any version. Compare the case, not the text.
- A function that does not throw today will not start to throw without a major version bump.

## Source Compatibility

LuaSwift targets Swift 5.9+ and maintains source compatibility within the same major version across Swift releases.
