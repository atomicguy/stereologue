//
//  DailyPicksView.swift
//  Stereologue
//
//  The Library's rotating header: a hand of cards and a few sets to open,
//  reseeded at local midnight, above the stable A-to-Z grid.
//

import SwiftUI
import Nuke

// MARK: - Loader

/// Owns the day's picks so they survive the header leaving and re-entering
/// the view tree (a search hides it), and only refetches when the seed
/// changes: a new day, or a tap on Shuffle.
@Observable @MainActor
final class DailyPicksLoader {
    private(set) var picks: DailyPicks?
    private(set) var day = DailySeed.day()
    private(set) var shuffleCount = 0
    private var loadedSeed: UInt64?

    var seed: UInt64 { DailySeed.seed(day: day, shuffle: shuffleCount) }

    func shuffle() {
        shuffleCount += 1
    }

    /// Call when the scene becomes active: an app left open overnight should
    /// wake up to a new hand.
    func refreshDay() {
        let today = DailySeed.day()
        guard today != day else { return }
        day = today
        shuffleCount = 0
    }

    func loadIfNeeded(using service: CatalogQueryService?) async {
        let seed = seed
        guard loadedSeed != seed, let service else { return }
        loadedSeed = seed
        let picks = await service.dailyPicks(seed: seed)
        // A shuffle may have landed while this draw was in flight.
        guard loadedSeed == seed else { return }
        self.picks = picks
    }
}

// MARK: - Header

struct DailyPicksView: View {
    let loader: DailyPicksLoader

    @Environment(\.catalogQueryService) private var queryService
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let picks = loader.picks {
                if !picks.isEmpty {
                    content(picks)
                }
            } else {
                // Hold the space so the grid doesn't jump up under the
                // user's finger when the picks land.
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
            }
        }
        .task(id: loader.seed) {
            await loader.loadIfNeeded(using: queryService)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                loader.refreshDay()
            }
        }
    }

    private func content(_ picks: DailyPicks) -> some View {
        VStack(alignment: .leading, spacing: 24) {
            if !picks.cards.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    SectionHeader(
                        eyebrow: Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)),
                        title: "\(Self.spelled(picks.cards.count)) from the box"
                    ) {
                        Text("Changes at midnight")
                            .foregroundStyle(.secondary)
                        Button("Shuffle", systemImage: "shuffle") {
                            loader.shuffle()
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                    .padding(.horizontal)
                    DailyHand(rows: picks.cards)
                }
            }
            if !picks.sets.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SectionHeader(title: "\(Self.spelled(picks.sets.count)) sets to open") {
                        Text("Also daily")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(picks.sets) { set in
                                NavigationLink(value: set) {
                                    SetBoxView(set: set)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 4)
                    }
                }
            }
            SectionHeader(title: "All cards") {
                Text("A to Z")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
        }
        .padding(.top, 4)
    }

    private static func spelled(_ count: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .spellOut
        let words = formatter.string(from: NSNumber(value: count)) ?? "\(count)"
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// A section title with an optional eyebrow and trailing accessory, matching
/// the weight of the navigation title one step down.
private struct SectionHeader<Trailing: View>: View {
    var eyebrow: String? = nil
    let title: String
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                if let eyebrow {
                    Text(eyebrow)
                        .font(.caption)
                        .fontDesign(.default)
                        .textCase(.uppercase)
                        .kerning(1)
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.title3.weight(.semibold))
            }
            Spacer(minLength: 12)
            HStack(spacing: 10) {
                trailing
            }
            .font(.caption)
        }
    }
}

// MARK: - The hand

/// The day's cards fanned in a row, overlapping and slightly tilted like a
/// handful lifted out of the box. Pointer hover straightens and lifts one.
private struct DailyHand: View {
    let rows: [CardRow]

    @State private var hoveredUUID: String?

    private let overlap: CGFloat = 38

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: -overlap) {
                ForEach(Array(rows.enumerated()), id: \.element.uuid) { index, row in
                    NavigationLink(value: row) {
                        DailyPickCard(
                            row: row,
                            tilt: index.isMultiple(of: 2) ? -2.2 : 1.8,
                            baseline: index.isMultiple(of: 2) ? 6 : -4,
                            lifted: hoveredUUID == row.uuid
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { hovering in
                        hoveredUUID = hovering ? row.uuid : (hoveredUUID == row.uuid ? nil : hoveredUUID)
                    }
                    .zIndex(hoveredUUID == row.uuid ? 1 : 0)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .animation(.snappy(duration: 0.25), value: hoveredUUID)
    }
}

/// One card of the hand: the front image on a cream mount with the title
/// printed along the bottom edge, the way the originals were captioned.
private struct DailyPickCard: View {
    let row: CardRow
    let tilt: Double
    let baseline: CGFloat
    let lifted: Bool

    static let width: CGFloat = 190

    var body: some View {
        VStack(spacing: 3) {
            ReloadableImage(request: CardGridItemView.thumbnailRequest(for: row)) { image in
                image
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } placeholder: { phase in
                Color.placeholderFill
                    .overlay {
                        if case .failed(let reload) = phase {
                            ImageReloadButton(showsLabel: false, action: reload)
                        }
                    }
            }
            .aspectRatio(1.6, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 2))

            Text(row.title)
                .font(.system(size: 9, design: .serif))
                .lineLimit(1)
                .foregroundStyle(MountPalette.ink)
                .padding(.horizontal, 4)
        }
        .padding(5)
        .padding(.bottom, 2)
        .frame(width: Self.width)
        .background(MountPalette.stock, in: RoundedRectangle(cornerRadius: 5))
        .shadow(color: .black.opacity(0.28), radius: 6, y: 3)
        .rotationEffect(.degrees(lifted ? 0 : tilt))
        .scaleEffect(lifted ? 1.06 : 1)
        .offset(y: lifted ? -14 : baseline)
        #if os(iOS) || os(visionOS)
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 5))
        .hoverEffect(.lift)
        #endif
    }
}

// MARK: - Sets to open

/// A collection as a box: a tray with a short stack of its cards and a paper
/// label. The stack fans a little on hover.
private struct SetBoxView: View {
    let set: SetPick

    @State private var isHovered = false

    static let width: CGFloat = 220

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            tray
            label
        }
        .frame(width: Self.width)
        .onHover { isHovered = $0 }
        .animation(.snappy(duration: 0.3), value: isHovered)
        #if os(iOS) || os(visionOS)
        .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 8))
        .hoverEffect(.lift)
        #endif
    }

    private var tray: some View {
        ZStack {
            // Draw the deepest card first so the first preview ends on top.
            ForEach(Array(set.previewImageURLs.prefix(3).enumerated().reversed()), id: \.offset) { depth, url in
                stackedCard(url)
                    .rotationEffect(.degrees(rotation(at: depth)))
                    .offset(offset(at: depth))
            }
        }
        .aspectRatio(1.6, contentMode: .fit)
        .padding(18)
        .background {
            RoundedRectangle(cornerRadius: 6)
                .fill(MountPalette.tray)
                .overlay {
                    // Looking down into the box: the far wall shades the top.
                    LinearGradient(
                        colors: [.black.opacity(0.4), .clear],
                        startPoint: .top, endPoint: .init(x: 0.5, y: 0.45)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(.black.opacity(0.35))
                }
        }
    }

    private func stackedCard(_ url: URL) -> some View {
        ReloadableImage(request: BrowseMosaicItem.thumbnailRequest(for: url)) { image in
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        } placeholder: { _ in
            Color.placeholderFill
        }
        .aspectRatio(1.6, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 2))
        .padding(3)
        .background(MountPalette.stock, in: RoundedRectangle(cornerRadius: 3))
        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
    }

    private func rotation(at depth: Int) -> Double {
        let resting: [Double] = [0, -4, 3.5]
        let fanned: [Double] = [0, -7, 6]
        return (isHovered ? fanned : resting)[depth]
    }

    private func offset(at depth: Int) -> CGSize {
        let resting: [CGSize] = [.zero, CGSize(width: -6, height: -6), CGSize(width: 6, height: -9)]
        let fanned: [CGSize] = [.zero, CGSize(width: -12, height: -10), CGSize(width: 11, height: -13)]
        return (isHovered ? fanned : resting)[depth]
    }

    private var label: some View {
        let (prefix, title) = set.label
        return VStack(alignment: .leading, spacing: 1) {
            if !prefix.isEmpty {
                Text(prefix)
                    .font(.system(size: 9))
                    .fontDesign(.default)
                    .textCase(.uppercase)
                    .kerning(1)
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.headline)
                .lineLimit(2)
            Text("\(set.cardCount) cards")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

/// The physical materials: card stock, its printed caption, and the inside
/// of the box. Deliberately the same in both color schemes.
private enum MountPalette {
    static let stock = Color(red: 0.94, green: 0.91, blue: 0.86)
    static let ink = Color(red: 0.29, green: 0.26, blue: 0.22)
    static let tray = Color(red: 0.25, green: 0.29, blue: 0.27)
}

#if DEBUG
#Preview(traits: .fixedLayout(width: 900, height: 600)) {
    NavigationStack {
        ScrollView {
            DailyPicksView(loader: DailyPicksLoader())
        }
    }
    .fontDesign(.serif)
    .previewEnvironment()
}
#endif
