//
//  ArrayModule+Ordering.swift
//  LuaSwift
//
//  Created by Christian C. Berclaz on 2026-12-23.
//  Copyright © 2026 Christian C. Berclaz. All rights reserved.
//
//  SPDX-License-Identifier: Apache-2.0
//
//  Location: Sources/LuaSwift/Modules/Swift/ArrayModule+Ordering.swift
//
//  Context: The order of numbers in the array module, the same as in NumPy.
//  Every comparison with NaN is false, so sorting with `<` leaves data with NaN
//  unsorted, and Accelerate finds a minimum that depends on the position of the
//  NaN. The functions that sort, search or select go through this file, where
//  NaN is the largest number and makes a minimum, maximum or quantile NaN.
//
//  Neighbors:
//    ArrayModule.swift, ArrayModule+Phase2Callbacks.swift — use these functions
//

#if LUASWIFT_ARRAYSWIFT

  import Accelerate
  import Foundation

  extension ArrayModule {

    // MARK: - Sorting

    /// Whether `a` comes before `b`. NaN comes last, and all NaN are equal.
    static func isAscending(_ a: Double, _ b: Double) -> Bool {
      a < b || (b.isNaN && !a.isNaN)
    }

    /// The positions of the values in ascending order. Equal values keep their order.
    static func ascendingOrder(_ values: [Double]) -> [Int] {
      values.indices.sorted { first, second in
        if isAscending(values[first], values[second]) { return true }
        if isAscending(values[second], values[first]) { return false }
        return first < second
      }
    }

    // MARK: - Extremes

    /// The smallest value, or NaN if there is one.
    static func minimum(_ values: [Double]) -> Double {
      guard !values.contains(where: \.isNaN) else { return .nan }
      var result = 0.0
      vDSP_minvD(values, 1, &result, vDSP_Length(values.count))
      return result
    }

    /// The largest value, or NaN if there is one.
    static func maximum(_ values: [Double]) -> Double {
      guard !values.contains(where: \.isNaN) else { return .nan }
      var result = 0.0
      vDSP_maxvD(values, 1, &result, vDSP_Length(values.count))
      return result
    }

    /// The position of the smallest value or of the first NaN, counted from 1.
    static func positionOfMinimum(_ values: [Double]) -> Int {
      if let position = values.firstIndex(where: \.isNaN) { return position + 1 }
      var minimum = 0.0
      var position: vDSP_Length = 0
      vDSP_minviD(values, 1, &minimum, &position, vDSP_Length(values.count))
      return Int(position) + 1
    }

    /// The position of the largest value or of the first NaN, counted from 1.
    static func positionOfMaximum(_ values: [Double]) -> Int {
      if let position = values.firstIndex(where: \.isNaN) { return position + 1 }
      var maximum = 0.0
      var position: vDSP_Length = 0
      vDSP_maxviD(values, 1, &maximum, &position, vDSP_Length(values.count))
      return Int(position) + 1
    }

    // MARK: - Quantiles

    /// The middle value, or NaN if there are no values or one of them is NaN.
    static func median(_ values: [Double]) -> Double {
      guard !values.isEmpty, !values.contains(where: \.isNaN) else { return .nan }
      let sorted = values.sorted()
      let middle = sorted.count / 2
      if sorted.count % 2 == 1 { return sorted[middle] }
      return (sorted[middle - 1] + sorted[middle]) / 2.0
    }

    /// The quantile with linear interpolation, the default of NumPy. It is NaN if there
    /// are no values or one of them is NaN.
    ///
    /// - Parameter fraction: The part of the values below the quantile, from 0 to 1.
    static func quantile(_ values: [Double], fraction: Double) -> Double {
      guard !values.isEmpty, !values.contains(where: \.isNaN) else { return .nan }
      let sorted = values.sorted()
      let n = sorted.count
      if n == 1 { return sorted[0] }

      let index = fraction * Double(n - 1)
      let lower = Int(index)
      let upper = min(lower + 1, n - 1)
      let weight = index - Double(lower)
      return sorted[lower] * (1 - weight) + sorted[upper] * weight
    }
  }

#endif  // LUASWIFT_ARRAYSWIFT
