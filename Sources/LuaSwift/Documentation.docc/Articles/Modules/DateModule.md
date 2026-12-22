# Date Module

Dates and times, with the bundled LuaDate module.

## Overview

Once `ModuleRegistry.install(in:)` has run, `require("date")` or `require("luaswift.date")` loads the module, in a sandboxed engine too. It is not a global.

LuaSwift bundles [LuaDate](https://github.com/Tieske/date) 2.2.1, a date and time module for Lua by Jas Latrix and Thijs Schreijer. It is the unmodified release, so its [own documentation](https://tieske.github.io/date/) applies in full. This page covers the essentials and what to watch for.

## Usage

```lua
local date = require("date")

local d = date("2026-12-22T17:30:00Z")
print(d:fmt("%Y-%m-%d %H:%M"))            -- 2026-12-22 17:30
print(d:adddays(10):fmt("${iso}"))        -- 2027-01-01T17:30:00

-- Difference between two dates
print(date.diff("2026-12-22", "2026-12-20"):spandays())  -- 2 (2.0 from Lua 5.3)

-- To and from the seconds of os.time()
local now = date(os.time())
local seconds = date.diff(now, date.epoch()):spanseconds()
```

`adddays` and the other `add` and `set` functions change the object itself. Use `d:copy()` first to keep the original.

## Dates in arrays

The array module stores LuaDate objects in arrays of dtype `"date"`, see <doc:ArrayModule>.

## What to watch for

- **A date object does not know its time zone.** `date()` is the current local time, `date(true)` the current UTC time, and `date(os.time())` is UTC too. An offset in the text is converted to UTC and then forgotten: `date("2026-12-22T17:30:00+01:00")` is 16:30. Text without an offset is taken as it is. `d:tolocal()` converts a UTC date to the time zone of the device. Named zones such as `Europe/Zurich` are not supported.
- **Impossible dates roll over.** `date("2026-13-40")` is 9 February 2027, not an error. Text that is not a date at all does raise an error.
- **Months overflow too.** One month after 31 January 2026 is 3 March 2026.
- **The precision is one microsecond.**

## License

LuaDate is under the MIT license, which permits redistribution, also in commercial products, as long as its copyright and license text are included. An application that ships LuaSwift must therefore include that text, for example on its acknowledgements screen. It is in the `NOTICE` file of LuaSwift.
