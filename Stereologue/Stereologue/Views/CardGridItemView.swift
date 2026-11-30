//
//  CardGridItemView.swift
//  Stereologue
//
//  A grid cell showing a stereoview card thumbnail with title overlay.
//

import SwiftUI
import Nuke

struct CardGridItemView: View {
    let row: CardRow

    /// Stereoview cards are roughly 7×3.5 inches, so ~2:1 aspect ratio for the front.
    private let aspectRatio: CGFloat = 1.6

    var body: some View {
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                imageContent
            }
            .overlay(alignment: .bottom) {
                titleOverlay
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            #if os(iOS) || os(visionOS)
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: 12))
            .hoverEffect(.lift)
            #endif
    }

    private var imageContent: some View {
        ReloadableImage(request: CardThumbnail.request(for: row)) { image in
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        } placeholder: { phase in
            Rectangle()
                .fill(.placeholderFill)
                .overlay {
                    // Lifted so the status sits in the image area, clear of
                    // the title bar drawn along the bottom edge.
                    ImageStatusOverlay(phase: phase, nyplURL: StereoCard.nyplItemURL(uuid: row.uuid))
                        .padding(.bottom, 36)
                }
        }
    }

    private var titleOverlay: some View {
        Text(row.title)
            .font(.caption)
            .lineLimit(2)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial)
    }
}

#if DEBUG
#Preview(traits: .sizeThatFitsLayout) {
    CardGridItemView(row: CardRow(PreviewSampleData.sampleCard))
        .frame(width: 240)
        .previewEnvironment()
}
#endif
