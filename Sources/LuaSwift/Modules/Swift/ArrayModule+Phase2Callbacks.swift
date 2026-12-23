//
//  ArrayModule+Phase2Callbacks.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-06-07.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Location: Sources/LuaSwift/Modules/Swift/ArrayModule+Phase2Callbacks.swift
//
//  Context: Swift sides of the Phase-2 array functions — dtype-aware
//  creation, bool ops, int64 reductions, FFT, set operations, and
//  advanced indexing. Each callback converts its Lua arguments with
//  extractNDArray, delegates to ArraySwift's NDArray, and serializes
//  the result with ndArrayToLua (both in ArrayModule+Phase2.swift,
//  which also registers every callback here under its
//  `_luaswift_array_*` global — hence the internal visibility). The
//  Lua-side functions that call these globals are wired by
//  ArrayModule+Phase2Wiring.swift.
//

#if LUASWIFT_ARRAYSWIFT

  import Foundation
  import ArraySwift

  extension ArrayModule {

    // MARK: - Phase-2 Creation Callbacks

    /// `zeros(shape, dtype)` — honours int64/bool/complex128 dtype.
    internal static let p2ZerosCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard let arg = args.first else {
        throw LuaError.callbackError("array.zeros: missing shape argument")
      }
      let shape = try shape(from: arg, "array.zeros")
      let dtype = ArrayDType(from: args.count > 1 ? args[1].stringValue : nil)
      return ndArrayToLua(NDArray.zeros(shape, dtype: dtype))
    }

    /// `ones(shape, dtype)` — honours int64/bool/complex128 dtype.
    internal static let p2OnesCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard let arg = args.first else {
        throw LuaError.callbackError("array.ones: missing shape argument")
      }
      let shape = try shape(from: arg, "array.ones")
      let dtype = ArrayDType(from: args.count > 1 ? args[1].stringValue : nil)
      return ndArrayToLua(NDArray.ones(shape, dtype: dtype))
    }

    /// `full(shape, value, dtype)` — honours int64/bool/complex128 dtype.
    internal static let p2FullCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 2, let value = args[1].numberValue else {
        throw LuaError.callbackError("array.full: requires shape and value")
      }
      let shape = try shape(from: args[0], "array.full")
      let dtype = ArrayDType(from: args.count > 2 ? args[2].stringValue : nil)
      if dtype == .int64 { _ = try int64Values([value]) }
      return ndArrayToLua(NDArray.full(shape, value: value, dtype: dtype))
    }

    // MARK: - Bool Op Callbacks

    /// Convert a float64 NDArray to bool dtype by treating non-zero as true.
    private static func ensureBoolDtype(_ arr: NDArray) -> NDArray {
      if arr.dtype == .bool { return arr }
      return NDArray(shape: arr.shape, boolData: arr.real.map { $0 != 0 })
    }

    /// The two operands of a bool operation, broadcast to a common shape.
    ///
    /// ArraySwift combines bool arrays only if their sizes are equal.
    private static func boolOperands(_ args: [LuaValue], _ function: String) throws
      -> (NDArray, NDArray)
    {
      guard args.count >= 2 else {
        throw LuaError.callbackError("\(function): requires two arguments")
      }
      let a = ensureBoolDtype(try extractNDArray(args[0]))
      let b = ensureBoolDtype(try extractNDArray(args[1]))
      guard a.shape != b.shape else { return (a, b) }
      let shape = try broadcastShapes(a.shape, b.shape)
      return (
        ensureBoolDtype(broadcastTo(a, shape: shape)), ensureBoolDtype(broadcastTo(b, shape: shape))
      )
    }

    internal static let logicalAndCallback: ([LuaValue]) throws -> LuaValue = { args in
      let (a, b) = try boolOperands(args, "array.logical_and")
      return ndArrayToLua(a.logicalAnd(b))
    }

    internal static let logicalOrCallback: ([LuaValue]) throws -> LuaValue = { args in
      let (a, b) = try boolOperands(args, "array.logical_or")
      return ndArrayToLua(a.logicalOr(b))
    }

    internal static let logicalXorCallback: ([LuaValue]) throws -> LuaValue = { args in
      let (a, b) = try boolOperands(args, "array.logical_xor")
      return ndArrayToLua(a.logicalXor(b))
    }

    internal static let logicalNotCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard let first = args.first else {
        throw LuaError.callbackError("array.logical_not: requires an argument")
      }
      let a = try extractNDArray(first)
      let result = ensureBoolDtype(a).logicalNot()
      return ndArrayToLua(result)
    }

    // MARK: - Int64 Reduction Callbacks

    internal static let argmaxArrayCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard let first = args.first else {
        throw LuaError.callbackError("array.argmax_array: requires an argument")
      }
      let a = try extractNDArray(first)
      // NDArray.argmaxArray() returns 0-based; convert to 1-based for Lua convention
      let zeroBased = a.argmaxArray()
      if let d = zeroBased.int64Data {
        return ndArrayToLua(NDArray(shape: zeroBased.shape, int64Data: d.map { $0 + 1 }))
      }
      return ndArrayToLua(zeroBased)
    }

    internal static let argminArrayCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard let first = args.first else {
        throw LuaError.callbackError("array.argmin_array: requires an argument")
      }
      let a = try extractNDArray(first)
      // NDArray.argminArray() returns 0-based; convert to 1-based for Lua convention
      let zeroBased = a.argminArray()
      if let d = zeroBased.int64Data {
        return ndArrayToLua(NDArray(shape: zeroBased.shape, int64Data: d.map { $0 + 1 }))
      }
      return ndArrayToLua(zeroBased)
    }

    internal static let argsortNDCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard let first = args.first else {
        throw LuaError.callbackError("array.argsort (nd): requires an argument")
      }
      let a = try extractNDArray(first)
      // NDArray.argsort() returns 0-based int64 indices.
      // Convert to 1-based to match Lua convention (consistent with the existing argsortCallback).
      let zeroBased = a.argsort()
      if let d = zeroBased.int64Data {
        let oneBased = d.map { $0 + 1 }
        return ndArrayToLua(NDArray(shape: zeroBased.shape, int64Data: oneBased))
      }
      return ndArrayToLua(zeroBased)
    }

    // MARK: - FFT Callbacks

    /// The array to transform, checked for what ArraySwift takes for granted.
    ///
    /// - Parameter ndim: The number of dimensions it must have, nil for any.
    private static func fftInput(
      _ args: [LuaValue], _ function: String, dtype: ArrayDType = .complex128, ndim: Int?
    ) throws -> NDArray {
      guard let first = args.first else {
        throw LuaError.callbackError("\(function): requires a \(dtype.rawValue) array")
      }
      let a = try extractNDArray(first)
      guard a.dtype == dtype else {
        let hint = dtype == .complex128 ? " (use complex_array)" : ""
        throw LuaError.callbackError("\(function): input must be \(dtype.rawValue)\(hint)")
      }
      if let ndim, a.ndim != ndim {
        throw LuaError.callbackError("\(function): input must be \(ndim)-D")
      }
      guard a.size > 0 else {
        throw LuaError.callbackError("\(function): input must not be empty")
      }
      return a
    }

    internal static let fftCallback: ([LuaValue]) throws -> LuaValue = { args in
      ndArrayToLua(NDArray.fft(try fftInput(args, "array.fft", ndim: 1)))
    }

    internal static let ifftCallback: ([LuaValue]) throws -> LuaValue = { args in
      ndArrayToLua(NDArray.ifft(try fftInput(args, "array.ifft", ndim: 1)))
    }

    internal static let rfftCallback: ([LuaValue]) throws -> LuaValue = { args in
      ndArrayToLua(NDArray.rfft(try fftInput(args, "array.rfft", dtype: .float64, ndim: 1)))
    }

    internal static let fft2Callback: ([LuaValue]) throws -> LuaValue = { args in
      ndArrayToLua(NDArray.fft2(try fftInput(args, "array.fft2", ndim: 2)))
    }

    internal static let ifft2Callback: ([LuaValue]) throws -> LuaValue = { args in
      ndArrayToLua(NDArray.ifft2(try fftInput(args, "array.ifft2", ndim: 2)))
    }

    internal static let fftnCallback: ([LuaValue]) throws -> LuaValue = { args in
      // We share this callback for fftn and ifftn; caller disambiguates via Lua wrapper.
      let a = try fftInput(args, "array.fftn/ifftn", ndim: nil)
      // args[1] = "inverse" flag if present
      let inverse = args.count > 1 && args[1].boolValue == true
      return ndArrayToLua(inverse ? NDArray.ifftn(a) : NDArray.fftn(a))
    }

    internal static let fftfreqCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard let n = args.first?.intValue else {
        throw LuaError.callbackError("array.fftfreq: requires n (integer)")
      }
      guard n > 0 else {
        throw LuaError.callbackError("array.fftfreq: n must be > 0")
      }
      try elementCount([n], "array.fftfreq")
      let d = args.count > 1 ? (args[1].numberValue ?? 1.0) : 1.0
      return ndArrayToLua(NDArray.fftfreq(n, d: d))
    }

    // MARK: - Set Op Callbacks

    internal static let intersect1dCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 2 else {
        throw LuaError.callbackError("array.intersect1d: requires two arguments")
      }
      let a = try extractNDArray(args[0])
      let b = try extractNDArray(args[1])
      return ndArrayToLua(NDArray.intersect1d(a, b))
    }

    internal static let union1dCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 2 else {
        throw LuaError.callbackError("array.union1d: requires two arguments")
      }
      let a = try extractNDArray(args[0])
      let b = try extractNDArray(args[1])
      return ndArrayToLua(NDArray.union1d(a, b))
    }

    internal static let setdiff1dCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 2 else {
        throw LuaError.callbackError("array.setdiff1d: requires two arguments")
      }
      let a = try extractNDArray(args[0])
      let b = try extractNDArray(args[1])
      return ndArrayToLua(NDArray.setdiff1d(a, b))
    }

    internal static let setxor1dCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 2 else {
        throw LuaError.callbackError("array.setxor1d: requires two arguments")
      }
      let a = try extractNDArray(args[0])
      let b = try extractNDArray(args[1])
      return ndArrayToLua(NDArray.setxor1d(a, b))
    }

    internal static let in1dCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 2 else {
        throw LuaError.callbackError("array.in1d: requires two arguments")
      }
      let a = try extractNDArray(args[0])
      let b = try extractNDArray(args[1])
      return ndArrayToLua(NDArray.in1d(a, b))
    }

    // MARK: - Advanced Indexing Callbacks

    /// The mask for an array, as a bool array with one element for each of its elements.
    private static func mask(_ value: LuaValue, for array: NDArray, _ function: String) throws
      -> NDArray
    {
      let mask = ensureBoolDtype(try extractNDArray(value))
      guard mask.size == array.size else {
        throw LuaError.callbackError(
          "\(function): the mask has \(mask.size) elements, the array has \(array.size)")
      }
      return mask
    }

    internal static let getmaskCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 2 else {
        throw LuaError.callbackError("array.getmask: requires array and mask arguments")
      }
      let a = try extractNDArray(args[0])
      return ndArrayToLua(a.booleanIndex(try mask(args[1], for: a, "array.getmask")))
    }

    internal static let gatherCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 2 else {
        throw LuaError.callbackError("array.gather: requires array and indices arguments")
      }
      let a = try extractNDArray(args[0])
      // 1-based indices, negative ones count from the end
      let indices = try integers(args[1], "array.gather: indices").map { index in
        let position = index < 0 ? a.size + index : zeroBased(index)
        guard (0..<a.size).contains(position) else {
          throw LuaError.callbackError("array.gather: index \(index) out of bounds")
        }
        return position
      }
      return ndArrayToLua(a[indices: indices])
    }

    internal static let getNegCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 2, let idx = args[1].intValue else {
        throw LuaError.callbackError("array.get_neg: requires array and integer index")
      }
      let a = try extractNDArray(args[0])
      // Lua negative index: -1 = last, -2 = second-to-last; convert to 0-based
      let zeroBasedIdx = idx < 0 ? a.size + idx : idx - 1
      guard zeroBasedIdx >= 0 && zeroBasedIdx < a.size else {
        throw LuaError.callbackError("array.get_neg: index \(idx) out of bounds for size \(a.size)")
      }
      return .number(a.real[zeroBasedIdx])
    }

    internal static let masksetCallback: ([LuaValue]) throws -> LuaValue = { args in
      guard args.count >= 3,
            let value = args[2].numberValue else {
        throw LuaError.callbackError("array.maskset: requires array, mask, and scalar value")
      }
      var a = try extractNDArray(args[0])
      a.maskSet(try mask(args[1], for: a, "array.maskset"), value: value)
      return ndArrayToLua(a)
    }
  }

#endif  // LUASWIFT_ARRAYSWIFT
