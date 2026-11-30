//
//  PlacesListView.swift
//  Stereologue
//
//  Browse places as boxes of cards filed upright, grouped by size.
//

import SwiftUI
import SwiftData

struct PlacesListView: View {
    @Query(sort: \Place.name) private var places: [Place]

    var body: some View {
        BrowseFiledBoxGrid(
            entities: places,
            id: \.name,
            title: { $0.name },
            count: \.cardCount,
            predicate: { place in
                let name = place.name
                return #Predicate { card in
                    card.frontImageID != nil && card.places.contains { $0.name == name }
                }
            }
        )
        .navigationTitle("Places")
    }
}

#if DEBUG
#Preview(traits: .fixedLayout(width: 900, height: 700)) {
    NavigationStack {
        PlacesListView()
    }
    .previewEnvironment()
}
#endif
