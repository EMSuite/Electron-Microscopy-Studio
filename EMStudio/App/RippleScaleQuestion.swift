//
//  RippleScaleQuestion.swift
//  Role: the energy scale of a Ripple map that states none (#1403, `RippleOpening`): File > Open asks for it on a sheet, once for all such
//        files it holds. The scale is typed, or taken from a spectrum of the same measurement (`.msa`), as HyperSpy's users do. Every Open
//        asks, with the last answer filled in, so that a wrong one is put right by opening the file again; a tab of its own and the agent
//        door bring their answer along (`RippleOpening.takeFresh`) and ask nothing.
//
//        The sheet is SwiftUI's (`RippleScaleSheet`), on the window that opens the files; the Open waits for `answer`. A window that closes
//        takes the sheet with it, which answers nil.
//

import AppKit
import Observation
import ShellControls
import TEMCore

@Observable
final class RippleScaleQuestion: Identifiable {
    /// One map asked about: its name and its number of channels.
    struct Map: Equatable {
        let name: String
        let channels: Int
    }

    /// The scale typed last, kept for the next map: the maps of one microscope mostly share it.
    static let lastKey = "eds.rippleScale"
    private static let format = DecimalEntryFormat(FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7)))

    let maps: [Map]
    var perChannel: String
    var firstChannel: String
    var beam: String
    /// Why a chosen spectrum was not taken.
    private(set) var spectrumRefusal: String?
    /// The spectrum the fields were filled from, with what it filled in: a field changed since makes the scale a typed one.
    private var spectrum: (name: String, fields: [String])?
    @ObservationIgnored private var answered: ((RippleOpening.EnergyScale?) -> Void)?

    init(maps: [Map], filled: RippleOpening.EnergyScale?) {
        self.maps = maps
        (perChannel, firstChannel, beam) = ("", "", "")
        if let filled { fill(filled) }
    }

    private var fields: [String] { [perChannel, firstChannel, beam] }

    private func fill(_ scale: RippleOpening.EnergyScale) {
        perChannel = Self.format.format(scale.perChannelEV)
        firstChannel = Self.format.format(scale.firstChannelEV)
        beam = scale.beamEnergyKeV.map(Self.format.format) ?? ""
        if let source = scale.source, source != RippleOpening.EnergyScale.typedSource { spectrum = (source, fields) }
    }

    /// The scale the fields state, or the sentence that says what is wrong with one.
    var scale: Result<RippleOpening.EnergyScale, RippleOpening.Refusal> {
        func number(_ text: String) -> Double? { try? Self.format.parseStrategy.parse(text) }
        return RippleOpening.EnergyScale.typed(perChannelEV: number(perChannel), firstChannelEV: number(firstChannel), beamEnergyKeV: number(beam)).map {
            guard let spectrum, spectrum.fields == fields else { return $0 }
            var scale = $0
            scale.source = spectrum.name
            return scale
        }
    }

    /// The first thing still wrong, nil while nothing was typed: an empty form is not a mistake.
    var problem: String? {
        if let spectrumRefusal { return spectrumRefusal }
        guard fields.contains(where: { !$0.isEmpty }), case .failure(let refusal) = scale else { return nil }
        return refusal.text
    }

    /// "−0.1 to 10.13 keV": where the scale puts the map's channels, the quickest check of a typed one. Nil without a scale; of maps of
    /// different lengths, the longest.
    var range: String? {
        guard case .success(let scale) = scale, let channels = maps.map(\.channels).max() else { return nil }
        let last = scale.firstChannelEV + scale.perChannelEV * Double(channels - 1)
        return "\(UnitDisplay.number(scale.firstChannelEV / 1000)) to \(UnitDisplay.number(last / 1000)) keV"
    }

    /// Fills the fields from the spectrum at `url`, when it fits every map asked about.
    func take(spectrum url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            var found: RippleOpening.EnergyScale?
            for map in maps { found = try RippleOpening.scale(ofSpectrum: url, channels: map.channels) }
            if let found { fill(found) }
            spectrumRefusal = nil
        } catch { spectrumRefusal = error.localizedDescription }
    }

    func refused(_ error: any Error) { spectrumRefusal = error.localizedDescription }

    // MARK: The answer

    /// Waits for the sheet: the scale, or nil for Don't Open and for a window that closed.
    func answer(shown: () -> Void) async -> RippleOpening.EnergyScale? {
        await withCheckedContinuation { continuation in
            answered = { continuation.resume(returning: $0) }
            shown()
        }
    }

    /// Ends the question; only the first call counts (the button's, then the sheet's own end, then the window's).
    func finish(_ scale: RippleOpening.EnergyScale?) {
        answered?(scale)
        answered = nil
    }

    // MARK: What is kept

    static func last(_ defaults: UserDefaults = .standard) -> RippleOpening.EnergyScale? {
        guard var scale = defaults.data(forKey: lastKey).flatMap({ try? JSONDecoder().decode(RippleOpening.EnergyScale.self, from: $0) }) else { return nil }
        scale.source = RippleOpening.EnergyScale.typedSource   // of another map: what is filled in counts as typed
        return scale
    }

    static func remember(_ scale: RippleOpening.EnergyScale, in defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(scale), forKey: lastKey)
    }
}

extension AppState {
    /// Asks once for the energy scale of the Ripple maps among `urls` (all of them state none) and keeps the answer for each. Returns those that
    /// can open now: all, or only those whose answer came with them. Without a window for the sheet, or with a sheet up already, a beep.
    func askRippleScale(_ urls: [URL]) async -> Set<URL> {
        let brought = Set(urls.filter { RippleOpening.takeFresh($0) })
        let asked = urls.filter { !brought.contains($0) }
        guard let first = asked.first else { return brought }
        // Its own window alone: no view shows the question of a state that no window has, and the Open would wait for good.
        guard rippleScaleQuestion == nil, let window = sheetWindow?() as? NSWindow, window.attachedSheet == nil else {
            NSSound.beep()
            return brought
        }
        let maps = await Self.rippleMaps(asked)
        let question = RippleScaleQuestion(maps: maps, filled: RippleOpening.answer(for: first) ?? RippleScaleQuestion.last())
        let scale = await question.answer { rippleScaleQuestion = question }
        rippleScaleQuestion = nil
        guard let scale else { return brought }
        RippleScaleQuestion.remember(scale)
        for url in asked { RippleOpening.remember(scale, for: url) }
        return brought.union(asked)
    }

    @concurrent
    nonisolated private static func rippleMaps(_ urls: [URL]) async -> [RippleScaleQuestion.Map] {
        urls.compactMap { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return (try? RippleOpening.look(url: url)).map { RippleScaleQuestion.Map(name: url.lastPathComponent, channels: $0.channels) }
        }
    }
}
