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

/// A collection offered as a "set to open", carrying everything the box tile
/// needs so it never touches the model.
nonisolated struct SetPick: Hashable, Identifiable, Sendable {
    let name: String
    let cardCount: Int
    let previewImageURLs: [URL]

    var id: String { name }

    /// The name split for the box label. Most of the catalog's collections are
    /// named "Stereoscopic views of <place>", so that prefix becomes a small
    /// eyebrow and the place gets the display type.
    var label: (prefix: String, title: String) {
        SeriesTitle.split(name)
    }
}
