//
//  ArrayModule+Dates.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-12-22.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Location: Sources/LuaSwift/Modules/Swift/ArrayModule+Dates.swift
//
//  Context: Date arrays, dtype "date". The array table of such an array holds
//  seconds since 1970, the time values of `os.time`. The Lua wrapper turns them
//  into LuaDate objects and back.
//
//  An operation supports dates only if its callback is registered through one
//  of the adapters below. They hand the callback plain numbers and mark the
//  result as dates again. In every other callback, extractArrayData and
//  extractNDArray raise an error, so dates are never mistaken for numbers.
//
//  Neighbors:
//    ArrayModule.swift, ArrayModule+Phase2.swift — register the callbacks
//    LuaModules/date.lua                         — LuaDate
//

#if LUASWIFT_ARRAYSWIFT

  import ArraySwift
  import Foundation

  extension ArrayModule {
    typealias Callback = ([LuaValue]) throws -> LuaValue

    /// What a callback that received dates returns.
    enum DateResult {
      /// Dates: every array in the result.
      case dates
      /// Dates in the first array, numbers in the others.
      case datesFirst
      /// Numbers, or a single value that the Lua wrapper converts.
      case numbers
    }

    // MARK: - Adapters

    /// Let a callback accept date arrays.
    ///
    /// All array arguments must then be dates. A number stands for seconds since 1970.
    /// - Parameters:
    ///   - result: What the callback returns for dates.
    ///   - mask: The index of an argument that is a mask or condition, not dates.
    static func acceptingDates(
      _ result: DateResult, mask: Int? = nil, _ callback: @escaping Callback
    ) -> Callback {
      return { args in
        var operands = DateOperands()
        let plain = args.enumerated().map { index, argument in
          index == mask ? argument : operands.strip(argument)
        }
        guard operands.haveDates else { return try callback(args) }
        guard !operands.haveNumbers else {
          throw LuaError.callbackError("array: cannot mix dates and numbers")
        }

        let value = try callback(plain)
        switch result {
        case .numbers:
          return value
        case .dates:
          guard let arrays = value.arrayValue else { return try markAsDates(value) }
          return .array(try arrays.map(markAsDates))
        case .datesFirst:
          guard var arrays = value.arrayValue, let first = arrays.first else {
            return try markAsDates(value)
          }
          arrays[0] = try markAsDates(first)
          return .array(arrays)
        }
      }
    }

    /// Addition: a date plus seconds is a date.
    static func addingDates(_ callback: @escaping Callback) -> Callback {
      return { args in
        let dates = args.map(isDateArray)
        guard dates.contains(true) else { return try callback(args) }
        guard dates.contains(false) else {
          throw LuaError.callbackError("array: cannot add two dates")
        }
        return try markAsDates(try callback(withoutDateMarks(args)))
      }
    }

    /// Subtraction: a date minus a date is seconds, a date minus seconds is a date.
    static func subtractingDates(_ callback: @escaping Callback) -> Callback {
      return { args in
        let dates = args.map(isDateArray)
        guard dates.contains(true) else { return try callback(args) }
        guard dates[0] else {
          throw LuaError.callbackError("array: cannot subtract a date from a number")
        }
        let value = try callback(withoutDateMarks(args))
        return dates.contains(false) ? try markAsDates(value) : value
      }
    }

    /// The dtype of an array, which for dates must not go through extractArrayData.
    static func dtypeIncludingDates(_ callback: @escaping Callback) -> Callback {
      return { args in
        guard let array = args.first, isDateArray(array) else { return try callback(args) }
        return .string(ArrayDType.date.rawValue)
      }
    }

    /// Reject dates in a callback that was not registered for them.
    static func rejectDates(_ dtype: ArrayDType) throws {
      if dtype == .date {
        throw LuaError.callbackError("array: this operation does not support dates")
      }
    }

    // MARK: - Array tables

    /// Collects which kinds of arrays the arguments of a callback hold.
    private struct DateOperands {
      var haveDates = false
      var haveNumbers = false

      /// The argument with its date arrays turned into plain ones, also in a list of arrays.
      mutating func strip(_ argument: LuaValue) -> LuaValue {
        if let list = argument.arrayValue {
          return .array(list.map { stripArray($0) })
        }
        return stripArray(argument)
      }

      private mutating func stripArray(_ value: LuaValue) -> LuaValue {
        guard let table = value.tableValue, table["shape"] != nil, table["data"] != nil else {
          return value
        }
        guard isDateArray(value) else {
          haveNumbers = true
          return value
        }
        haveDates = true
        return withoutDateMark(value)
      }
    }

    private static func isDateArray(_ value: LuaValue) -> Bool {
      value.tableValue?["dtype"]?.stringValue == ArrayDType.date.rawValue
    }

    private static func withoutDateMarks(_ args: [LuaValue]) -> [LuaValue] {
      args.map { isDateArray($0) ? withoutDateMark($0) : $0 }
    }

    private static func withoutDateMark(_ value: LuaValue) -> LuaValue {
      guard var table = value.tableValue else { return value }
      table["dtype"] = .string(ArrayDType.float64.rawValue)
      return .table(table)
    }

    /// Mark an array of seconds as dates. A value that is not an array stays as it is.
    private static func markAsDates(_ value: LuaValue) throws -> LuaValue {
      guard var table = value.tableValue, let data = table["data"]?.arrayValue else {
        return value
      }
      guard table["imag"] == nil, data.allSatisfy({ $0.numberValue?.isFinite == true }) else {
        throw LuaError.callbackError("array: the result is not a date")
      }
      table["dtype"] = .string(ArrayDType.date.rawValue)
      return .table(table)
    }

    // MARK: - Conversion to a dtype

    /// Convert an array of numbers to the dtype that the script asked for.
    private static let astypeCallback: Callback = { args in
      guard args.count >= 2, let name = args[1].stringValue, let dtype = ArrayDType(rawValue: name)
      else {
        throw LuaError.callbackError("array: unknown dtype")
      }
      let array = try extractNDArray(args[0])
      switch dtype {
      case .int64:
        let integers = array.real.compactMap { Int64(exactly: $0.rounded(.towardZero)) }
        guard integers.count == array.size else {
          throw LuaError.callbackError("array: a value does not fit into int64")
        }
        return ndArrayToLua(NDArray(shape: array.shape, int64Data: integers))
      case .bool:
        return ndArrayToLua(NDArray(shape: array.shape, boolData: array.real.map { $0 != 0 }))
      default:
        return ndArrayToLua(NDArray(shape: array.shape, dtype: dtype, real: array.real, imag: nil))
      }
    }

    // MARK: - Lua wrapper

    /// Install the Lua side of date arrays, after installPhase2.
    ///
    /// - Throws: An error if the Lua setup code fails to run.
    static func installDates(in engine: LuaEngine) throws {
      engine.registerFunction(name: "_luaswift_array_astype", callback: astypeCallback)
      try engine.run(luaDateWrapper)
    }

    private static let luaDateWrapper = """
    local np = luaswift.array
    local _astype = _luaswift_array_astype
    _luaswift_array_astype = nil

    -- LuaDate, loaded when the first date appears
    local date, date_mt, epoch
    local function load_date()
        if not date then
            date = require("luaswift.date")
            epoch = date.epoch()
            date_mt = getmetatable(epoch)
        end
        return date
    end

    local function is_date(v)
        if type(v) ~= "table" or rawget(v, "daynum") == nil then return false end
        load_date()
        return getmetatable(v) == date_mt
    end

    local function is_date_array(v)
        if type(v) ~= "table" then return false end
        local data = rawget(v, "_data")
        return type(data) == "table" and data.dtype == "date"
    end

    -- ISO 8601 text to seconds since 1970. LuaDate would let 2026-02-30 roll over.
    local function parse(text)
        local function fail()
            error("array: '" .. text .. "' is not an ISO 8601 date", 0)
        end

        local y, m, d, rest = text:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)(.*)$")
        if not y then fail() end
        m, d = tonumber(m), tonumber(d)
        local day = load_date()(tonumber(y), m, d)
        if day:getmonth() ~= m or day:getday() ~= d then fail() end
        local seconds = date.diff(day, epoch):spanseconds()
        if rest == "" then return seconds end

        local hour, minute, tail = rest:match("^[Tt ](%d%d):(%d%d)(.*)$")
        if not hour then fail() end
        hour, minute = tonumber(hour), tonumber(minute)
        local second, fraction = 0, 0
        local digits, after = tail:match("^:(%d%d)(.*)$")
        if digits then
            second, tail = tonumber(digits), after
            digits, after = tail:match("^%.(%d+)(.*)$")
            if digits then fraction, tail = tonumber("0." .. digits), after end
        end
        if hour > 23 or minute > 59 or second > 59 then fail() end

        local offset = 0
        if tail ~= "" and tail ~= "Z" and tail ~= "z" then
            local sign, zone_hour, zone_minute = tail:match("^([+-])(%d%d):?(%d%d)$")
            if not sign then
                sign, zone_hour = tail:match("^([+-])(%d%d)$")
                zone_minute = "0"
            end
            if not sign then fail() end
            zone_hour, zone_minute = tonumber(zone_hour), tonumber(zone_minute)
            if zone_hour > 23 or zone_minute > 59 then fail() end
            offset = (zone_hour * 60 + zone_minute) * 60
            if sign == "-" then offset = -offset end
        end
        return seconds + hour * 3600 + minute * 60 + second - offset + fraction
    end

    -- A date in any accepted form to seconds; a nested list element by element
    local function to_seconds(v)
        local kind = type(v)
        if kind == "string" then return parse(v) end
        if kind == "number" and v == v and v ~= math.huge and v ~= -math.huge then return v end
        if is_date(v) then return date.diff(v, epoch):spanseconds() end
        if kind ~= "table" then
            error("array: " .. tostring(v) .. " is not a date", 0)
        end
        local out = {}
        for i, item in ipairs(v) do out[i] = to_seconds(item) end
        return out
    end

    -- Seconds to a LuaDate object, exact to the microsecond; a nested list likewise
    local function to_date(v)
        if type(v) == "table" then
            local out = {}
            for i, item in ipairs(v) do out[i] = to_date(item) end
            return out
        end
        local whole = math.floor(v)
        return load_date()(whole):addticks(math.floor((v - whole) * 1000000 + 0.5))
    end

    -- Creation

    local array_of_numbers = np.array
    np.array = function(data, options)
        local dtype = options
        if type(options) == "table" then dtype = options.dtype end
        if dtype == nil then
            local first = data
            while type(first) == "table" and not is_date(first) do first = rawget(first, 1) end
            if not is_date(first) then return array_of_numbers(data) end
            dtype = "date"
        end
        if dtype ~= "date" then
            return np._wrap(_astype(array_of_numbers(data)._data, dtype))
        end
        local result = array_of_numbers(to_seconds(data))
        result._data.dtype = "date"
        return result
    end

    local full = np.full
    np.full = function(shape, value, dtype)
        if dtype == "date" then value = to_seconds(value) end
        return full(shape, value, dtype)
    end

    -- Dates as arguments

    -- One of two operands: a date object or text beside a date array becomes seconds
    local function operand(v, other)
        if is_date_array(other) then
            if type(v) == "string" or is_date(v) then return to_seconds(v) end
        elseif is_date(v) then
            error("array: cannot mix dates and numbers", 0)
        end
        return v
    end

    for _, name in ipairs({"equal", "not_equal", "less", "less_equal", "greater", "greater_equal"}) do
        local compare = np[name]
        np[name] = function(a, b) return compare(operand(a, b), operand(b, a)) end
    end

    local searchsorted = np.searchsorted
    np.searchsorted = function(a, v, side) return searchsorted(a, operand(v, a), side) end

    local where = np.where
    np.where = function(condition, x, y)
        if is_date(x) then x = np.array({x}) end
        if is_date(y) then y = np.array({y}) end
        return where(condition, operand(x, y), operand(y, x))
    end

    -- Values to store in a date array
    local function values_for(a, values)
        if is_date_array(a) and not (type(values) == "table" and rawget(values, "_data")) then
            return to_seconds(values)
        end
        return values
    end

    local insert = np.insert
    np.insert = function(a, indices, values, axis)
        return insert(a, indices, values_for(a, values), axis)
    end

    local maskset = np.maskset
    np.maskset = function(a, mask, value) return maskset(a, mask, values_for(a, value)) end

    -- Dates as results

    for _, name in ipairs({"min", "max", "get_neg"}) do
        local reduce = np[name]
        np[name] = function(a, argument)
            local result = reduce(a, argument)
            if is_date_array(a) and type(result) == "number" then return to_date(result) end
            return result
        end
    end

    local mt = getmetatable(np.zeros({0}))
    local index = mt.__index
    mt.__index = function(self, key)
        local method = index(self, key)
        if method == nil or not is_date_array(self) then return method end
        if key == "get" or key == "tolist" then
            return function(...) return to_date(method(...)) end
        elseif key == "min" or key == "max" then
            return function(_, axis) return np[key](self, axis) end
        elseif key == "set" then
            return function(_, ...)
                local arguments = {...}
                local count = select("#", ...)
                arguments[count] = to_seconds(arguments[count])
                return method(self, (table.unpack or unpack)(arguments, 1, count))
            end
        end
        return method
    end

    for _, name in ipairs({"__add", "__sub"}) do
        local operator = mt[name]
        mt[name] = function(a, b)
            if is_date(b) then b = np.array({b}) end
            return operator(a, b)
        end
    end

    local equal = mt.__eq
    mt.__eq = function(a, b)
        return is_date_array(a) == is_date_array(b) and equal(a, b)
    end
    """
  }

#endif  // LUASWIFT_ARRAYSWIFT
