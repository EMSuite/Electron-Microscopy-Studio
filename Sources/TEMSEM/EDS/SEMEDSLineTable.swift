//
//  SEMEDSLineTable.swift
//  Role: the line table the EDS room shows for one SEM spectrum: exspy's tutorial in one call on SpectroKit's window path
//        (`EDSWindowPath`: the lines `add_lines()` picks, their windows, the raw and background-subtracted counts), and the app's
//        sentences for a table that cannot be made. The numbers and their parity are the kit's (#854); this file holds what the app
//        states beside them: a refusal for a window narrower than one channel, and exspy's `H_Ka` and `He_Ka`, which the kit leaves
//        out of its line choice (they are ionisation energies).
//

import Foundation
import SpectroCore
import SpectroEDX
import TEMBase

package nonisolated enum SEMEDSLineTable {
    /// Why a table is refused, in a sentence for the inspector.
    package struct Refusal: Error, LocalizedError, Equatable {
        package var text: String
        package init(_ text: String) { self.text = text }
        package var errorDescription: String? { text }
    }

    /// One line of the table: the line, its windows and its counts.
    package struct Row: Equatable, Sendable, Identifiable {
        package var line: String
        package var element: String
        package var energyKeV: Double
        package var fwhmKeV: Double
        /// `[start, end]` keV.
        package var integrationWindow: [Double]
        /// `[l0, l1, r0, r1]` keV, nil when the background is not subtracted.
        package var backgroundWindows: [Double]?
        /// The counts in the integration window.
        package var rawIntensity: Double
        /// The counts minus the scaled background; nil without background windows.
        package var netIntensity: Double?
        package var id: String { line }
        /// The net counts when there is a background, else the raw ones (exspy quantifies what `get_lines_intensity` returned).
        package var intensity: Double { netIntensity ?? rawIntensity }
    }

    /// The line table of one spectrum whose channel i is at `offsetKeV + i · scaleKeV`: the lines `add_lines()` picks for `elements`,
    /// their integration windows (`integrationWidth` FWHM), the background windows when `backgroundLineWidth` is given (exspy's tutorial
    /// uses (5, 2)), and the raw and background-subtracted intensities. A refusal names an energy as `locale` writes it.
    package static func rows(counts: [Double], offsetKeV: Double, scaleKeV: Double, elements: [String],
                             conditions: EDSWindowPath.Conditions, integrationWidth: Double = 2.0,
                             backgroundLineWidth: (left: Double, right: Double)? = (5.0, 2.0), windowsWidth: Double = 1.0,
                             locale: Locale = .autoupdatingCurrent) throws -> [Row] {
        // `EnergyAxis` stops the app on such an axis; no line lies inside it, so the table is empty.
        guard scaleKeV > 0, !counts.isEmpty else { return [] }
        let axis = EnergyAxis(offset: offsetKeV, scale: scaleKeV, size: counts.count)
        let lines = pickedLines(forElements: elements, axis: axis, beamEnergyKeV: conditions.beamEnergyKeV)
        guard !lines.isEmpty else { return [] }
        let resolution = conditions.energyResolutionMnKaEV
        do {
            let integration = try EDSWindowPath.integrationWindows(lines, width: integrationWidth, resolutionMnKaEV: resolution)
            // The kit sums a window without a channel to 0, as exspy does; the app refuses it. Counts of one give each window's channels.
            let channels = try EDSWindowPath.intensities(counts: [Double](repeating: 1, count: counts.count), axis: axis,
                                                         integrationWindows: integration)
            if let i = channels.firstIndex(of: 0) {
                throw Refusal("The window at \(keV(integration[i][0], locale)) keV is narrower than one channel.")
            }
            let raw = try EDSWindowPath.intensities(counts: counts, axis: axis, integrationWindows: integration)
            var background: [[Double]]?
            var net: [Double]?
            if let backgroundLineWidth {
                let windows = try EDSWindowPath.backgroundWindows(lines, lineWidth: backgroundLineWidth, windowsWidth: windowsWidth,
                                                                  resolutionMnKaEV: resolution)
                background = windows
                net = try EDSWindowPath.intensities(counts: counts, axis: axis, integrationWindows: integration, backgroundWindows: windows)
            }
            return lines.enumerated().map { i, line in
                let known = XRayLines.line(line)
                let energy = known?.energy ?? 0
                return Row(line: line, element: known?.element ?? "", energyKeV: energy,
                           fwhmKeV: XRayLines.fwhm(resolutionMnKaEV: resolution, atEnergy: energy) ?? .nan,
                           integrationWindow: integration[i], backgroundWindows: background?[i], rawIntensity: raw[i], netIntensity: net?[i])
            }
        } catch {
            throw inAppWords(error, axis: axis, locale: locale)
        }
    }

    /// The kit's choice, and exspy's `Ka` of H and He where it lies on the axis, all in Python's string order (code points).
    private static func pickedLines(forElements elements: [String], axis: EnergyAxis, beamEnergyKeV: Double?) -> [String] {
        let picked = EDSWindowPath.lines(forElements: elements, axis: axis, beamEnergyKeV: beamEnergyKeV)
        let left = elements.filter { XRayLines.notRealLines.contains($0) }.map { "\($0)_Ka" }
        guard !left.isEmpty else { return picked }
        let added = EDSWindowPath.linesInSpectralRange(left, axis: axis, beamEnergyKeV: beamEnergyKeV).inRange
        return (picked + added).sorted { $0.unicodeScalars.lexicographicallyPrecedes($1.unicodeScalars) }
    }

    /// The kit's refusal in the sentence the app shows; an error without one stays as it is.
    package static func inAppWords(_ error: any Error, axis: EnergyAxis, locale: Locale = .autoupdatingCurrent) -> any Error {
        if let line = error as? SpectralLineError {
            switch line {
            case .unknownLine(let name): return Refusal("\(name) is not an X-ray line exspy knows.")
            // No width, no window: its first edge has no number.
            case .widthUndefined: return edgeOutside(.nan, locale)
            }
        }
        guard let window = error as? WindowIntensityError else { return error }
        switch window {
        case .emptyBackgroundWindows: return Refusal("Both background windows of a line are narrower than one channel.")
        case .axis(.outsideAxis(let value)): return edgeOutside(value, locale)
        case .axis(.notANumber): return edgeOutside(.nan, locale)
        case .axis(.sliceBeyondAxis(let start, let stop)):
            return start > axis.energy(ofChannel: axis.size - 1)
                ? Refusal("A window starts at \(keV(start, locale)) keV, above the spectrum's end.")
                : Refusal("A window ends at \(keV(stop, locale)) keV, below the spectrum's start.")
        }
    }

    private static func edgeOutside(_ value: Double, _ locale: Locale) -> Refusal {
        Refusal("A background window edge at \(keV(value, locale)) keV is outside the spectrum.")
    }

    /// An energy in a refusal: four significant digits in the reader's decimal mark.
    private static func keV(_ value: Double, _ locale: Locale) -> String { UnitDisplay.number(value, digits: 4, locale: locale) }
}
