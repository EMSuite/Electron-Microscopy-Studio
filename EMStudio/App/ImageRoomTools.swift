//
//  ImageRoomTools.swift
//  Role: the Image room's measuring tool — Pan, Distance, Angle or Profile — one per window, not per
//        file: a mode of the room, as a drawing app's tool is. The marks themselves are the file's
//        (`ImageMeasurements`, TEMSession). Composed by `AppState`; chosen in the strip beside the picture (#1346) and the Image menu.
//

import Foundation
import Observation
import ImagoCore
import ShellLayout
import TEMCore
import TEMSession

@Observable
final class ImageRoomTools {
    nonisolated enum Tool: String, CaseIterable, Identifiable {
        case pan, distance, angle, profile

        var id: String { rawValue }

        var title: String {
            switch self {
            case .pan: "Pan"
            case .distance: "Distance"
            case .angle: "Angle"
            case .profile: "Profile"
            }
        }

        var systemImage: String {
            switch self {
            case .pan: "hand.raised"
            case .distance: "ruler"
            case .angle: "angle"
            case .profile: "chart.xyaxis.line"
            }
        }

        /// The kind of mark the tool draws; nil for Pan.
        var markKind: ImageMark.Kind? {
            switch self {
            case .pan: nil
            case .distance: .distance
            case .angle: .angle
            case .profile: .profile
            }
        }

        /// The Image menu's ⌃⌘ digit (⌘1–5 are the rooms, ⌥⌘I the inspector).
        var shortcutDigit: Character {
            switch self {
            case .pan: "1"
            case .distance: "2"
            case .angle: "3"
            case .profile: "4"
            }
        }
    }

    var tool: Tool = .pan
    /// Set Scale… while it is open (#1317): the known length as typed so far and its unit. Nil when the panel is closed.
    var scaleEntry: ScaleEntry?

    typealias ScaleEntry = TEMSession.ScaleEntry

    /// Where the last unit Set Scale applied is kept, so the next Set Scale on an image without a calibration starts in it.
    static let scaleUnitKey = ScaleEntry.unitKey

    /// Opens Set Scale: the panel shows and the Distance tool is on, so the next drag draws the line. The unit starts as the
    /// image's own when it is one Set Scale offers, else the last one applied, else nm. A distance already drawn is selected, so
    /// the line the panel uses is the one marked on the picture.
    func beginSettingScale(imageUnit: String?, measurements: ImageMeasurements? = nil, defaults: UserDefaults = .standard) {
        scaleEntry = ScaleEntry(imageUnit: imageUnit, defaults: defaults)
        tool = .distance
        if let measurements, measurements.mark(measurements.selection)?.kind != .distance,
           let line = measurements.marks.last(where: { $0.kind == .distance }) {
            measurements.selection = line.id
        }
    }

    /// The rectangle being drawn for the Edit section's Crop.
    let crop = CropDraft()
    /// Why the last edit asked for in this window was not made, with what stood in its way then (`AppState.editRefusal(on:)`).
    struct EditRefusal {
        let itemID: OpenItem.ID, sentence: String, obstacles: OpenItem.EditObstacles, isMaking: Bool, hasCrop: Bool
    }

    var editRefusal: EditRefusal?
    /// Edits asked for and not made yet, a copy that is still opening included.
    var editsRunning = 0
    /// The images a sum or a copy is being made of: another waits until that one is there.
    var makingFrom: Set<OpenItem.ID> = []

    /// The status line's cursor readout over the picture (`ImageReadout`); nil when the pointer is elsewhere.
    var readout: String?
    /// The FFT room's readout over the power spectrum (`FFTSpectrumReadout`): the frequency under the pointer; nil when it is elsewhere.
    var spectrumReadout: String?
    /// The tabs under the image this window has selected on its own (`offer`), each once.
    private(set) var offeredTables: Set<ImageTable> = []

    /// Selects `table`'s tab in the bottom area the first time the window is asked to; a shut area stays shut and its toggle gets a dot, as
    /// in the Diffraction room (`DiffractionRoomState.offer`). Asked again, it leaves the area as the person left it.
    func offer(_ table: ImageTable?, in panels: PanelNavigation) {
        guard let table, !offeredTables.contains(table) else { return }
        offeredTables.insert(table)
        panels.offerProcessPane(table.paneID)
    }
}

extension AppState {
    /// Whether a press on the Image room's picture belongs to the Atom Columns step, whose own tools then stand beside it (#1443). Not while Set
    /// Scale waits for its line, which the Distance tool draws in any step.
    var columnsTakePresses: Bool { navigation.workspaceArea == .image && imageRoomStep == .columns && imageRoomTools.scaleEntry == nil }

    /// The measuring tool the picture answers to: the one in hand, and Pan where the presses are another step's.
    var measuringTool: ImageRoomTools.Tool { columnsTakePresses ? .pan : imageRoomTools.tool }
}
