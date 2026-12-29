//
//  PhasePalette.swift
//  Role: the colours the SEM rooms draw phases in.
//

import DiffractoOrientation

/// The colours phases are drawn in: map, legend and exported picture alike.
///
/// orix names a phase's colour after matplotlib's Tableau list ("tab:blue"). Those names are in the files and `PhaseList` hands them out
/// as orix does, a parity fact that stays as it is. Tableau's red and green, though, are nearly one colour to a red-green colour-blind
/// reader, so what is drawn for a name is the colour of the palette both apps share (Okabe and Ito, 2008). That palette has seven hues, and
/// Tableau's olive and cyan look like its yellow and sky blue; the ninth and tenth phase take a dark brown and an indigo from Tol's
/// qualitative set, which red-, green- and blue-blind readers tell from the other eight. Only the drawing changes: the stored name, the
/// kit's `colorRGB` and `phaseColors` are orix's.
package nonisolated enum PhasePalette {
    private static let hex: [String: UInt32] = [
        "tab:blue": 0x0072B2, "tab:orange": 0xE69F00, "tab:green": 0x009E73, "tab:red": 0xD55E00,
        "tab:purple": 0xCC79A7, "tab:brown": 0xF0E442, "tab:pink": 0x56B4E9, "tab:olive": 0x661100, "tab:cyan": 0x332288,
    ]

    /// The colour drawn for the colour name `name`, 0...1 per channel; nil for a name the palette leaves as it is (white for the points
    /// not indexed, tab:gray, a colour from another program's file).
    package static func drawn(_ name: String) -> SIMD3<Double>? {
        hex[name].map { value in
            SIMD3(Double(value >> 16 & 0xFF), Double(value >> 8 & 0xFF), Double(value & 0xFF)) / 255
        }
    }
}

nonisolated extension CrystalPhase {
    /// The phase's colour as it is drawn (`PhasePalette`); black for a name neither the palette nor orix's list has.
    package var drawnRGB: SIMD3<Double> { PhasePalette.drawn(color) ?? colorRGB ?? .zero }
}
