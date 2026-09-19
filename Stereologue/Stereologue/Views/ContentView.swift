//
//  ContentView.swift
//  Stereologue
//
//  Root view using TabView with sidebarAdaptable style.
//  iPadOS: top tab bar that adapts into a sidebar.
//  macOS: always shows a sidebar.
//  visionOS: ornament + sidebar for TabSection tabs.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(UserDataService.self) private var userDataService

    @State private var selectedTab: AppTab = .library
    @State private var cardListContext = CardListContext()
    @State private var showNewAlbum = false
    @State private var newAlbumName = ""

    var body: some View {
        TabView(selection: $selectedTab) {
            // MARK: - Library
            Tab("Library", systemImage: "photo.on.rectangle.angled", value: AppTab.library) {
                NavigationStack {
                    LibraryView()
                        .cardNavigationDestinations()
                }
            }

            // MARK: - Favorites
            Tab("Favorites", systemImage: "heart.fill", value: AppTab.favorites) {
                NavigationStack {
                    FavoritesView()
                        .cardNavigationDestinations()
                }
            }

            // MARK: - Browse
            Tab("Dates", systemImage: "calendar", value: AppTab.dates) {
                NavigationStack {
                    DatesView()
                        .navigationDestination(for: YearGroup.self) { group in
                            YearCardsView(year: group.year)
                        }
                        .cardNavigationDestinations()
                }
            }

            Tab("Subjects", systemImage: "tag", value: AppTab.subjects) {
                NavigationStack {
                    SubjectsListView()
                        .cardNavigationDestinations()
                }
            }

            Tab("Creators", systemImage: "person.2", value: AppTab.creators) {
                NavigationStack {
                    CreatorsListView()
                        .cardNavigationDestinations()
                }
            }

            Tab("Places", systemImage: "mappin.and.ellipse", value: AppTab.places) {
                NavigationStack {
                    PlacesListView()
                        .cardNavigationDestinations()
                }
            }

            Tab("Collections", systemImage: "building.columns", value: AppTab.collections) {
                NavigationStack {
                    CollectionsListView()
                        .cardNavigationDestinations()
                }
            }

            // MARK: - Albums
            // Album tabs reflect `userDataService.albums`, which is reactively
            // refreshed via a SwiftData `didSave` observer on the user
            // container — so new/renamed/deleted albums update the tab bar
            // without manual refreshes.
            TabSection("Albums") {
                ForEach(userDataService.albums, id: \.id) { album in
                    Tab(album.name, systemImage: "rectangle.stack", value: AppTab.album(album.id)) {
                        NavigationStack {
                            AlbumDetailView(album: album)
                                .cardNavigationDestinations()
                        }
                    }
                }
            }
            .defaultVisibility(.hidden, for: .tabBar)
            .sectionActions {
                Button("New Album", systemImage: "plus") {
                    newAlbumName = ""
                    showNewAlbum = true
                }
            }

        }
        .tabViewStyle(.sidebarAdaptable)
        #if os(iOS)
        .tabBarMinimizeBehavior(.onScrollDown)
        #endif
        .fontDesign(.serif)
        .environment(cardListContext)
        .userDataErrorAlert()
        .alert("New Album", isPresented: $showNewAlbum) {
            TextField("Album name", text: $newAlbumName)
            Button("Create") {
                let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
                let album = userDataService.createAlbum(name: name.isEmpty ? "New Album" : name)
                selectedTab = .album(album.id)
            }
            Button("Cancel", role: .cancel) {}
        }
        // A deleted album's tab disappears; don't leave the selection pointing
        // at it.
        .onChange(of: userDataService.albums.map(\.id)) { _, ids in
            if case .album(let id) = selectedTab, !ids.contains(id) {
                selectedTab = .library
            }
        }
    }
}

// MARK: - Shared Navigation Destinations

extension View {
    /// Registers all navigation destinations needed for browsing the catalog.
    /// Apply once at the NavigationStack root so links work at any depth.
    func cardNavigationDestinations() -> some View {
        self
            .navigationDestination(for: CardRow.self) { row in
                CardPagerView(initialRow: row)
            }
            .navigationDestination(for: Subject.self) { subject in
                SubjectCardsView(subject: subject)
            }
            .navigationDestination(for: Creator.self) { creator in
                CreatorCardsView(creator: creator)
            }
            .navigationDestination(for: Place.self) { place in
                PlaceCardsView(place: place)
            }
            .navigationDestination(for: Collection.self) { collection in
                CollectionCardsView(collection: collection)
            }
            .navigationDestination(for: SetPick.self) { set in
                CollectionCardsView(collectionName: set.name)
            }
    }
}

#if DEBUG
#Preview(traits: .fixedLayout(width: 1100, height: 800)) {
    ContentView()
        .previewEnvironment()
}
#endif
