//
//  SeededRandom.swift
//  Stereologue
//
//  A seedable random generator and the day-based seed for the Library's
//  rotating picks.
//

import Foundation

/// SplitMix64: a small, fast generator with a 64-bit state whose output is
/// fully determined by its seed. The standard library's `SystemRandomNumberGenerator`
/// cannot be seeded, and the daily picks need every launch on a given day to
/// draw the same cards without storing anything.
nonisolated struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// The seed for a day's picks.
nonisolated enum DailySeed {
    /// The number of the local calendar day containing `date`, so the picks
    /// change at the user's midnight rather than at UTC midnight.
    ///
    /// Counted as whole days between local midnights, which survives daylight
    /// saving changes (`ordinality(of: .day, in: .era)` does not honor the
    /// calendar's time zone reliably).
    static func day(for date: Date = .now, calendar: Calendar = .current) -> Int {
        let origin = calendar.startOfDay(for: Date(timeIntervalSince1970: 0))
        let target = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: origin, to: target).day
            ?? Int(date.timeIntervalSince1970 / 86_400)
    }

    /// Mixes the day with a "Shuffle" count so a manual reshuffle draws a
    /// fresh hand that is still reproducible for that day and count.
    static func seed(day: Int, shuffle: Int = 0) -> UInt64 {
        UInt64(bitPattern: Int64(day)) &* 0x9E37_79B9_7F4A_7C15
            &+ UInt64(bitPattern: Int64(shuffle)) &* 0xD1B5_4A32_D192_ED03
    }
}
