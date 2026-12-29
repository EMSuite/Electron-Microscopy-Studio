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

    /// What Set Scale's panel holds before Apply. The length is the text as typed, read on every change, so Apply follows the
    /// typing without Return (#1322).
    struct ScaleEntry: Equatable {
        var text: String
        var unit: String

        /// The typed length, or nil while the text is not a number: a comma is read in the reader's locale, a point as written.
        func length(locale: Locale = .autoupdatingCurrent) -> Double? {
            let typed = text.trimmingCharacters(in: .whitespaces)
            guard !typed.isEmpty else { return nil }
            if typed.contains(","), let value = try? FloatingPointFormatStyle<Double>.number.locale(locale).parseStrategy.parse(typed) {
                return value
            }
            return Double(typed)
        }
    }

    /// Where the last unit Set Scale applied is kept, so the next Set Scale on an image without a calibration starts in it.
    static let scaleUnitKey = "image.scale.unit"

    /// Opens Set Scale: the panel shows and the Distance tool is on, so the next drag draws the line. The unit starts as the
    /// image's own when it is one Set Scale offers, else the last one applied, else nm. A distance already drawn is selected, so
    /// the line the panel uses is the one marked on the picture.
    func beginSettingScale(imageUnit: String?, measurements: ImageMeasurements? = nil, defaults: UserDefaults = .standard) {
        let known: [Double: String] = [1e-3: "pm", 1: "nm", 1e3: "µm", 1e6: "mm"]
        let last = defaults.string(forKey: Self.scaleUnitKey).flatMap { HandScale.units.contains($0) ? $0 : nil }
        let unit = imageUnit.flatMap { LengthUnit.nanometres(per: $0) }.flatMap { known[$0] } ?? last ?? "nm"
        scaleEntry = ScaleEntry(text: "", unit: unit)
        tool = .distance
        if let measurements, measurements.mark(measurements.selection)?.kind != .distance,
           let line = measurements.marks.last(where: { $0.kind == .distance }) {
            measurements.selection = line.id
        }
    }

    /// The rectangle being drawn for the Edit section's Crop.
    let crop = CropDraft()
    /// Why the last edit asked for in this window was not made, with what stood in its way then.
    private var editRefusal: (itemID: OpenItem.ID, sentence: String, obstacles: OpenItem.EditObstacles, isMaking: Bool, hasCrop: Bool)?
    /// Edits asked for and not made yet, a copy that is still opening included.
    var editsRunning = 0
    /// The images a sum or a copy is being made of: another waits until that one is there.
    var makingFrom: Set<OpenItem.ID> = []

    /// Keeps why an edit of `item` was not made; nil after one that was.
    func refuse(_ sentence: String?, on item: OpenItem) {
        editRefusal = sentence.map { (item.id, $0, item.editObstacles, makingFrom.contains(item.id), crop.region != nil) }
    }

    /// Why the last edit asked for on `item` was not made; nil once something it may have been refused for has changed, in any room.
    func refusal(on item: OpenItem) -> String? {
        guard let editRefusal, editRefusal.itemID == item.id, editRefusal.obstacles == item.editObstacles,
              editRefusal.isMaking == makingFrom.contains(item.id), editRefusal.hasCrop == (crop.region != nil) else { return nil }
        return editRefusal.sentence
    }

    /// The status line's cursor readout over the picture (`ImageReadout`); nil when the pointer is elsewhere.
    var readout: String?
    /// The FFT room's readout over the power spectrum (`FFTSpectrumReadout`): the frequency under the pointer; nil when it is elsewhere.
    var spectrumReadout: String?
    /// The tabs under the image this window has selected on its own (`offer`), each once.
    private(set) var offeredTables: Set<ImageTable> = []

    /// Selects `table`'s tab in the bottom area the first time the window is asked to, and opens the area if it was shut, as the
    /// Diffraction room does (`DiffractionRoomState.offer`). Asked again, it leaves the area as the person left it.
    func offer(_ table: ImageTable?, in panels: PanelNavigation) {
        guard let table, !offeredTables.contains(table) else { return }
        offeredTables.insert(table)
        panels.selectProcessPane(table.paneID)
    }
}
