//
//  SEMEDSState.swift
//  Role: the EDS room's SEM additions for one SEM spectrum (an exspy/HyperSpy `.hspy` of signal type EDS_SEM, as the demo TM002): the
//        conditions the file states and exspy's line table (integration windows, background windows, raw and background-subtracted
//        counts) at the tutorial's widths, shown read-only in Info; the spectrum is quantified by the shared EDS room, with the file's
//        elements picked on open (D-SEM-107). The numbers are SpectroKit's (`EDSWindowPath`, the exspy port, #854), tabled by TEMCore's
//        `SEMEDSLineTable`.
//        Composed by `AppState`; window-wide, not saved.
//        A file that is not an SEM `.hspy` clears it, and the inspector shows nothing of it. A Bruker, EDAX or JEOL file that rsciio reads
//        as SEM (map or spectrum) is marked intensities-only in the room too, as eXSpy does for every `EDS_SEM` signal.
//

import Foundation
import Observation
import ShellEDXModel
import SpectroCore
import SpectroEDX
import TEMCore

@Observable
final class SEMEDSState {
    /// The file the table belongs to (the EDS room's source path), and what was read from it.
    private(set) var path: String?
    private(set) var spectrum: HyperSpySpectrumFile.Spectrum?
    /// The line table, recomputed whenever a choice below changes.
    private(set) var rows: [SEMEDSLineTable.Row] = []
    /// The sentence for a table that could not be made.
    private(set) var failure: String?
    /// What was chosen in the room when `pickFileElements` had picked the file's elements (`choices(in:)`): no work of the person's.
    private var choicesAtOpen: Data?
    /// Whether the file's elements are picked, or were when its kept work was written.
    private(set) var hasFileElements = false

    /// exspy's tutorial: integration windows 2 FWHM wide, background windows 5 FWHM left and 2 FWHM right of the line, 1 FWHM wide.
    let integrationWidth = 2.0
    let backgroundLeft = 5.0
    let backgroundRight = 2.0

    var isSEMSpectrum: Bool { spectrum?.isSEM == true }

    func clear() {
        path = nil
        spectrum = nil; rows = []; failure = nil; choicesAtOpen = nil; hasFileElements = false
    }

    /// Reads `path` when it is an SEM `.hspy` (off the main actor) and builds the table; anything else clears the state.
    func load(path newPath: String?) async {
        guard newPath != path else { return }
        clear()
        path = newPath
        guard let newPath, HyperSpySpectrumFile.isHyperSpyFile(path: newPath) else { return }
        do {
            let read = try await Self.read(newPath)
            guard path == newPath else { return }
            spectrum = read.isSEM ? read : nil
            recompute()
        } catch is HyperSpySpectrumFile.Refusal {
            // A HyperSpy file of no spectrum (an EDS spectrum image, #820): nothing SEM to show; the room says what it opened.
            return
        } catch {
            guard path == newPath else { return }
            failure = error.localizedDescription
        }
    }

    /// Why the room gives an SEM spectrum's line intensities and no at%: exspy quantifies a TEM spectrum only (Cliff-Lorimer, zeta and
    /// cross-section are `EDSTEMSpectrum`'s; `EDSSEMSpectrum` has line intensities alone), and the room's k-factors are thin-film ones,
    /// which a bulk sample's absorption and fluorescence break (walk 2026-11-26: TM002 at 10 kV showed at% with ±, Zr left out silently).
    static let intensitiesOnlyReason = "an SEM acquisition of a bulk sample: the room's thin-film k-factors do not apply, so it gives the line "
        + "intensities and no composition, as exspy does for SEM spectra."

    /// Picks the elements the file names (`Sample.elements`, exspy's list) in the shared EDS room, once the room is at rest after its open
    /// and Auto ID, and marks the spectrum intensities-only (`intensitiesOnlyReason`): the room's Quantify fits it and reports each
    /// line's area with σ (D-SEM-107). Every file element is fitted and shown, Zr on Zr_La at 10 kV too. Auto ID's picks stay; an
    /// element already picked is left as it is. Auto ID then searches again with the elements listed (#1445): on the empty list of the open it
    /// named them as uncorroborated, and elements the sample does not have beside them. Runs once per opened file (the caller's task is
    /// keyed by the open image) and not over work that came back from an earlier opening (`isRestored`); an element the person has taken
    /// out by now is not put back.
    /// A Bruker `.bcf`/`.spx`, EDAX `.spd`/`.lsd`/`.spc` or JEOL `.pts`/`.asw`/`.eds` or an Oxford `.h5oina` whose mode rsciio reads as SEM is marked
    /// intensities-only too (review 2026-11-26: such files went through thin-film Cliff-Lorimer on a bulk sample, which eXSpy never does);
    /// so is a Ripple map (`.rpl`) of a beam up to 30 kV;
    /// its elements are left to Auto ID, as the vendor files name none the room reads.
    func pickFileElements(in session: EDXSession, isRestored: Bool = false) async {
        guard let path else { return }
        hasFileElements = isRestored
        let vendorFile = !isSEMSpectrum && (SEMEDSOpening.isVendorFile(path: path) || RippleOpening.isRipple(path: path))
        guard isSEMSpectrum || vendorFile else { return }
        await session.settled()
        guard let source = session.source, source.metadata.filePath == path else { return }
        if vendorFile {
            if SEMEDSOpening.isSEM(source.metadata) { session.setIntensitiesOnly(Self.intensitiesOnlyReason) }
            return
        }
        session.setIntensitiesOnly(Self.intensitiesOnlyReason)
        guard !isRestored else { return }
        hasFileElements = true
        let missing = (spectrum?.elements ?? []).filter { symbol in
            !session.picks.contains { $0.symbol == symbol } && !session.dismissed.contains(symbol)
        }
        guard !missing.isEmpty else { return }
        let isUntouched = session.work == nil
        for symbol in missing { session.toggle(symbol) }
        if isUntouched { choicesAtOpen = session.work.flatMap(Self.choices(in:)) }
        if case .done = session.autoID { await session.runAutoID()?.value }   // not after Stop, nor without a beam energy
    }

    /// Whether `work` holds nothing but the elements the app picked for the file and what Auto ID added.
    func isAsOpened(_ work: EDXWork) -> Bool {
        choicesAtOpen.map { $0 == Self.choices(in: work) } ?? false
    }

    /// `work` as it is kept, without what Auto ID does by itself: its own picks, and whether it has answered. The room leaves both out too
    /// when it says whether anything was done (`EDXSession.work`).
    private static func choices(in work: EDXWork) -> Data? {
        guard let kept = try? JSONEncoder().encode(work), var fields = try? JSONSerialization.jsonObject(with: kept) as? [String: Any],
              let picks = fields["picks"] as? [[String: Any]] else { return nil }
        fields["picks"] = picks.filter { $0["manual"] as? Bool == true }
        fields["isAutoIDDue"] = nil
        return try? JSONSerialization.data(withJSONObject: fields, options: .sortedKeys)
    }

    private func recompute() {
        guard let spectrum, spectrum.isSEM else { rows = []; return }
        let toKeV = spectrum.units.lowercased() == "kev" ? 1.0 : 0.001
        do {
            rows = try SEMEDSLineTable.rows(counts: spectrum.counts, offsetKeV: spectrum.offset * toKeV, scaleKeV: spectrum.scale * toKeV,
                                            elements: spectrum.elements, conditions: spectrum.conditions,
                                            integrationWidth: integrationWidth,
                                            backgroundLineWidth: (left: backgroundLeft, right: backgroundRight))
            failure = nil
        } catch {
            rows = []
            failure = error.localizedDescription
        }
    }

    @concurrent
    nonisolated private static func read(_ path: String) async throws -> HyperSpySpectrumFile.Spectrum {
        try HyperSpySpectrumFile.read(path: path)
    }
}
