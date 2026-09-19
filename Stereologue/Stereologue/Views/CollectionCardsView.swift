//
//  CollectionCardsView.swift
//  Stereologue
//
//  Grid of cards for a given collection.
//

import SwiftUI
import SwiftData

struct CollectionCardsView: View {
    /// Collections are unique by name, and the card predicate matches on it,
    /// so the name is all this view needs. That lets the Library's daily
    /// picks open a collection without resolving the `@Model` first.
    let collectionName: String

    init(collectionName: String) {
        self.collectionName = collectionName
    }

    init(collection: Collection) {
        self.collectionName = collection.name
    }

    var body: some View {
        PagedCardGridView(
            predicate: predicate,
            emptyTitle: "No Cards",
            emptySystemImage: "building.columns",
            emptyDescription: "No cards in this collection."
        )
        .navigationTitle(collectionName)
    }

    private var predicate: Predicate<StereoCard> {
        let name = collectionName
        return #Predicate<StereoCard> { $0.collection?.name == name }
    }
}

#if DEBUG
#Preview(traits: .fixedLayout(width: 900, height: 700)) {
    NavigationStack {
        CollectionCardsView(collection: PreviewSampleData.sampleCollection)
    }
    .previewEnvironment()
}
#endif
