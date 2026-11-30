//
//  CardThumbnailView.swift
//  Stereologue
//
//  Displays a thumbnail of a stereoview card's front image using Nuke.
//

import SwiftUI
import Nuke

struct CardThumbnailView: View {
    let row: CardRow

    var body: some View {
        // The standard rendition, so a strip thumbnail is a cache hit for the
        // same card in a grid (and the other way round).
        ReloadableImage(request: CardThumbnail.request(for: row), priority: .low) { image in
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        } placeholder: { phase in
            RoundedRectangle(cornerRadius: 4)
                .fill(.placeholderFill)
                .overlay { ImageStatusOverlay(phase: phase, showsLabel: false) }
        }
        .frame(width: 80, height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

#if DEBUG
#Preview(traits: .sizeThatFitsLayout) {
    CardThumbnailView(row: CardRow(PreviewSampleData.sampleCard))
        .padding()
        .previewEnvironment()
}
#endif
