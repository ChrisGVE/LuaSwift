//
//  ArrayModule+Arguments.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-12-23.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Location: Sources/LuaSwift/Modules/Swift/ArrayModule+Arguments.swift
//
//  Context: Checks of the arguments that a script passes to the array module.
//  A Swift runtime trap, such as a negative array count or an integer overflow,
//  ends the host process, and neither `pcall` nor the sandbox can stop it. So
//  every shape, count and index of a script goes through these functions before
//  a callback calculates with it.
//
//  The second part gives the results of callbacks that only move, select or store
//  elements the dtype of their arrays. The third part lets the callbacks that move
//  elements, which work on real numbers, handle complex arrays as well.
//
//  Neighbors:
//    ArrayModule.swift, ArrayModule+Phase2Callbacks.swift — use the checks
//    ArrayModule+Dates.swift — the adapter of the same kind for dates
//

#if LUASWIFT_ARRAYSWIFT

  import ArraySwift
  import Foundation

  // MARK: - Shapes, counts and indices

  extension ArrayModule {

    /// The largest number of dimensions, the same as in NumPy.
    private static let maximumDimensions = 64

    /// More elements than this cannot fit into the memory of the machine.
    ///
    /// An element exists twice while a callback returns its result: as a `Double`
    /// and as the `LuaValue` that goes to the script.
    static let maximumElementCount: Int = {
      let bytesPerElement = MemoryLayout<Double>.stride + MemoryLayout<LuaValue>.stride
      return Int(ProcessInfo.processInfo.physicalMemory / UInt64(bytesPerElement))
    }()

    /// The number of elements of an array with this shape, checked before anything is allocated.
    ///
    /// - Throws: An error if a dimension is negative, or if the array is too large. After
    ///   this check no product of the dimensions overflows, so strides are safe too.
    @discardableResult
    static func elementCount(_ shape: [Int], _ function: String) throws -> Int {
      guard shape.count <= maximumDimensions else {
        throw LuaError.callbackError("\(function): more than \(maximumDimensions) dimensions")
      }
      guard shape.allSatisfy({ $0 >= 0 }) else {
        throw LuaError.callbackError("\(function): negative size in shape \(shape)")
      }

      // The strides of an empty array are products of its other dimensions
      var product = 1
      for dimension in shape where dimension > 0 {
        let (next, overflow) = product.multipliedReportingOverflow(by: dimension)
        guard !overflow, next <= maximumElementCount else {
          throw LuaError.callbackError(
            "\(function): shape \(shape) is too large for the memory of this machine")
        }
        product = next
      }
      return shape.contains(0) ? 0 : product
    }

    /// The shape that a script passed, as a table or as a single number.
    static func shape(from value: LuaValue, _ function: String) throws -> [Int] {
      let shape = try integers(value, "\(function): shape")
      guard !shape.isEmpty else {
        throw LuaError.callbackError("\(function): invalid shape")
      }
      try elementCount(shape, function)
      return shape
    }

    /// The integers that a script passed, as a table or as a single number.
    ///
    /// - Parameter name: The function and its argument, for the error.
    static func integers(_ value: LuaValue, _ name: String) throws -> [Int] {
      if let single = value.intValue { return [single] }
      guard let items = listItems(value) else {
        throw LuaError.callbackError("\(name) must be an integer or a table of integers")
      }
      return try items.map { item in
        guard let integer = item.intValue else {
          throw LuaError.callbackError("\(name) must contain only integers")
        }
        return integer
      }
    }

    /// The elements of a Lua list, or nil if the value is not a table.
    static func listItems(_ value: LuaValue) -> [LuaValue]? {
      if let array = value.arrayValue { return array }
      guard let table = value.tableValue else { return nil }
      var items: [LuaValue] = []
      while let item = table[String(items.count + 1)] { items.append(item) }
      return items
    }

    /// An optional integer argument, or nil if the script left it out.
    ///
    /// - Parameter name: The function and its argument, for the error.
    static func optionalInteger(_ args: [LuaValue], at index: Int, _ name: String) throws -> Int? {
      guard index < args.count, args[index] != .nil else { return nil }
      guard let integer = args[index].intValue else {
        throw LuaError.callbackError("\(name) must be an integer")
      }
      return integer
    }

    /// Convert an index that counts from 1, as in Lua, to one that counts from 0.
    ///
    /// The smallest integer stays as it is. It is out of bounds either way, and
    /// subtracting from it would overflow.
    static func zeroBased(_ index: Int) -> Int {
      index == .min ? .min : index - 1
    }

    /// The positions, from 1, that `a:slice(start, stop, step)` selects.
    ///
    /// - Parameters:
    ///   - args: The array, then the start, stop and step, each of which may be nil. The stop
    ///     is only a limit, so it may be a fraction or infinite.
    ///   - count: The number of elements of the array.
    static func slicePositions(_ args: [LuaValue], count: Int) throws -> StrideThrough<Int> {
      let nothing = stride(from: 1, through: 0, by: 1)

      let step = try optionalInteger(args, at: 3, "array:slice: step") ?? 1
      guard step != 0 else {
        throw LuaError.callbackError("array:slice: step cannot be zero")
      }

      var start = try optionalInteger(args, at: 1, "array:slice: start") ?? (step > 0 ? 1 : count)
      if start < 0 { start += count + 1 }
      start = max(start, 1)

      var limit = step > 0 ? Double(count) : 1
      if args.count > 2, args[2] != .nil {
        guard let number = args[2].numberValue, !number.isNaN else {
          throw LuaError.callbackError("array:slice: stop must be a number")
        }
        limit = number < 0 ? number + Double(count) + 1 : number
        limit = min(max(limit, 1), Double(count))
      }
      let stop = Int(limit.rounded(step > 0 ? .down : .up))

      if start > count {
        // Backwards from beyond the end: the first position that lies within the array
        guard step < 0 else { return nothing }
        let remainder = UInt(start - count) % step.magnitude
        let gap = remainder == 0 ? 0 : step.magnitude - remainder
        guard gap < UInt(count) else { return nothing }
        start = count - Int(gap)
      }

      // A longer step also selects only the start, but adding it could overflow
      return stride(from: start, through: stop, by: min(max(step, -count), count))
    }
  }

  // MARK: - The dtype of results

  extension ArrayModule {

    /// Let a callback that only moves, selects or stores elements keep the dtype.
    ///
    /// The callbacks calculate with `Double` and return float64. Here an int64 or bool
    /// result gets its dtype back. All other results stay as they are.
    /// - Parameters:
    ///   - operands: The indices of the arguments whose elements the result holds, each an
    ///     array, a list of arrays or a number. Different dtypes are promoted as in NumPy.
    ///   - storesValues: Whether the callback stores other values too, which are then
    ///     converted to the dtype.
    static func keepingDType(
      of operands: Set<Int> = [0], storesValues: Bool = false, _ callback: @escaping Callback
    ) -> Callback {
      return { args in
        let result = try callback(args)
        let dtype = promotedDType(args.indices.filter(operands.contains).map { args[$0] })
        return try withDType(dtype, result, convertsElements: storesValues)
      }
    }

    /// The dtype that holds the elements of all values, in the order bool, int64, float64.
    ///
    /// A number counts as int64 if it is whole. Without an array the dtype is float64, as
    /// for an array that a script creates from numbers.
    private static func promotedDType(_ values: [LuaValue]) -> ArrayDType {
      var arrays: [ArrayDType] = []
      var numbers: [ArrayDType] = []
      func collect(_ value: LuaValue) {
        if value.numberValue != nil {
          numbers.append(value.intValue == nil ? .float64 : .int64)
        } else if let table = value.tableValue, table["data"] != nil {
          arrays.append(ArrayDType(from: table["dtype"]?.stringValue))
        } else {
          listItems(value)?.forEach(collect)
        }
      }
      values.forEach(collect)
      guard let first = arrays.first else { return .float64 }
      return (arrays.dropFirst() + numbers).reduce(first, ArrayDType.promote)
    }

    /// The array, or the list of arrays, with this dtype if it is int64 or bool.
    ///
    /// - Parameter convertsElements: Whether elements may not fit the dtype yet.
    /// - Throws: An error if an element does not fit into int64.
    static func withDType(
      _ dtype: ArrayDType, _ value: LuaValue, convertsElements: Bool = false
    ) throws -> LuaValue {
      guard dtype.isInteger else { return value }
      if let list = value.arrayValue {
        return .array(try list.map { try withDType(dtype, $0, convertsElements: convertsElements) })
      }
      guard var table = value.tableValue, let data = table["data"]?.arrayValue else { return value }
      if convertsElements {
        let numbers = data.compactMap(\.numberValue)
        let elements =
          dtype == .bool
          ? numbers.map { $0 != 0 ? 1 : 0 } : try int64Values(numbers).map { Double($0) }
        table["data"] = .array(elements.map { .number($0) })
      }
      table["dtype"] = .string(dtype.rawValue)
      return .table(table)
    }
  }

  // MARK: - Complex arrays in callbacks that move elements

  extension ArrayModule {

    /// Let a callback that only moves elements accept complex arrays and keep the dtype.
    ///
    /// For complex arrays it runs once with the real and once with the imaginary parts,
    /// and the two results are joined.
    /// - Parameters:
    ///   - values: The indices of arguments that are elements to store. Such an argument may
    ///     be a number, whose imaginary part is 0. All other numbers are counts or positions
    ///     and stay the same in both runs.
    ///   - mask: The index of an argument that selects elements. All elements of the result
    ///     then come from `values`, otherwise their dtype is that of the first argument.
    static func movingElements(
      values: Set<Int> = [], mask: Int? = nil, _ callback: @escaping Callback
    ) -> Callback {
      let realCallback = keepingDType(
        of: mask == nil ? [0] : values, storesValues: !values.isEmpty, callback)
      return { args in
        let isComplex = args.enumerated().contains { index, argument in
          index != mask && holdsComplex(argument)
        }
        guard isComplex else { return try realCallback(args) }

        func run(_ part: ComplexPart) throws -> LuaValue {
          try callback(
            args.enumerated().map { index, argument in
              if index == mask { return argument }
              return values.contains(index) ? part.ofElements(argument) : part.ofArrays(argument)
            })
        }
        return join(real: try run(.real), imaginary: try run(.imaginary))
      }
    }

    /// Whether the value is a complex number or array, or a list with one of them.
    private static func holdsComplex(_ value: LuaValue) -> Bool {
      if value.isComplex { return true }
      if let list = value.arrayValue { return list.contains(where: holdsComplex) }
      return value.tableValue?["dtype"]?.stringValue == ArrayDType.complex128.rawValue
    }

    /// Selects the real or the imaginary parts of the arguments of a callback.
    private enum ComplexPart {
      case real
      case imaginary

      /// The part of a value to store: a number, an array or a list of numbers.
      func ofElements(_ value: LuaValue) -> LuaValue {
        if let (re, im) = value.complexValue { return .number(self == .real ? re : im) }
        if value.numberValue != nil { return self == .real ? value : .number(0) }
        if let list = value.arrayValue { return .array(list.map(ofElements)) }
        return ofArray(value)
      }

      /// The part of an array or of a list of arrays. Anything else stays as it is.
      func ofArrays(_ value: LuaValue) -> LuaValue {
        guard let list = value.arrayValue else { return ofArray(value) }
        return .array(list.map(ofArray))
      }

      private func ofArray(_ value: LuaValue) -> LuaValue {
        guard var table = value.tableValue, let data = table["data"]?.arrayValue else {
          return value
        }
        let imaginary = table.removeValue(forKey: "imag")?.arrayValue
        table["dtype"] = .string(ArrayDType.float64.rawValue)
        if self == .imaginary {
          table["data"] = .array(imaginary ?? data.map { _ in .number(0) })
        }
        return .table(table)
      }
    }

    /// Join two real arrays into a complex one, or two lists of arrays into one list.
    private static func join(real: LuaValue, imaginary: LuaValue) -> LuaValue {
      if let reals = real.arrayValue, let imaginaries = imaginary.arrayValue {
        return .array(zip(reals, imaginaries).map(join))
      }
      guard var table = real.tableValue else { return real }
      table["imag"] = imaginary.tableValue?["data"]
      table["dtype"] = .string(ArrayDType.complex128.rawValue)
      return .table(table)
    }
  }

#endif  // LUASWIFT_ARRAYSWIFT
