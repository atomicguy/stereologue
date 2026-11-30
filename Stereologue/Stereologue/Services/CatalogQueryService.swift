//
//  CatalogQueryService.swift
//  Stereologue
//
//  Background catalog queries that keep SwiftData work off the main actor.
//
//  Browsing lists (Subjects/Creators/Places/Collections) render mosaic tiles
//  whose preview images come from bounded fetches. Running those on the main
//  `ModelContext` hitches scrolling, so this `@ModelActor` owns its own context
//  on a background executor and returns only Sendable values (image URLs).
//

import Foundation
import SwiftData
import OSLog

/// A browse entity that keeps a denormalized count of its related cards.
/// Class-bound and `nonisolated` so the count can be updated through the
/// background `@ModelActor` (the project defaults to MainActor isolation).
protocol CardCountable: AnyObject {
    nonisolated var cardCount: Int { get set }
    nonisolated var cards: [StereoCard] { get }
}

extension Subject: CardCountable {}
extension Creator: CardCountable {}
extension Place: CardCountable {}
extension Collection: CardCountable {}

@ModelActor
actor CatalogQueryService {

    private static let logger = Logger(
        subsystem: "net.atompowered.Stereologue", category: "CatalogQuery"
    )

    /// Runs a fetch, returning an empty result on failure. Callers show an
    /// empty grid either way; the log line is what distinguishes a broken
    /// store from a query with no matches.
    private func fetch<T: PersistentModel>(
        _ descriptor: FetchDescriptor<T>, _ what: @autoclosure () -> String
    ) -> [T] {
        do {
            return try modelContext.fetch(descriptor)
        } catch {
            let label = what()
            Self.logger.error("Catalog fetch failed (\(label, privacy: .public)): \(error)")
            return []
        }
    }

    /// Returns every distinct `yearStart` with its card count, sorted ascending.
    ///
    /// Scans the (indexed) `yearStart` column across the whole catalog — a large
    /// fetch that would hitch the main actor — and returns Sendable value types.
    func yearCounts() -> [YearGroup] {
        var descriptor = FetchDescriptor<StereoCard>(
            predicate: #Predicate { $0.yearStart != nil },
            sortBy: [SortDescriptor(\.yearStart)]
        )
        descriptor.propertiesToFetch = [\.yearStart]
        let years = fetch(descriptor, "year counts").compactMap(\.yearStart)

        let byYear = Dictionary(grouping: years) { $0 }
        return byYear.keys.sorted().map { YearGroup(year: $0, count: byYear[$0]!.count) }
    }

    /// Returns one page of grid rows for the cards matching `predicate`
    /// (`nil` = whole catalog), in `sortBy` order, starting at `offset`.
    ///
    /// `sortBy` must be a total order (end it with `uuid`) so consecutive
    /// pages neither skip nor repeat a card. The `@Model` instances are
    /// materialized only in this actor's background context; callers get
    /// plain values.
    func cardRows(
        matching predicate: Predicate<StereoCard>?,
        sortBy: [SortDescriptor<StereoCard>],
        offset: Int,
        limit: Int
    ) -> [CardRow] {
        var descriptor = FetchDescriptor<StereoCard>(predicate: predicate, sortBy: sortBy)
        descriptor.fetchOffset = offset
        descriptor.fetchLimit = limit
        return fetch(descriptor, "rows at offset \(offset)").map(CardRow.init)
    }

    /// Returns rows for the given UUIDs, in the same order as `uuids`, so
    /// caller-defined orderings (favorited-at, album sort) are respected.
    /// The match is pushed into the store (`uuid` is indexed).
    func cardRows(uuids: [String]) -> [CardRow] {
        guard !uuids.isEmpty else { return [] }
        let descriptor = FetchDescriptor<StereoCard>(
            predicate: #Predicate { uuids.contains($0.uuid) }
        )
        let matched = fetch(descriptor, "\(uuids.count) rows by uuid")
        let byUUID = Dictionary(matched.map { ($0.uuid, CardRow($0)) }, uniquingKeysWith: { a, _ in a })
        return uuids.compactMap { byUUID[$0] }
    }

    /// Returns up to `limit` front-image URLs for cards matching `predicate`,
    /// running the fetch on this actor's background context.
    ///
    /// The limit is applied before the cards without an image are dropped, so
    /// `predicate` must itself require `frontImageID != nil`; otherwise a
    /// leading run of imageless cards leaves the tile with fewer previews, or
    /// none.
    func previewImageURLs(
        matching predicate: Predicate<StereoCard>,
        quality: String = "r",
        limit: Int = 4
    ) -> [URL] {
        var descriptor = FetchDescriptor<StereoCard>(predicate: predicate)
        descriptor.fetchLimit = limit
        return fetch(descriptor, "preview images").compactMap { $0.frontImageURL(quality: quality) }
    }

    // MARK: - Daily picks

    /// Draws a hand of cards and a few sets to open for the Library's rotating
    /// header. Every draw comes from `seed`, so one day yields the same picks
    /// on every launch without storing anything.
    ///
    /// Each card comes from a different collection (a random collection, then
    /// a random offset inside it) so the hand spreads across the catalog
    /// instead of landing on five publishers' views of the same falls. Sets
    /// are drawn from the collections after those, skipping any smaller than
    /// `minimumSetSize`.
    func dailyPicks(
        seed: UInt64,
        handSize: Int = 8,
        setCount: Int = 3,
        minimumSetSize: Int = 10
    ) -> DailyPicks {
        var names = FetchDescriptor<Collection>(sortBy: [SortDescriptor(\.name)])
        names.propertiesToFetch = [\.name]
        let collections = fetch(names, "collection names").map(\.name)
        guard !collections.isEmpty else { return DailyPicks() }

        var rng = SplitMix64(seed: seed)
        let order = collections.shuffled(using: &rng)
        var picks = DailyPicks()
        var cursor = order.startIndex

        while picks.cards.count < handSize, cursor < order.endIndex {
            let name = order[cursor]
            cursor += 1
            let predicate = #Predicate<StereoCard> {
                $0.collection?.name == name && $0.frontImageID != nil
            }
            let count = cardCount(matching: predicate)
            guard count > 0 else { continue }
            var descriptor = FetchDescriptor<StereoCard>(
                predicate: predicate, sortBy: CardRow.defaultSort
            )
            descriptor.fetchOffset = Int(rng.next() % UInt64(count))
            descriptor.fetchLimit = 1
            if let card = fetch(descriptor, "daily pick in \(name)").first {
                picks.cards.append(CardRow(card))
            }
        }

        while picks.sets.count < setCount, cursor < order.endIndex {
            let name = order[cursor]
            cursor += 1
            let predicate = #Predicate<StereoCard> { $0.collection?.name == name }
            let count = cardCount(matching: predicate)
            guard count >= minimumSetSize else { continue }
            // Filed like any browse tile, so it previews at the tier's size.
            let tier = BrowseTier(cardCount: count)
            let imaged = #Predicate<StereoCard> {
                $0.collection?.name == name && $0.frontImageID != nil
            }
            let previews = previewImageURLs(
                matching: imaged, quality: tier.previewQuality, limit: tier.previewCount
            )
            guard !previews.isEmpty else { continue }
            picks.sets.append(SetPick(name: name, cardCount: count, previewImageURLs: previews))
        }

        return picks
    }

    private func cardCount(matching predicate: Predicate<StereoCard>) -> Int {
        do {
            return try modelContext.fetchCount(FetchDescriptor<StereoCard>(predicate: predicate))
        } catch {
            Self.logger.error("Catalog count failed: \(error)")
            return 0
        }
    }

    /// Populates the denormalized `cardCount` on every browse entity. Intended
    /// to run once per install (guarded by the caller); faults each entity's
    /// relationship a single time, so it is deliberately off the main actor.
    func backfillCardCounts() throws {
        try backfill(Subject.self)
        try backfill(Creator.self)
        try backfill(Place.self)
        try backfill(Collection.self)
        if modelContext.hasChanges {
            try modelContext.save()
        }
    }

    private func backfill<T>(_ type: T.Type) throws
    where T: PersistentModel & CardCountable {
        let items = try modelContext.fetch(FetchDescriptor<T>())
        for item in items {
            let actual = item.cards.count
            if item.cardCount != actual {
                item.cardCount = actual
            }
        }
    }
}
