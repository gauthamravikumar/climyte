//
//  SafeRounding.swift
//  climyte
//

import Foundation

nonisolated extension Double {

    /// Converts to `Int` without trapping.
    ///
    /// `Int(someDouble)` is not a conversion, it is an assertion: infinity,
    /// NaN, or any magnitude past `Int.max` terminates the process. Every
    /// number the app rounds for display arrives from a weather API, and a
    /// remote service sending something absurd should produce an absurd
    /// reading on screen, not take the app down with it.
    ///
    /// Out-of-range values saturate; NaN — which has no nearest integer —
    /// becomes zero, because there is nothing better and it cannot crash.
    ///
    /// The ceiling is a trillion, not `Int.max`. Callers negate, subtract and
    /// multiply what this returns, and at the edge of `Int` each of those
    /// traps — saturating at `Int.min` only moved the crash one line down.
    /// No reading the app shows comes near a trillion.
    func toInt(_ rule: FloatingPointRoundingRule = .toNearestOrAwayFromZero) -> Int {
        guard !isNaN else { return 0 }

        let limit = 1_000_000_000_000.0
        return Int(Swift.min(Swift.max(rounded(rule), -limit), limit))
    }
}
