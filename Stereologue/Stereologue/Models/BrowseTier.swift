//
//  BrowseTier.swift
//  Stereologue
//
//  How big a browse entity is, and how its tile is sized and filled.
//

import Foundation

/// Groups a browse entity (a collection, creator, subject, or place) by how
/// many cards it holds, so the browse grids can give a 1,171-card collection
/// a bigger tile than a nine-card one.
///
/// The boundaries are tuned to the bundled catalog rather than picked round:
/// they put roughly the top 3% of collections in `.large` and the next 8% in
/// `.medium`, which keeps the big tiles rare enough to mean something. They
/// hold up for the other three entity types, where the long tail is even
/// longer (over 70% of creators and subjects have fewer than ten cards).
nonisolated enum BrowseTier: CaseIterable, Sendable {
    case large
    case medium
    case small
    case minimal

    init(cardCount: Int) {
        switch cardCount {
        case 200...: self = .large
        case 100..<200: self = .medium
        case 10..<100: self = .small
        default: self = .minimal
        }
    }

    /// How many card fronts the tile files, and so how many preview images
    /// its fetch asks for. A bigger tile has the room to show more of them.
    var previewCount: Int {
        switch self {
        case .large: 5
        case .medium: 4
        case .small: 3
        case .minimal: 2
        }
    }

    /// The IIIF rendition the tile's cards are sourced at. The front card of
    /// a large tile is drawn several hundred points wide, where the 150px
    /// mosaic rendition the browse lists used would be visibly soft.
    var previewQuality: String {
        switch self {
        case .large, .medium: "w"   // 760px
        case .small, .minimal: "r"  // 300px
        }
    }

    /// The decoded width, in pixels, that the tile's images are resized to.
    /// Matches `previewQuality` so the decode is not wasted.
    var previewPixelWidth: CGFloat {
        switch self {
        case .large, .medium: 760
        case .small, .minimal: 300
        }
    }

    /// The tile's width range in the grid. Tiles are square in every tier, so
    /// the tier reads purely as size.
    var tileWidth: (minimum: CGFloat, maximum: CGFloat) {
        switch self {
        case .large: (260, 400)
        case .medium: (180, 260)
        case .small, .minimal: (130, 180)
        }
    }

    /// The heading above this tier's grid. It states the boundary rather than
    /// ranking the entities, because the sort inside each tier restarts
    /// alphabetically and the reader needs to know why.
    var sectionTitle: String {
        switch self {
        case .large: "200 or more cards"
        case .medium: "100 to 199 cards"
        case .small: "10 to 99 cards"
        case .minimal: "Fewer than 10 cards"
        }
    }

    /// `.small` and `.minimal` share a grid: same tile size, fewer cards
    /// inside. This is the tier whose section a tile is filed under.
    var section: BrowseTier {
        self == .minimal ? .small : self
    }
}

// MARK: - Series titles

/// Splits the catalog's series names into the part that repeats and the part
/// that identifies.
///
/// 668 of the 801 collections are named "Stereoscopic views of <place>", so
/// the prefix carries no information on a tile and sorting on the raw name
/// files almost everything under S. Creator, subject, and place names have no
/// such prefix and pass through unchanged.
nonisolated enum SeriesTitle {
    static func split(_ name: String) -> (prefix: String, title: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
        for prefix in ["Stereoscopic views of the ", "Stereoscopic views of "] {
            if let range = title.range(of: prefix, options: [.caseInsensitive, .anchored]) {
                let rest = String(title[range.upperBound...])
                guard !rest.isEmpty else { break }
                return (String(title[..<range.upperBound]).trimmingCharacters(in: .whitespaces), rest)
            }
        }
        return ("", title)
    }

    /// The identifying part alone — what browse grids sort on.
    static func identifying(_ name: String) -> String {
        split(name).title
    }

    /// The identifying part as a tile shows it, with only the first character
    /// raised. Stripping the prefix off "Stereoscopic views of arches,
    /// bridges and tunnels…" leaves a lowercase word that reads as a defect
    /// once the prefix is gone; `.capitalized` would wreck the rest of the
    /// name, so only the first character changes.
    static func display(_ name: String) -> String {
        let title = identifying(name)
        guard let first = title.first, first.isLowercase else { return title }
        return first.uppercased() + title.dropFirst()
    }
}
