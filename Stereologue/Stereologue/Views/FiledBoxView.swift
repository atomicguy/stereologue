//
//  FiledBoxView.swift
//  Stereologue
//
//  Browse tiles drawn as a box of cards filed upright, and the tiered grid
//  that lays them out.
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
struct FiledBoxView: View {
    /// The entity's full name, used for the accessibility label.
    let name: String
    let count: Int
    let tier: BrowseTier
    let imageURLs: [URL]
    var isLoadingPreview: Bool = false

    /// Fraction of the tile taken by the label, the inset above the first
    /// card, and the card's width.
    private let labelFraction: CGFloat = 0.15
    private let topFraction: CGFloat = 0.05
    private let cardWidthFraction: CGFloat = 0.88

    /// The request used to load one filed card.
    ///
    /// Shared by `BrowseFiledBoxGrid`'s prefetcher so the prefetched, decoded,
    /// and resized image lands in the memory cache under the same key the tile
    /// requests. The `.pixels` unit is essential: `.resize(width:)` defaults to
    /// `.points` and multiplies by the screen scale.
    static func thumbnailRequest(for url: URL, tier: BrowseTier) -> ImageRequest {
        ImageRequest(
            url: url,
            processors: [.resize(width: tier.previewPixelWidth, unit: .pixels)]
        )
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
                        }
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
        let leading = (size.width - cardWidth) / 2
        let room = size.height * (1 - topFraction - labelFraction) - cardHeight
        let urls = Array(imageURLs.prefix(tier.previewCount))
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
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .shadow(color: .black.opacity(0.45), radius: 3, y: -2)
                    .offset(x: leading, y: top + step * CGFloat(index))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func filedCard(_ url: URL) -> some View {
        ReloadableImage(request: Self.thumbnailRequest(for: url, tier: tier)) { image in
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        } placeholder: { _ in
            CardMaterials.unlitStock
        }
        .clipped()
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

// MARK: - The tile's preview fetch

/// Wraps `FiledBoxView` with the bounded preview fetch, run on the background
/// `CatalogQueryService` so scrolling never blocks on SwiftData.
private struct FiledBoxTile: View {
    let name: String
    let count: Int
    let tier: BrowseTier
    let cardPredicate: Predicate<StereoCard>
    let queryService: CatalogQueryService?

    @State private var imageURLs: [URL] = []
    @State private var isLoadingPreview = true

    var body: some View {
        FiledBoxView(
            name: name,
            count: count,
            tier: tier,
            imageURLs: imageURLs,
            isLoadingPreview: isLoadingPreview
        )
        .task(id: name) { await load() }
    }

    private func load() async {
        guard let queryService else {
            isLoadingPreview = false
            return
        }
        isLoadingPreview = true
        imageURLs = await queryService.previewImageURLs(
            matching: cardPredicate,
            quality: tier.previewQuality,
            limit: tier.previewCount
        )
        isLoadingPreview = false
    }
}

// MARK: - The grid

/// A browse grid of filed boxes, grouped into size tiers.
///
/// `LazyVGrid` cannot span cells, so instead of one dense grid this is one
/// grid per tier, each with its own tile width. Every tile stays square, so
/// the tier reads purely as size. Within a tier, entities sort on the
/// identifying part of the name (see `SeriesTitle`), which files
/// "Stereoscopic views of Niagara Falls" under N rather than S.
struct BrowseFiledBoxGrid<Entity: Hashable>: View {
    let entities: [Entity]
    let id: KeyPath<Entity, String>
    let title: (Entity) -> String
    let count: KeyPath<Entity, Int>
    let predicate: (Entity) -> Predicate<StereoCard>

    @Environment(\.catalogQueryService) private var queryService
    // Prefetch into the memory cache (the default) so tiles appear decoded:
    // .diskCache would only download bytes and skip the expensive decode.
    @State private var prefetcher = ImagePrefetcher(
        pipeline: .shared,
        destination: .memoryCache
    )
    // Entities already queued for prefetch, so repeated `onAppear` callbacks
    // don't re-run the bounded preview fetch.
    @State private var prefetchedKeys: Set<String> = []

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
        let items: [Item]
        var id: String { "\(tier)" }
    }

    private var sections: [Section] {
        let byTier = Dictionary(grouping: entities) {
            BrowseTier(cardCount: $0[keyPath: count]).section
        }
        return [BrowseTier.large, .medium, .small].compactMap { tier in
            guard let group = byTier[tier], !group.isEmpty else { return nil }
            let sorted = group.sorted {
                SeriesTitle.identifying(title($0))
                    .localizedStandardCompare(SeriesTitle.identifying(title($1))) == .orderedAscending
            }
            let items = sorted.enumerated().map { index, entity in
                Item(
                    index: index,
                    entity: entity,
                    tier: BrowseTier(cardCount: entity[keyPath: count]),
                    id: entity[keyPath: id]
                )
            }
            return Section(tier: tier, items: items)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(section.tier.sectionTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        grid(for: section)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 12)
        }
        .onDisappear { prefetcher.stopPrefetching() }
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
                        name: title(item.entity),
                        count: item.entity[keyPath: count],
                        tier: item.tier,
                        cardPredicate: predicate(item.entity),
                        queryService: queryService
                    )
                    .onAppear { prefetchAhead(in: section, from: item.index) }
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Warms the memory cache with preview images for the next several tiles
    /// in the same section, so their cards are decoded before they scroll into
    /// view. The bounded fetches run on the background query service.
    private func prefetchAhead(in section: Section, from index: Int) {
        guard let queryService else { return }
        let range = (index + 1)..<min(index + 7, section.items.count)
        guard !range.isEmpty else { return }

        let upcoming = section.items[range].filter { !prefetchedKeys.contains($0.id) }
        guard !upcoming.isEmpty else { return }
        upcoming.forEach { prefetchedKeys.insert($0.id) }
        let work = upcoming.map { (tier: $0.tier, predicate: predicate($0.entity)) }

        Task { @MainActor in
            var requests: [ImageRequest] = []
            for item in work {
                let urls = await queryService.previewImageURLs(
                    matching: item.predicate,
                    quality: item.tier.previewQuality,
                    limit: item.tier.previewCount
                )
                requests += urls.map { FiledBoxView.thumbnailRequest(for: $0, tier: item.tier) }
            }
            guard !requests.isEmpty else { return }
            prefetcher.startPrefetching(with: requests)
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
