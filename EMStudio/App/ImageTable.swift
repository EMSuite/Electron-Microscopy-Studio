//
//  ImageTable.swift
//  Role: the Image room's results under the image (#864): the selected line's profile chart, the found objects, the atom columns
//        (#1443) and an image series' drift (#1382), as tabs of the
//        shell's bottom area beside Output, as the Diffraction and Maps rooms' tables are (control placement §1: results sit beside
//        the data, never in an inspector section). The window selects each tab on its own the first time it has something to show
//        (`ImageRoomTools.offer`). The panes are `ImageTablePane` (UI/ImageRoomTables.swift).
//

import Foundation
import ShellLayout
import TEMSession

/// One of the Image room's results under the image: a tab of the bottom area, chosen in the area's header as Output is.
nonisolated enum ImageTable: String, CaseIterable, Sendable {
    case profile, objects, columns, drift

    /// The tab's name in the area's header, and its VoiceOver label.
    var title: String {
        switch self {
        case .profile: "Profile"
        case .objects: "Objects"
        case .columns: "Atom Columns"
        case .drift: "Drift"
        }
    }

    /// The tab's symbol: the Profile tool's, a dashed ring as the objects' outlines, the step's own.
    var systemImage: String {
        switch self {
        case .profile: "chart.xyaxis.line"
        case .objects: "circle.dashed"
        case .columns: ImagingStep.columns.systemImage
        case .drift: "point.topleft.down.to.point.bottomright.curvepath"
        }
    }

    /// The tabs of the image shown: Drift for a series and a sum of one.
    @MainActor static func shown(for item: OpenItem) -> [ImageTable] {
        allCases.filter { $0 != .drift || item.series != nil || item.made?.sum != nil }
    }

    /// The table's tab in the shell's bottom area: "image.profile", "image.objects", "image.columns".
    var paneID: ProcessPaneID { ProcessPaneID("image.\(rawValue)") }
}
