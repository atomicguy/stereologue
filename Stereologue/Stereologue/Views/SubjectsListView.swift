//
//  SubjectsListView.swift
//  Stereologue
//
//  Browse subjects as boxes of cards filed upright, grouped by size.
//

import SwiftUI
import SwiftData

struct SubjectsListView: View {
    @Query(sort: \Subject.name) private var subjects: [Subject]

    var body: some View {
        BrowseFiledBoxGrid(
            entities: subjects,
            id: \.name,
            title: { $0.name },
            count: \.cardCount,
            predicate: { subject in
                let name = subject.name
                return #Predicate { card in
                    card.frontImageID != nil && card.subjects.contains { $0.name == name }
                }
            }
        )
        .navigationTitle("Subjects")
    }
}

#if DEBUG
#Preview(traits: .fixedLayout(width: 900, height: 700)) {
    NavigationStack {
        SubjectsListView()
    }
    .previewEnvironment()
}
#endif
