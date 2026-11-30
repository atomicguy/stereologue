//
//  DailyPicks.swift
//  Stereologue
//
//  The Library's rotating selection: a hand of cards and a few sets to open.
//

import Foundation

/// A day's picks, drawn by `CatalogQueryService.dailyPicks` from a seed so the
/// same day always produces the same selection.
nonisolated struct DailyPicks: Sendable, Equatable {
    var cards: [CardRow] = []
    var sets: [SetPick] = []

    var isEmpty: Bool { cards.isEmpty && sets.isEmpty }
}

/// A collection offered as a "set to open", carrying everything its filed box
/// needs so it never touches the model. The preview URLs are at the size of
/// the box's `BrowseTier`, so the tile can draw them as they are.
nonisolated struct SetPick: Hashable, Identifiable, Sendable {
    let name: String
    let cardCount: Int
    let previewImageURLs: [URL]

    var id: String { name }
}
