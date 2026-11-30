//
//  StereologueUITests.swift
//  StereologueUITests
//
//  Created by Adam Schuster on 7/7/25.
//

import XCTest

private extension XCUIElement {
    /// Presses the element the way each platform's users do. On macOS that is a
    /// mouse click: `tap()` goes through a touch-style path the app ignores —
    /// each one took about five seconds to synthesize and did nothing.
    func select() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }
}

final class StereologueUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    func testExample() throws {
        // UI tests must launch the application that they test.
        let app = XCUIApplication()
        app.launch()

        // Use XCTAssert and related functions to verify your tests produce the correct results.
    }

    /// Creates an album from a card's "Add to Album" menu, checks the card
    /// shows up in the album, removes it there, and deletes the album.
    @MainActor
    func testAlbumAddRemoveDelete() throws {
        let app = XCUIApplication()
        app.launch()
        // Menus, their items, and toolbar menus are Buttons on iOS but
        // MenuButtons and MenuItems on macOS, so these are found by name alone.
        func control(_ name: String) -> XCUIElement {
            app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@ OR title == %@ OR value == %@", name, name, name)
            ).firstMatch
        }
        #if os(macOS)
        // A click on an inactive macOS app only activates it, so the first tap
        // below would be swallowed and the card never opened.
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "app never became active")
        #endif
        let albumName = "UITest Album \(Int(Date().timeIntervalSince1970))"

        // Open the first card in the Library.
        let firstCard = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'A fellow feeling'")
        ).firstMatch
        XCTAssertTrue(firstCard.waitForExistence(timeout: 30), app.debugDescription)
        firstCard.select()

        // Favorite it, confirm the heart reflects the persisted state, then
        // unfavorite it again. (The toggle returns the saved state; a
        // regression here would show as a stale or crashed heart.)
        let favorite = app.buttons["Favorite"]
        XCTAssertTrue(favorite.waitForExistence(timeout: 40), app.debugDescription)
        favorite.select()
        let unfavorite = app.buttons["Unfavorite"]
        XCTAssertTrue(unfavorite.waitForExistence(timeout: 5), app.debugDescription)
        unfavorite.select()
        XCTAssertTrue(favorite.waitForExistence(timeout: 5), app.debugDescription)

        // Add it to a brand-new album.
        let addToAlbum = control("Add to Album")
        XCTAssertTrue(addToAlbum.waitForExistence(timeout: 10), app.debugDescription)
        addToAlbum.select()
        let newAlbum = control("New Album…")
        XCTAssertTrue(newAlbum.waitForExistence(timeout: 5), app.debugDescription)
        newAlbum.select()
        let nameField = app.textFields["Album name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5), app.debugDescription)
        nameField.select()
        nameField.typeText(albumName)
        app.buttons["Create"].select()

        // The menu now shows the album checked.
        addToAlbum.select()
        #if os(macOS)
        // The menu item, not the album's row in the sidebar behind it.
        let membership = app.menuItems.matching(
            NSPredicate(format: "title == %@", albumName)
        ).firstMatch
        #else
        let membership = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", albumName)
        ).firstMatch
        #endif
        XCTAssertTrue(membership.waitForExistence(timeout: 5), app.debugDescription)
        // macOS doesn't expose a menu item's checkmark to accessibility; there,
        // the card showing up in the album below is the membership check.
        #if !os(macOS)
        XCTAssertTrue(membership.isSelected, "album should be checked in the menu")
        #endif
        // Dismiss the menu. (Tapping the application element isn't valid on
        // macOS, where it fails with an invalid scene ID.)
        app.typeKey(.escape, modifierFlags: [])

        // Open the album from the sidebar. (On macOS it is already showing;
        // the toggle would hide it.)
        #if !os(macOS)
        let sidebarToggle = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'sidebar'")
        ).firstMatch
        XCTAssertTrue(sidebarToggle.waitForExistence(timeout: 5), app.debugDescription)
        sidebarToggle.select()
        #endif
        let albumTab = control(albumName)
        XCTAssertTrue(albumTab.waitForExistence(timeout: 5), app.debugDescription)
        albumTab.select()

        // The card is there; remove it from the album via the context menu.
        let albumCard = app.buttons.matching(
            NSPredicate(format: "label CONTAINS 'A fellow feeling'")
        ).firstMatch
        XCTAssertTrue(albumCard.waitForExistence(timeout: 10), app.debugDescription)
        #if os(macOS)
        albumCard.rightClick()
        #else
        albumCard.press(forDuration: 1.0)
        #endif
        let remove = control("Remove from Album")
        XCTAssertTrue(remove.waitForExistence(timeout: 5), app.debugDescription)
        remove.select()
        XCTAssertTrue(app.staticTexts["Empty Album"].waitForExistence(timeout: 10), app.debugDescription)

        // Delete the album.
        control("Album Options").select()
        let deleteItem = control("Delete Album")
        XCTAssertTrue(deleteItem.waitForExistence(timeout: 5), app.debugDescription)
        deleteItem.select()
        let confirm = control("Delete Album")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.select()

        // Selection falls back to the Library tab and the album's tab is gone.
        #if os(macOS)
        // A sidebar row; the selected state lives on the row, not its text.
        let libraryTab = app.outlineRows.containing(
            NSPredicate(format: "value == %@", "Library")
        ).firstMatch
        #else
        let libraryTab = app.buttons["Library"].firstMatch
        #endif
        XCTAssertTrue(libraryTab.waitForExistence(timeout: 10), app.debugDescription)
        let selected = NSPredicate(format: "isSelected == true")
        let libraryIsSelected = expectation(for: selected, evaluatedWith: libraryTab)
        wait(for: [libraryIsSelected], timeout: 10)
        XCTAssertFalse(albumTab.exists, app.debugDescription)
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
