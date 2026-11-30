//
//  CardMaterials.swift
//  Stereologue
//
//  The physical materials the card views are drawn from: card stock, its
//  printed caption, and the inside of a storage box.
//

import SwiftUI

/// Colors taken from the objects themselves rather than from the system
/// palette, and deliberately the same in light and dark mode — a card's mount
/// is cream in both. Chrome around them still uses system colors, so the
/// surrounding app follows the appearance normally.
nonisolated enum CardMaterials {
    /// Album-stock cream: the mount a stereoview is pasted to.
    static let stock = Color(red: 0.94, green: 0.91, blue: 0.86)
    /// The ink the caption was printed in, for text on `stock`.
    static let ink = Color(red: 0.29, green: 0.26, blue: 0.22)
    /// The inside of the box the cards are filed in.
    static let tray = Color(red: 0.25, green: 0.29, blue: 0.27)
    /// Card stock waiting in the box, before its scan has arrived.
    ///
    /// A card's real mount colour is only known once its image loads, so the
    /// waiting state cannot show it. Falling back to `stock` filled the grid
    /// with near-white rectangles, which glares on a dark ground; this sits
    /// between the tray and the stock instead, so the stack still reads as
    /// separate cards without lighting up the screen.
    static let unlitStock = Color(red: 0.45, green: 0.42, blue: 0.37)
}
