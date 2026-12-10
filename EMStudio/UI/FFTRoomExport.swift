//
//  FFTRoomExport.swift
//  Role: the words and states of the FFT room's three exports ("Transform PNG…", "Radial profile CSV…", "Spots CSV…"), as pure
//        data: why each is off, or what it saves. The toolbar's Export and the File menu draw them (`RoomExportItems`); the
//        inspector has no Export section (#1330). The panels are `ExportPanels`', the values `FFTExportSnapshot`'s.
//

import ShellInspector
import SwiftUI
import TEMSession

/// The Export menu's words and states, as pure data: the view draws exactly these (pinned by FFTExportMenuTests).
nonisolated enum FFTExportMenu {
    enum Item: CaseIterable, Sendable {
        case transform, profile, spots

        var title: String {
            switch self {
            case .transform: "Transform PNG…"
            case .profile: "Radial profile CSV…"
            case .spots: "Spots CSV…"
            }
        }

        /// The panel this item opens: the same call as the File menu item of the same name. Held by FFTExportMenuTests.
        @MainActor var panel: @MainActor (AppState) -> Void {
            switch self {
            case .transform: ExportPanels.exportTransform
            case .profile: ExportPanels.exportRadialProfile
            case .spots: ExportPanels.exportSpots
            }
        }

        /// What the button saves, its help when it is on.
        var saves: String {
            switch self {
            case .transform: "Save the transform as a PNG: one pixel per bin, or as shown, with a reciprocal scale bar"
            case .profile: "Save the radial profile as a CSV: |q|, the mean |F|² and the pixel count of each bin"
            case .spots: "Save the measured spots as a CSV: d, |q|, qx, qy and whether each is in the mask"
            }
        }

        var identifier: String {
            switch self {
            case .transform: "fft.export.transform"
            case .profile: "fft.export.profile"
            case .spots: "fft.export.spots"
            }
        }
    }

    /// One button: its title, whether it can be pressed and, when it cannot, the reason (the button's help).
    struct Entry: Equatable, Sendable {
        let item: Item
        let title: String
        let isEnabled: Bool
        let reason: String?

        /// The button's help: why it is off, else what it saves.
        var help: String { reason ?? item.saves }
    }

    /// Why an item is off, by cause (nil when it is on).
    static func reason(_ item: Item, enabled: Bool, hasSpectrum: Bool) -> String? {
        guard !enabled else { return nil }
        guard hasSpectrum else { return "no transform yet" }
        switch item {
        case .transform: return "the transform is updating"
        case .profile: return "no radial profile for this transform"
        case .spots: return "measure a spot first"
        }
    }

    /// The three items in order for what the room has: `ExportSnapshot.fftAvailability` decides `enabled`, the owner's
    /// `isSpectrumCurrent` picks the cause.
    static func entries(_ availability: FFTExportAvailability, hasSpectrum: Bool) -> [Entry] {
        Item.allCases.map { item in
            let enabled: Bool
            switch item {
            case .transform: enabled = availability.transform
            case .profile: enabled = availability.profile
            case .spots: enabled = availability.spots
            }
            let reason = reason(item, enabled: enabled, hasSpectrum: hasSpectrum)
            return Entry(item: item, title: item.title, isEnabled: enabled, reason: reason)
        }
    }

    /// What the three buttons save, in one sentence (the section's spoken hint).
    static let help = "Save the transform as a PNG (one pixel per bin, with a reciprocal scale bar; the panel says when its shape differs from the room's), the radial profile as a CSV (|q|, the mean |F|² and the pixel count of each bin) or the measured spots as a CSV (d, |q|, qx, qy and whether each is in the mask)"
}

