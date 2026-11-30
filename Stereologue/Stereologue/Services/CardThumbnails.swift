//
//  CardThumbnails.swift
//  Stereologue
//
//  The one place a card thumbnail request is built. Every view that shows a
//  card's front — grid cell, filed box, daily hand, spatial strip — asks for
//  one of two renditions, so a card downloaded for one is a cache hit for the
//  others.
//

import Foundation
import Nuke

nonisolated enum CardThumbnail {

    enum Size: Sendable {
        /// Grid cells, the daily hand, the spatial strip, and the small boxes.
        case standard
        /// The front cards of the large and medium boxes, which are drawn
        /// several hundred points wide.
        case large

        /// The IIIF rendition: `r` is 300px and `w` is 760px on the long side.
        var quality: String {
            switch self {
            case .standard: "r"
            case .large: "w"
            }
        }

        var pixelWidth: CGFloat {
            switch self {
            case .standard: 300
            case .large: 760
            }
        }
    }

    /// The request for one card image.
    ///
    /// The resize pins the decoded bitmap to the rendition's width, which
    /// keeps the memory cache's cost accounting honest. The `.pixels` unit is
    /// essential: `.resize(width:)` defaults to `.points` and multiplies by
    /// the screen scale. Prefetchers use this same function, so the prefetched
    /// image lands under the key the view will look up.
    static func request(url: URL, size: Size = .standard) -> ImageRequest {
        ImageRequest(url: url, processors: [.resize(width: size.pixelWidth, unit: .pixels)])
    }

    /// The request for a card's front, or `nil` if the card has no image ID.
    static func request(for row: CardRow, size: Size = .standard) -> ImageRequest? {
        row.frontImageURL(quality: size.quality).map { request(url: $0, size: size) }
    }

    /// A prefetcher for grids. Warms the memory cache (the default), so cells
    /// appear decoded — `.diskCache` would only download bytes. Four
    /// concurrent requests rather than Nuke's two, since the data loader runs
    /// prefetches at low priority behind anything on screen.
    @MainActor
    static func makePrefetcher() -> ImagePrefetcher {
        ImagePrefetcher(pipeline: .shared, destination: .memoryCache, maxConcurrentRequestCount: 4)
    }
}
