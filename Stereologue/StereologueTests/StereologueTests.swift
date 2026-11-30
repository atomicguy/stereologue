//
//  StereologueTests.swift
//  StereologueTests
//
//  Created by Adam Schuster on 7/7/25.
//

import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import SwiftData
import Nuke
@testable import Stereologue

struct StereologueTests {

    @Test func restorePreservesDimensionsForEveryStyle() throws {
        let input = try #require(Self.makeTestImage(width: 96, height: 64))
        let pipeline = RestorationPipeline()

        for style in RestorationStyle.allCases {
            let output = pipeline.restore(input, style: style)
            #expect(output.width == input.width, "\(style) changed width")
            #expect(output.height == input.height, "\(style) changed height")
            #expect(!Self.isUniform(output), "\(style) collapsed to a flat color")
        }
    }

    /// Mirrors the real call site (SpatialPhotoService's preparedStereoPair):
    /// the two eyes restored concurrently through `async let` on the shared,
    /// Sendable pipeline.
    @Test func restoreRunsConcurrentlyForBothEyes() async throws {
        let left = try #require(Self.makeTestImage(width: 300, height: 200))
        let right = try #require(Self.makeTestImage(width: 300, height: 200))
        let pipeline = RestorationPipeline()

        async let leftOut = pipeline.restore(left, style: .enhance)
        async let rightOut = pipeline.restore(right, style: .enhance)
        let (l, r) = await (leftOut, rightOut)

        #expect(l.width == left.width)
        #expect(r.width == right.width)
    }

    @Test func matchPairLeavesBalancedPairUntouched() throws {
        let image = try #require(Self.makeTestImage(width: 64, height: 64))
        let pipeline = RestorationPipeline()

        let matched = pipeline.matchPair(left: image, right: image)

        // Identical eyes are already balanced; the pipeline should short-circuit
        // and hand back the very same images rather than re-rendering them.
        #expect(matched.left === image)
        #expect(matched.right === image)
    }

    @Test func variantKeyDistinguishesEveryRenderInput() {
        let base = SpatialPhotoCardData(
            uuid: "abc", frontImageID: "G1",
            leftDetection: ImageDetection(x: 100, y: 200, width: 300, height: 400),
            rightDetection: ImageDetection(x: 500, y: 200, width: 300, height: 400),
            imageWidth: 1000, imageHeight: 500
        )
        let original = SpatialPhotoService.variantKey(for: base, quality: "v", style: nil, tier: .preview)
        let styled = SpatialPhotoService.variantKey(for: base, quality: "v", style: .enhance, tier: .preview)
        let otherStyle = SpatialPhotoService.variantKey(for: base, quality: "v", style: .preserveTone, tier: .preview)
        let fullTier = SpatialPhotoService.variantKey(for: base, quality: "v", style: nil, tier: .full)
        let lowRes = SpatialPhotoService.variantKey(for: base, quality: "w", style: nil, tier: .preview)

        // A user crop edit must never hit the old crop's cache entry.
        let recropped = SpatialPhotoCardData(
            uuid: base.uuid, frontImageID: base.frontImageID,
            leftDetection: ImageDetection(x: 110, y: 200, width: 300, height: 400),
            rightDetection: base.rightDetection,
            imageWidth: base.imageWidth, imageHeight: base.imageHeight
        )
        let recroppedKey = SpatialPhotoService.variantKey(for: recropped, quality: "v", style: nil, tier: .preview)

        #expect(Set([original, styled, otherStyle, fullTier, lowRes, recroppedKey]).count == 6)
        #expect(original == SpatialPhotoService.variantKey(for: base, quality: "v", style: nil, tier: .preview))
        #expect(original.hasPrefix("abc_"), "variant keys group by card uuid prefix")
    }

    // MARK: - Catalog paging (against the real bundled store)

    /// Opens a private copy of the bundled catalog. Also exercises SwiftData's
    /// lightweight migration of the shipped store to the current schema (e.g.
    /// the `title` index), which is exactly what happens on a user's device.
    private static func makeBundledCatalogContainer() throws -> ModelContainer {
        let bundled = try #require(Bundle.main.url(forResource: "CatalogStore", withExtension: "store"))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StereologueTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("CatalogStore.store")
        try FileManager.default.copyItem(at: bundled, to: url)
        let schema = Schema([StereoCard.self, Creator.self, Subject.self, Place.self, Collection.self])
        let config = ModelConfiguration("CatalogStoreTest", schema: schema, url: url, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: config)
    }

    @Test func catalogPagesRowsInStableOrderOffMainActor() async throws {
        let container = try Self.makeBundledCatalogContainer()
        let service = CatalogQueryService(modelContainer: container)
        let sort = CardRow.defaultSort

        let clock = ContinuousClock()
        let start = clock.now
        let page0 = await service.cardRows(matching: nil, sortBy: sort, offset: 0, limit: 80)
        let page1 = await service.cardRows(matching: nil, sortBy: sort, offset: 80, limit: 80)
        let deep = await service.cardRows(matching: nil, sortBy: sort, offset: 30_000, limit: 80)
        let elapsed = clock.now - start

        #expect(page0.count == 80)
        #expect(page1.count == 80)
        #expect(deep.count == 80)
        #expect(Set(page0.map(\.uuid)).isDisjoint(with: page1.map(\.uuid)))
        #expect(Set(page1.map(\.uuid)).isDisjoint(with: deep.map(\.uuid)))
        let first = try #require(page0.first?.title)
        let far = try #require(deep.first?.title)
        #expect(first.localizedStandardCompare(far) != .orderedDescending)
        // Three title-sorted pages, including one deep into the catalog. With
        // the title index this is milliseconds; without it each page re-sorts
        // 41K rows.
        #expect(elapsed < .seconds(2), "paging took \(elapsed)")
    }

    @Test func catalogRowsByUUIDPreserveRequestedOrder() async throws {
        let container = try Self.makeBundledCatalogContainer()
        let service = CatalogQueryService(modelContainer: container)

        let page = await service.cardRows(matching: nil, sortBy: CardRow.defaultSort, offset: 0, limit: 6)
        let requested = Array(page.map(\.uuid).reversed())
        let rows = await service.cardRows(uuids: requested + ["not-a-card"])

        #expect(rows.map(\.uuid) == requested)
    }

    @Test func catalogSearchPredicatePagesTooOffMainActor() async throws {
        let container = try Self.makeBundledCatalogContainer()
        let service = CatalogQueryService(modelContainer: container)
        let text = "bridge"
        let predicate = #Predicate<StereoCard> { $0.title.localizedStandardContains(text) }

        let rows = await service.cardRows(matching: predicate, sortBy: CardRow.defaultSort, offset: 0, limit: 40)

        #expect(rows.count == 40)
        #expect(rows.allSatisfy { $0.title.localizedStandardContains(text) })
    }

    // MARK: - Daily picks

    @Test func splitMix64IsDeterministicPerSeed() {
        var a = SplitMix64(seed: 42)
        var b = SplitMix64(seed: 42)
        var c = SplitMix64(seed: 43)
        let fromA = (0..<8).map { _ in a.next() }
        let fromB = (0..<8).map { _ in b.next() }
        let fromC = (0..<8).map { _ in c.next() }
        #expect(fromA == fromB)
        #expect(fromA != fromC)
        #expect(Set(fromA).count == 8)
    }

    @Test func dailySeedChangesAtLocalMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let lateEvening = try #require(calendar.date(from: DateComponents(year: 2026, month: 9, day: 16, hour: 23, minute: 59)))
        let justAfter = lateEvening.addingTimeInterval(120)
        #expect(DailySeed.day(for: lateEvening, calendar: calendar) + 1 == DailySeed.day(for: justAfter, calendar: calendar))
        #expect(DailySeed.seed(day: 10) != DailySeed.seed(day: 11))
        #expect(DailySeed.seed(day: 10) != DailySeed.seed(day: 10, shuffle: 1))
    }

    @Test func setPickLabelLiftsThePlaceOutOfTheSeriesName() {
        #expect(SeriesTitle.split("Stereoscopic views of Niagara Falls.") == ("Stereoscopic views of", "Niagara Falls"))
        #expect(SeriesTitle.split("Stereoscopic views of the Yosemite Valley, California") == ("Stereoscopic views of the", "Yosemite Valley, California"))
        #expect(SeriesTitle.split("Stereoscopic Views of Southern California") == ("Stereoscopic Views of", "Southern California"))
        #expect(SeriesTitle.split("War views") == ("", "War views"))
    }

    /// The same seed must draw the same hand on every launch, the hand must
    /// spread across collections, and every set offered must be big enough to
    /// be worth opening.
    @Test func dailyPicksAreReproducibleAndSpreadAcrossCollections() async throws {
        let container = try Self.makeBundledCatalogContainer()
        let service = CatalogQueryService(modelContainer: container)

        let first = await service.dailyPicks(seed: 20_701)
        let again = await service.dailyPicks(seed: 20_701)
        let other = await service.dailyPicks(seed: 20_702)

        #expect(first == again)
        #expect(first.cards.map(\.uuid) != other.cards.map(\.uuid))
        #expect(first.cards.count == 8)
        #expect(Set(first.cards.map(\.uuid)).count == 8)
        #expect(first.cards.allSatisfy { $0.frontImageID != nil })
        #expect(first.sets.count == 3)
        #expect(Set(first.sets.map(\.name)).count == 3)
        #expect(first.sets.allSatisfy { $0.cardCount >= 10 && !$0.previewImageURLs.isEmpty })
    }

    // MARK: - Browse tiers

    @Test func browseTiersSplitAtTheDocumentedBoundaries() {
        #expect(BrowseTier(cardCount: 1171) == .large)
        #expect(BrowseTier(cardCount: 200) == .large)
        #expect(BrowseTier(cardCount: 199) == .medium)
        #expect(BrowseTier(cardCount: 100) == .medium)
        #expect(BrowseTier(cardCount: 99) == .small)
        #expect(BrowseTier(cardCount: 10) == .small)
        #expect(BrowseTier(cardCount: 9) == .minimal)
        #expect(BrowseTier(cardCount: 0) == .minimal)
        // The smallest tier shares the small tier's grid and tile size.
        #expect(BrowseTier.minimal.section == .small)
        #expect(BrowseTier.allCases.allSatisfy { $0.previewCount >= 2 || $0 == .minimal })
    }

    /// The tiers only carry meaning if the big tile stays rare. Measured
    /// against the bundled catalog, not asserted in the abstract.
    @Test func browseTiersKeepLargeTilesRareInTheRealCatalog() async throws {
        let container = try Self.makeBundledCatalogContainer()
        let context = ModelContext(container)
        let counts = try context.fetch(FetchDescriptor<Collection>()).map(\.cards.count)
        #expect(counts.count > 700)

        let tiers = counts.map { BrowseTier(cardCount: $0) }
        let large = Double(tiers.count { $0 == .large }) / Double(tiers.count)
        let wide = Double(tiers.count { $0 == .large || $0 == .medium }) / Double(tiers.count)
        #expect(large < 0.06, "large tiles are \(large * 100)% of collections")
        #expect(wide < 0.20, "large and medium are \(wide * 100)% of collections")
        #expect(tiers.contains(.large))
        #expect(tiers.contains(.minimal))
    }

    /// Sorting on the raw name files 668 of 801 collections under S. The
    /// identifying part is what the grids sort and label on.
    @Test func seriesTitlesSortOnThePlaceNotThePrefix() {
        let names = [
            "Stereoscopic views of Niagara Falls.",
            "Stereoscopic views of the Adirondacks",
            "War views",
            "Stereoscopic Views of Zanzibar",
        ]
        let sorted = names.sorted {
            SeriesTitle.identifying($0).localizedStandardCompare(SeriesTitle.identifying($1)) == .orderedAscending
        }
        #expect(sorted.map(SeriesTitle.identifying) == ["Adirondacks", "Niagara Falls", "War views", "Zanzibar"])
    }

    /// Stripping the prefix can leave a lowercase word, which reads as a
    /// defect on a tile. Only the first character is raised — capitalizing
    /// the whole string would rewrite the place names.
    @Test func seriesTitlesRaiseOnlyTheFirstCharacterForDisplay() {
        #expect(SeriesTitle.display("Stereoscopic views of arches, bridges and tunnels in Central Park, New York City.")
            == "Arches, bridges and tunnels in Central Park, New York City")
        #expect(SeriesTitle.display("Stereoscopic views of the Yosemite valley, California")
            == "Yosemite valley, California")
        #expect(SeriesTitle.display("War views") == "War views")
    }

    // MARK: - Restoration evaluation set

    /// The fixture must load from the app bundle, cover every category, and
    /// name only cards that exist in the bundled catalog with both stereo
    /// detections — otherwise the eval tool and golden tests judge nothing.
    @Test func restorationEvalSetIsConsistentWithCatalog() async throws {
        let evalSet = try RestorationEvalSet.load()
        #expect(evalSet.cards.count >= 36)
        let categories = Set(evalSet.cards.map(\.category))
        #expect(categories == Set(RestorationEvalSet.categories))
        #expect(Set(evalSet.cards.map(\.uuid)).count == evalSet.cards.count, "duplicate uuids")

        let container = try Self.makeBundledCatalogContainer()
        let service = CatalogQueryService(modelContainer: container)
        let rows = await service.cardRows(uuids: evalSet.cards.map(\.uuid))
        #expect(rows.count == evalSet.cards.count, "every eval card must exist in the catalog")
        #expect(rows.allSatisfy { $0.hasStereoDetections })
    }

    // MARK: - Golden renders

    /// `StereologueTests/Fixtures/`: `eval-<category>-<uuid>-L.jpg` inputs
    /// (512 px left-eye crops of evaluation-set cards) and their
    /// `golden-…-<style>.jpg` renders. JPEG (quality 92) keeps the fixtures
    /// near a megabyte; its error is far below the 2 % tolerance.
    private static var fixturesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    /// Every tone style, on every committed eye crop, must stay within 2 %
    /// mean absolute pixel difference of its committed golden render.
    ///
    /// To re-record after an intentional change, run the suite with
    /// `TEST_RUNNER_STEREOLOGUE_RECORD_GOLDENS=1`. The sandboxed test host
    /// can't write into the source tree, so the new goldens land in
    /// `RecordedGoldens/` under the host's temporary directory (the path is
    /// printed); copy them into `Fixtures/` and review them in the
    /// Restoration Eval tool before committing.
    @Test(arguments: RestorationStyle.allCases)
    func toneStylesMatchGoldenRenders(style: RestorationStyle) throws {
        let dir = Self.fixturesDirectory
        let sources = try FileManager.default
            .contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("eval-") && $0.pathExtension == "jpg" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        #expect(sources.count >= 4, "no eval-*.jpg fixtures in \(dir.path)")

        let record = ProcessInfo.processInfo.environment["STEREOLOGUE_RECORD_GOLDENS"] == "1"
        let recordDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RecordedGoldens", isDirectory: true)
        if record {
            try FileManager.default.createDirectory(at: recordDir, withIntermediateDirectories: true)
            print("STEREOLOGUE_RECORD_GOLDENS: writing to \(recordDir.path)")
        }
        let pipeline = RestorationPipeline()

        for source in sources {
            let input = try #require(Self.loadImage(source))
            let output = pipeline.restore(input, style: style)
            #expect(output.width == input.width && output.height == input.height)

            let goldenName = source.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "eval-", with: "golden-") + "-\(style.rawValue).jpg"
            let goldenURL = dir.appendingPathComponent(goldenName)
            if record {
                try Self.writeJPEG(output, to: recordDir.appendingPathComponent(goldenName))
                continue
            }
            let golden = try #require(
                Self.loadImage(goldenURL),
                "missing \(goldenName); record with STEREOLOGUE_RECORD_GOLDENS=1"
            )
            let difference = try #require(Self.meanAbsoluteDifference(output, golden))
            #expect(difference < 0.02, "\(goldenName) drifted by \(difference * 100)% mean pixel difference")
        }
    }

    private static func loadImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func writeJPEG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.jpeg.identifier as CFString, 1, nil
        ) else { throw CocoaError(.fileWriteUnknown) }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.92]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func rgba(_ image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: &pixels, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return pixels
    }

    /// Mean |a − b| over RGB, normalized to 0…1. `nil` on a size mismatch.
    private static func meanAbsoluteDifference(_ a: CGImage, _ b: CGImage) -> Double? {
        guard a.width == b.width, a.height == b.height,
              let pa = rgba(a), let pb = rgba(b) else { return nil }
        var total = 0
        var i = 0
        while i < pa.count {
            total += abs(Int(pa[i]) - Int(pb[i]))
                + abs(Int(pa[i + 1]) - Int(pb[i + 1]))
                + abs(Int(pa[i + 2]) - Int(pb[i + 2]))
            i += 4
        }
        return Double(total) / Double(pa.count / 4 * 3) / 255
    }

    // MARK: - Paged rows

    /// Several cells appearing in one frame each call `loadNextPage`. That
    /// must fetch and append the next page exactly once, never duplicate a
    /// row (duplicate `ForEach` ids stop the grid loading), and still reach
    /// the end.
    @Test @MainActor func pagedRowsLoadEachPageOnceUnderBurstRequests() async {
        let total = 10
        let loader = PagedCardRows(pageSize: 4) { offset, limit in
            try? await Task.sleep(for: .milliseconds(20))
            return (offset..<min(offset + limit, total)).map {
                CardRow(uuid: "card-\($0)", title: "Card \($0)", frontImageID: nil, hasStereoDetections: true)
            }
        }
        await loader.reload()
        #expect(loader.rows.count == 4)

        for _ in 0..<5 { loader.loadNextPage() }
        await Self.settle(loader)
        #expect(loader.rows.count == 8, "burst of requests must add one page")
        #expect(Set(loader.rows.map(\.uuid)).count == loader.rows.count, "no duplicate rows")
        #expect(!loader.reachedEnd)

        loader.loadNextPage()
        await Self.settle(loader)
        #expect(loader.rows.count == total)
        #expect(loader.reachedEnd)
        #expect(loader.rows.map(\.uuid) == (0..<total).map { "card-\($0)" })

        loader.loadNextPage()
        await Self.settle(loader)
        #expect(loader.rows.count == total, "no fetch past the end")
    }

    @MainActor
    private static func settle(_ loader: PagedCardRows) async {
        for _ in 0..<200 where loader.isLoadingPage {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - Pure geometry and formatting

    @Test func cropRectCentersScalesAndClampsDetections() throws {
        // Detections are centre + size in a 760-wide space; the source is 2560 wide.
        let scale = 2560.0 / 760.0
        let detection = ImageDetection(x: 218, y: 180, width: 314, height: 320)
        let rect = try #require(StereoPairRenderer.cropRect(
            for: detection, scaleX: scale, scaleY: scale, in: CGSize(width: 2560, height: 1335)
        ))
        #expect(abs(rect.minX - (218 - 157) * scale) < 1e-9)
        #expect(abs(rect.width - 314 * scale) < 1e-9)
        #expect(abs(rect.height - 320 * scale) < 1e-9)

        // A box hanging off the left edge is clamped to the image.
        let edge = StereoPairRenderer.cropRect(
            for: ImageDetection(x: 10, y: 100, width: 100, height: 100),
            scaleX: 1, scaleY: 1, in: CGSize(width: 760, height: 400)
        )
        #expect(edge == CGRect(x: 0, y: 50, width: 60, height: 100))

        // Entirely outside → nil, so the caller can report a crop failure.
        #expect(StereoPairRenderer.cropRect(
            for: ImageDetection(x: 900, y: 100, width: 50, height: 50),
            scaleX: 1, scaleY: 1, in: CGSize(width: 760, height: 400)
        ) == nil)
    }

    @Test func matchDimensionsCropsToTheSmallerEye() throws {
        let left = try #require(Self.makeTestImage(width: 300, height: 200))
        let right = try #require(Self.makeTestImage(width: 280, height: 210))

        let (l, r) = StereoPairRenderer.matchDimensions(left: left, right: right)
        #expect(l.width == 280 && l.height == 200)
        #expect(r.width == 280 && r.height == 200)

        let (sameL, sameR) = StereoPairRenderer.matchDimensions(left: left, right: left)
        #expect(sameL === left && sameR === left, "equal sizes pass through untouched")
    }

    @Test @MainActor func safeShareFilenameStripsPunctuationAndBounds() {
        #expect(CardPagerView.safeShareFilename(from: "Brooklyn Bridge, N.Y. \"East River\"") == "Brooklyn Bridge N Y East River")
        #expect(CardPagerView.safeShareFilename(from: "   ") == "Spatial Photo")
        #expect(CardPagerView.safeShareFilename(from: String(repeating: "a", count: 200)).count == 80)
        #expect(!CardPagerView.safeShareFilename(from: "Trailing period.").hasSuffix("."))
    }

    // MARK: - Catalog queries

    @Test func yearCountsCoverEveryDatedCardInAscendingOrder() async throws {
        let container = try Self.makeBundledCatalogContainer()
        let service = CatalogQueryService(modelContainer: container)

        let groups = await service.yearCounts()

        #expect(groups.count > 50)
        #expect(groups.map(\.year) == groups.map(\.year).sorted())
        #expect(groups.allSatisfy { $0.count > 0 })
        let dated = await service.cardRows(
            matching: #Predicate { $0.yearStart != nil },
            sortBy: [SortDescriptor(\.uuid)], offset: 0, limit: 100_000
        )
        #expect(groups.map(\.count).reduce(0, +) == dated.count)
    }

    @Test @MainActor func mainContextCardsMatchingPreservesOrder() async throws {
        let container = try Self.makeBundledCatalogContainer()
        let service = CatalogQueryService(modelContainer: container)
        let page = await service.cardRows(matching: nil, sortBy: CardRow.defaultSort, offset: 0, limit: 5)
        let requested = Array(page.map(\.uuid).reversed())

        let cards = container.mainContext.cards(matching: requested + ["missing"])

        #expect(cards.map(\.uuid) == requested)
    }

    // MARK: - Stereo residual

    /// A synthetic pair: textured left eye, right eye = left shifted 6 px,
    /// plus a bright square planted in the left eye only. Block matching must
    /// recover the shift, and the residual must light up the square and
    /// almost nothing else.
    @Test func stereoResidualRecoversShiftAndFlagsOneEyeDefect() throws {
        let width = 320, height = 240, shift = 6
        var seed: UInt32 = 12345
        func noise() -> UInt8 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return UInt8(truncatingIfNeeded: seed >> 24)
        }
        // Noise blended with a gradient so every block is unique.
        var base = [UInt8](repeating: 0, count: (width + shift) * height)
        for i in 0..<base.count {
            base[i] = UInt8(clamping: Int(noise()) / 2 + (i % (width + shift)) * 100 / (width + shift) + 40)
        }
        func image(offset: Int, square: Bool) -> CGImage? {
            var rgba = [UInt8](repeating: 255, count: width * height * 4)
            for y in 0..<height {
                for x in 0..<width {
                    var v = base[y * (width + shift) + x + offset]
                    if square, x >= 100, x < 140, y >= 80, y < 120 { v = 250 }
                    let b = (y * width + x) * 4
                    rgba[b] = v; rgba[b + 1] = v; rgba[b + 2] = v
                }
            }
            return Vec.rgbaImage(rgba, width: width, height: height)
        }
        let left = try #require(image(offset: 0, square: true))
        // right[x] = left[x + 6], so left[x] = right[x − 6]: disparity d = −6 under left[x] ≈ right[x + d].
        let right = try #require(image(offset: shift, square: false))
        let expectedDisparity = -shift

        let result = try #require(StereoResidual().analyze(left: left, right: right))
        #expect(result.width == width, "small inputs are analyzed at native size")
        #expect(result.globalShift == expectedDisparity)

        var valid = 0, correct = 0
        for i in 0..<result.disparityLeft.count where result.validLeft[i] > 0 {
            valid += 1
            if abs(result.disparityLeft[i] - Float(expectedDisparity)) <= 1 { correct += 1 }
        }
        #expect(Double(valid) / Double(width * height) > 0.6, "most pixels should pass the left-right check")
        #expect(Double(correct) / Double(max(1, valid)) > 0.95, "valid disparities should equal the planted shift")

        var inside = 0.0, insideCount = 0, outside = 0.0, outsideCount = 0
        for y in 0..<height {
            for x in 0..<width {
                let r = Double(result.residualLeft[y * width + x])
                if x >= 104, x < 136, y >= 84, y < 116 { inside += r; insideCount += 1 }
                else if x < 90 || x > 150 || y < 70 || y > 130 { outside += r; outsideCount += 1 }
            }
        }
        #expect(inside / Double(insideCount) > 0.15, "planted square should show in the residual")
        #expect(outside / Double(outsideCount) < 0.03, "matched texture should not")
    }

    @Test func parseYearReadsLeadingFourDigits() {
        #expect(StereoCard.parseYear(from: "1871-08") == 1871)
        #expect(StereoCard.parseYear(from: "1850") == 1850)
        #expect(StereoCard.parseYear(from: "ca. 1900") == nil)
        #expect(StereoCard.parseYear(from: "18") == nil)
        #expect(StereoCard.parseYear(from: nil) == nil)
    }

    /// A synthetic noisy gradient — enough structure that a restoration
    /// producing a degenerate (blank/uniform) output is visibly wrong.
    private static func makeTestImage(width: Int, height: Int) -> CGImage? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                pixels[i] = UInt8((x * 255) / max(1, width - 1))
                pixels[i + 1] = UInt8((y * 255) / max(1, height - 1))
                pixels[i + 2] = UInt8(((x ^ y) * 37) % 256)
                pixels[i + 3] = 255
            }
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    // MARK: - Image pipeline

    @Test func diskCacheOnlyAcceptsImageBytes() throws {
        let image = try #require(Self.makeTestImage(width: 8, height: 8))
        let jpeg = try Self.encoded(image, as: .jpeg)
        let png = try Self.encoded(image, as: .png)
        #expect(ImageSignature.matches(jpeg))
        #expect(ImageSignature.matches(png))
        // What a misbehaving image server hands back with a 200.
        #expect(!ImageSignature.matches(Data("<html><body>Not Found</body></html>".utf8)))
        #expect(!ImageSignature.matches(Data("404 Not Found\n".utf8)))
        #expect(!ImageSignature.matches(Data()))
    }

    @Test func loaderRetriesOnlyUnansweredOrTransientFailures() {
        #expect(RetryingDataLoader.isRetryable(URLError(.timedOut)))
        #expect(RetryingDataLoader.isRetryable(URLError(.networkConnectionLost)))
        #expect(RetryingDataLoader.isRetryable(DataLoader.Error.statusCodeUnacceptable(503)))
        #expect(RetryingDataLoader.isRetryable(DataLoader.Error.statusCodeUnacceptable(429)))
        #expect(!RetryingDataLoader.isRetryable(URLError(.cancelled)))
        #expect(!RetryingDataLoader.isRetryable(DataLoader.Error.statusCodeUnacceptable(404)))
        #expect(!RetryingDataLoader.isRetryable(CancellationError()))
    }

    private static func encoded(_ image: CGImage, as type: UTType) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(
            data as CFMutableData, type.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private static func isUniform(_ image: CGImage) -> Bool {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: &pixels, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let first = pixels[0]
        return pixels.allSatisfy { $0 == first }
    }
}
