//
//  FiledBoxView.swift
//  Stereologue
//
//  Browse tiles drawn as a box of cards filed upright, and the tiered grid
//  that lays them out. This is how every group of cards is shown — collections,
//  subjects, creators, places, dates, and the Library's sets to open.
//

import SwiftUI
import SwiftData
import Nuke

// MARK: - The tile

/// A browse entity as a box of cards standing on edge, seen from the front.
///
/// Each card covers all but the top band of the one behind it, so a tile
/// shows several cards at once instead of a single face-up thumbnail. The NYPL
/// scans include the card's mount, so those bands carry the mount colors —
/// the yellows, oranges, and greys that identify a publisher or a period at a
/// glance, and that a single face-up card throws away.
///
/// The tile reports what its cards are doing: a spinner in the corner while
/// any is still downloading, a reload button if any failed, and an empty-box
/// mark if the entity has no images to show.
struct FiledBoxView: View {
    /// The entity's full name, used for the accessibility label.
    let name: String
    let count: Int
    let tier: BrowseTier
    let imageURLs: [URL]
    var isLoadingPreview: Bool = false

    /// How each card's request ended, by URL. Keyed by URL rather than index
    /// so a change of `imageURLs` needs no reset (a reset could race the new
    /// cards' completions and strand the spinner); an entry for a URL that is
    /// no longer shown is simply never read.
    @State private var statuses: [URL: CardImageStatus] = [:]
    /// Changing this gives every card a fresh identity, which re-issues the
    /// requests that failed.
    @State private var reloadToken = 0

    private enum CardImageStatus {
        case loaded, missing, failed
    }

    /// Fraction of the tile taken by the label, the inset above the first
    /// card, and the card's width.
    private let labelFraction: CGFloat = 0.15
    private let topFraction: CGFloat = 0.05
    private let cardWidthFraction: CGFloat = 0.88

    private var shownURLs: [URL] {
        Array(imageURLs.prefix(tier.previewCount))
    }

    private var isDownloading: Bool {
        shownURLs.contains { statuses[$0] == nil }
    }

    /// Whether any card ended without an image. A "missing" answer counts: the
    /// server has been seen to return 404 for an image it served a moment later.
    private var hasFailures: Bool {
        shownURLs.contains { statuses[$0] == .failed || statuses[$0] == .missing }
    }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        tray
                        filedCards(in: proxy.size)
                        if isLoadingPreview {
                            ProgressView()
                                .controlSize(.small)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if shownURLs.isEmpty {
                            emptyMark
                        }
                        statusBadge
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .padding(6)
                        countBadge
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                            .padding(6)
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            label(height: proxy.size.height * labelFraction)
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            #if os(iOS) || os(visionOS)
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 12))
            .hoverEffect(.lift)
            #endif
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), \(count) cards")
    }

    /// The inside of the box: a dark ground, shaded at the top as if lit from
    /// the front, so the cards read as standing in something.
    private var tray: some View {
        CardMaterials.tray
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [.black.opacity(0.45), .clear],
                    startPoint: .top,
                    endPoint: .center
                )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func filedCards(in size: CGSize) -> some View {
        let cardWidth = size.width * cardWidthFraction
        // Stereoview cards are about 7×3.5 inches, so ~1.6:1 for the front.
        let cardHeight = cardWidth / 1.6
        // The scans show the card, with its own rounded corners, on a dark
        // backdrop. A clip tighter than the card's corner leaves that backdrop
        // showing as black wedges, so the clip is rounder than the card:
        // about 14% of its height cuts the backdrop away without reaching
        // into the card itself.
        let cornerRadius = cardHeight * 0.14
        let leading = (size.width - cardWidth) / 2
        let room = size.height * (1 - topFraction - labelFraction) - cardHeight
        let urls = shownURLs
        // A single card sits centered in the tray rather than pinned to the
        // top, where it would look like the rest failed to load.
        let step = urls.count > 1 ? max(0, room) / CGFloat(urls.count - 1) : 0
        let top = urls.count > 1
            ? size.height * topFraction
            : (size.height * (1 - labelFraction) - cardHeight) / 2

        return ZStack(alignment: .topLeading) {
            // Drawn in order, so each card covers all but the top band of the
            // one before it and the last card is the one fully in view.
            ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                filedCard(url)
                    .frame(width: cardWidth, height: cardHeight, alignment: .top)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.45), radius: 3, y: -2)
                    .offset(x: leading, y: top + step * CGFloat(index))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .id(reloadToken)
    }

    private func filedCard(_ url: URL) -> some View {
        ReloadableImage(
            request: CardThumbnail.request(url: url, size: tier.thumbnailSize),
            onCompletion: { record($0, for: url) }
        ) { image in
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        } placeholder: { phase in
            CardMaterials.unlitStock
                .overlay {
                    // Only the front card is fully in view; on the others
                    // this sits under the card in front, which is fine — the
                    // box's badge carries the state for the whole stack.
                    if case .missing = phase {
                        Image(systemName: "photo.badge.exclamationmark")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
        }
        .clipped()
    }

    private func record(_ result: Result<ImageResponse, Error>, for url: URL) {
        switch result {
        case .success:
            statuses[url] = .loaded
        case .failure(let error):
            statuses[url] = error.isMissingImage ? .missing : .failed
        }
    }

    private func reloadFailed() {
        for url in shownURLs where statuses[url] == .failed || statuses[url] == .missing {
            statuses[url] = nil
        }
        reloadToken += 1
    }

    /// Top-left of the box: a spinner while any card is still arriving, or a
    /// reload button once the rest have settled and some failed.
    @ViewBuilder
    private var statusBadge: some View {
        if !isLoadingPreview, isDownloading {
            ProgressView()
                .controlSize(.mini)
                .padding(5)
                .background(.black.opacity(0.55), in: Capsule())
                .environment(\.colorScheme, .dark)
        } else if hasFailures {
            ImageReloadButton(showsLabel: false, action: reloadFailed)
        }
    }

    /// An entity whose cards have no usable images.
    private var emptyMark: some View {
        VStack(spacing: 4) {
            Image(systemName: "photo.on.rectangle")
                .font(.title2)
            Text("No images")
                .font(.caption2)
        }
        .foregroundStyle(.white.opacity(0.5))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The card count, as a badge on the box rather than a column in the
    /// label. Sharing the label with the title truncated most names in the
    /// smaller tiers, where the tile is only 130 points wide.
    private var countBadge: some View {
        Text(count.formatted())
            .font(.caption2.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.black.opacity(0.55), in: Capsule())
    }

    /// A paper label across the front of the box. Deliberately opaque: a
    /// translucent band over a busy photograph is where a title goes to hide.
    private func label(height: CGFloat) -> some View {
        Text(SeriesTitle.display(name))
            .font(titleFont)
            .fontWeight(.semibold)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(CardMaterials.ink)
            .padding(.horizontal, tier == .large ? 12 : 8)
            .frame(height: height)
            .background(CardMaterials.stock)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(.black.opacity(0.2))
                    .frame(height: 0.5)
            }
    }

    private var titleFont: Font {
        switch tier {
        case .large: .headline
        case .medium: .subheadline
        case .small, .minimal: .caption
        }
    }
}

// MARK: - Preview URLs

/// The preview URLs the grid's tiles show, fetched once per entity.
///
/// Before this, every tile re-ran its SwiftData fetch each time it scrolled
/// into view, and the prefetcher ran the same fetch a second time ahead of it.
/// Here both go through one cache, so an entity is queried once. It is a plain
/// class, not `@Observable`: tiles read it when they appear, and mutating it
/// must not invalidate the grid (which would re-run its body on every tile
/// that scrolls into view).
@MainActor
private final class BrowsePreviewStore {
    private var urls: [String: [URL]] = [:]
    /// The prefetch walk in progress. A new one replaces it, so scrolling
    /// quickly drops the queries for tiles already scrolled past.
    var prefetchTask: Task<Void, Never>?

    func cached(_ key: String) -> [URL]? {
        urls[key]
    }

    func load(
        key: String,
        tier: BrowseTier,
        predicate: Predicate<StereoCard>,
        service: CatalogQueryService
    ) async -> [URL] {
        if let hit = urls[key] { return hit }
        let result = await service.previewImageURLs(
            matching: predicate, quality: tier.previewQuality, limit: tier.previewCount
        )
        // An empty result may be a failed fetch, so it is not remembered: the
        // next appearance asks again rather than caching a blank box.
        if !result.isEmpty { urls[key] = result }
        return result
    }
}

// MARK: - The tile's preview fetch

/// Wraps `FiledBoxView` with the bounded preview fetch, run on the background
/// `CatalogQueryService` so scrolling never blocks on SwiftData.
private struct FiledBoxTile: View {
    let key: String
    let name: String
    let count: Int
    let tier: BrowseTier
    let cardPredicate: Predicate<StereoCard>
    let queryService: CatalogQueryService?
    let store: BrowsePreviewStore

    @State private var imageURLs: [URL]
    @State private var isLoadingPreview: Bool

    init(
        key: String, name: String, count: Int, tier: BrowseTier,
        cardPredicate: Predicate<StereoCard>, queryService: CatalogQueryService?,
        store: BrowsePreviewStore
    ) {
        self.key = key
        self.name = name
        self.count = count
        self.tier = tier
        self.cardPredicate = cardPredicate
        self.queryService = queryService
        self.store = store
        // A tile that has been seen before starts with its cards, so it does
        // not flash a spinner on the way back into view.
        let cached = store.cached(Self.cacheKey(key, tier))
        _imageURLs = State(initialValue: cached ?? [])
        _isLoadingPreview = State(initialValue: cached == nil)
    }

    static func cacheKey(_ key: String, _ tier: BrowseTier) -> String {
        "\(key)|\(tier)"
    }

    var body: some View {
        FiledBoxView(
            name: name,
            count: count,
            tier: tier,
            imageURLs: imageURLs,
            isLoadingPreview: isLoadingPreview
        )
        .task(id: key) { await load() }
    }

    private func load() async {
        guard let queryService else {
            isLoadingPreview = false
            return
        }
        let cacheKey = Self.cacheKey(key, tier)
        if let cached = store.cached(cacheKey) {
            imageURLs = cached
            isLoadingPreview = false
            return
        }
        isLoadingPreview = true
        imageURLs = await store.load(
            key: cacheKey, tier: tier, predicate: cardPredicate, service: queryService
        )
        isLoadingPreview = false
    }
}

// MARK: - The grid

/// A browse grid of filed boxes.
///
/// By default the entities are grouped into size tiers: `LazyVGrid` cannot
/// span cells, so this is one grid per tier, each with its own tile width.
/// Every tile stays square, so the tier reads purely as size. Within a tier,
/// entities sort on the identifying part of the name (see `SeriesTitle`),
/// which files "Stereoscopic views of Niagara Falls" under N rather than S.
///
/// Pass `flatTier` for entities that have an order of their own (years): they
/// then share one grid of one tile size, in the order given.
struct BrowseFiledBoxGrid<Entity: Hashable>: View {
    let entities: [Entity]
    let id: KeyPath<Entity, String>
    let title: (Entity) -> String
    let count: KeyPath<Entity, Int>
    /// Must require `frontImageID != nil`: the preview fetch limits before it
    /// drops imageless cards, so a predicate that allows them can leave a tile
    /// with fewer previews than the entity has images for.
    let predicate: (Entity) -> Predicate<StereoCard>
    var flatTier: BrowseTier?

    @Environment(\.catalogQueryService) private var queryService
    @State private var prefetcher = CardThumbnail.makePrefetcher()
    @State private var store = BrowsePreviewStore()
    /// Built once per change of `entities`, not per body pass: the sort is
    /// localized and the grid's body re-runs as tiles come and go.
    @State private var sections: [Section] = []

    /// One entity with the position the prefetcher needs, so a tile's
    /// appearance never has to search the section for itself.
    private struct Item: Identifiable {
        let index: Int
        let entity: Entity
        let tier: BrowseTier
        let id: String
    }

    private struct Section: Identifiable {
        let tier: BrowseTier
        /// `nil` for the flat grid, which has no size headings.
        let heading: String?
        let items: [Item]
        var id: String { "\(tier)" }
    }

    private func makeSections() -> [Section] {
        if let flatTier {
            let items = entities.enumerated().map { index, entity in
                Item(index: index, entity: entity, tier: flatTier, id: entity[keyPath: id])
            }
            return items.isEmpty ? [] : [Section(tier: flatTier, heading: nil, items: items)]
        }

        let byTier = Dictionary(grouping: entities) {
            BrowseTier(cardCount: $0[keyPath: count]).section
        }
        return [BrowseTier.large, .medium, .small].compactMap { tier in
            guard let group = byTier[tier], !group.isEmpty else { return nil }
            let sorted = group
                .map { (key: SeriesTitle.identifying(title($0)), entity: $0) }
                .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            let items = sorted.enumerated().map { index, pair in
                Item(
                    index: index,
                    entity: pair.entity,
                    tier: BrowseTier(cardCount: pair.entity[keyPath: count]),
                    id: pair.entity[keyPath: id]
                )
            }
            return Section(tier: tier, heading: tier.sectionTitle, items: items)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        if let heading = section.heading {
                            Text(heading)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        grid(for: section)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 12)
        }
        .task(id: entities.count) { sections = makeSections() }
        .onDisappear { store.prefetchTask?.cancel(); prefetcher.stopPrefetching() }
    }

    private func grid(for section: Section) -> some View {
        let width = section.tier.tileWidth
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: width.minimum, maximum: width.maximum), spacing: 14)],
            spacing: 14
        ) {
            ForEach(section.items) { item in
                NavigationLink(value: item.entity) {
                    FiledBoxTile(
                        key: item.id,
                        name: title(item.entity),
                        count: item.entity[keyPath: count],
                        tier: item.tier,
                        cardPredicate: predicate(item.entity),
                        queryService: queryService,
                        store: store
                    )
                    .onAppear { prefetchAhead(in: section, from: item.index) }
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Warms the memory cache with preview images for the next several tiles
    /// in the same section, so their cards are decoded before they scroll into
    /// view. The bounded fetches run on the background query service, and share
    /// the tiles' own cache so no entity is queried twice.
    private func prefetchAhead(in section: Section, from index: Int) {
        guard let queryService else { return }
        let range = (index + 1)..<min(index + 7, section.items.count)
        guard !range.isEmpty else { return }

        let work = section.items[range].map {
            (key: $0.id, tier: $0.tier, predicate: predicate($0.entity))
        }
        let store = store
        let prefetcher = prefetcher
        store.prefetchTask?.cancel()
        store.prefetchTask = Task { @MainActor in
            for item in work {
                let urls = await store.load(
                    key: FiledBoxTile.cacheKey(item.key, item.tier),
                    tier: item.tier,
                    predicate: item.predicate,
                    service: queryService
                )
                guard !Task.isCancelled else { return }
                // Started per entity, as each arrives, rather than after the
                // whole walk: the nearest tiles begin downloading first.
                let requests = urls.map { CardThumbnail.request(url: $0, size: item.tier.thumbnailSize) }
                if !requests.isEmpty { prefetcher.startPrefetching(with: requests) }
            }
        }
    }
}

#if DEBUG
#Preview("Tile", traits: .sizeThatFitsLayout) {
    HStack(alignment: .top, spacing: 16) {
        FiledBoxView(
            name: "Stereoscopic views of Niagara Falls.",
            count: 1171,
            tier: .large,
            imageURLs: PreviewSampleData.sampleRows.compactMap { $0.frontImageURL(quality: "w") }
        )
        .frame(width: 320)
        FiledBoxView(
            name: "Stereoscopic views of Walton, New York",
            count: 10,
            tier: .small,
            imageURLs: PreviewSampleData.sampleRows.compactMap { $0.frontImageURL(quality: "r") }
        )
        .frame(width: 160)
    }
    .padding()
    .previewEnvironment()
}
#endif
