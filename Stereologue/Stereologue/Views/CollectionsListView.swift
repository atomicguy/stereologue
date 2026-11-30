//
//  CollectionsListView.swift
//  Stereologue
//
//  Browse collections as boxes of cards filed upright, grouped by size.
//

import SwiftUI
import SwiftData

struct CollectionsListView: View {
    @Query(sort: \Collection.name) private var collections: [Collection]

    var body: some View {
        BrowseFiledBoxGrid(
            entities: collections,
            id: \.name,
            title: { $0.name },
            count: \.cardCount,
            predicate: { collection in
                let name = collection.name
                return #Predicate { $0.collection?.name == name && $0.frontImageID != nil }
            }
        )
        .navigationTitle("Collections")
    }
}

#if DEBUG
#Preview(traits: .fixedLayout(width: 900, height: 700)) {
    NavigationStack {
        CollectionsListView()
    }
    .previewEnvironment()
}
#endif
