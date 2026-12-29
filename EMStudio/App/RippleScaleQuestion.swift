//
//  RippleScaleQuestion.swift
//  Role: the energy scale and the beam energy of a Ripple map that states none (#1403, `RippleOpening`): File > Open asks for them on a sheet, once
//        for all such files it holds and before the first of them opens. The scale is typed, or taken from a spectrum of the same measurement
//        (`.msa`), as HyperSpy's users do; of a map that states its energies the beam energy alone is asked. Every Open asks, with the last
//        answer filled in, so that a wrong one is put right by opening the file again. The answer waits for the Open that follows, here or in a
//        tab of its own (`RippleOpening.takeFresh`); the agent door brings its own the same way and asks nothing.
//
//        The sheet is SwiftUI's (`RippleScaleSheet`), on the window that opens the files; the Open waits for `answer`. A window that closes
//        answers nil (`AppWindows.windowWillClose`).
//

import Foundation
import Observation
import ShellControls
import TEMCore

@Observable
final class RippleScaleQuestion: Identifiable {
    /// One map asked about: its name, its number of channels, and whether only its beam energy is missing.
    struct Map: Equatable {
        let name: String
        let channels: Int
        var statesEnergies = false
    }

    /// The scale answered last, kept for the next map: the maps of one microscope mostly share it.
    nonisolated static let lastKey = "eds.rippleScale"
    private static let format = DecimalEntryFormat(FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7)))

    let maps: [Map]
    var perChannel = ""
    var firstChannel = ""
    var beam = ""
    /// The fields were filled from the answer for another map.
    let isFromLastMap: Bool
    /// Why a chosen spectrum was not taken.
    private(set) var spectrumRefusal: String?
    /// The spectrum the energies were filled from, with what it filled in: a field changed since makes the scale a typed one.
    private var spectrum: (name: String, fields: [String])?
    @ObservationIgnored private var answered: ((RippleOpening.Answer?) -> Void)?

    init(maps: [Map], filled: RippleOpening.EnergyScale?, isFromLastMap: Bool = false) {
        self.maps = maps
        self.isFromLastMap = isFromLastMap && filled != nil
        if let filled { fill(filled) }
    }

    /// False when every map states its energies: the beam energy alone is asked.
    var asksForEnergies: Bool { maps.contains { !$0.statesEnergies } }

    private var energyFields: [String] { [perChannel, firstChannel] }

    private func fill(_ scale: RippleOpening.EnergyScale) {
        perChannel = Self.format.format(scale.perChannelEV)
        firstChannel = Self.format.format(scale.firstChannelEV)
        if let energy = scale.beamEnergyKeV { beam = Self.format.format(energy) }
        spectrum = scale.source.flatMap { $0 == RippleOpening.EnergyScale.typedSource ? nil : ($0, energyFields) }
    }

    /// What the fields state, or the sentence that says what is wrong with one.
    var answer: Result<RippleOpening.Answer, RippleOpening.Refusal> {
        func number(_ text: String) -> Double? { try? Self.format.parseStrategy.parse(text) }
        let energy = RippleOpening.EnergyScale.typed(beamEnergyKeV: number(beam))
        guard asksForEnergies else { return energy.map { RippleOpening.Answer(scale: nil, beamEnergyKeV: $0) } }
        return RippleOpening.EnergyScale.typed(perChannelEV: number(perChannel), firstChannelEV: number(firstChannel), beamEnergyKeV: number(beam))
            .flatMap { typed in
                var scale = typed
                if let spectrum, spectrum.fields == energyFields { scale.source = spectrum.name }
                return energy.map { RippleOpening.Answer(scale: scale, beamEnergyKeV: $0) }
            }
    }

    /// The first thing still wrong, nil while nothing was typed: an empty form is not a mistake.
    var problem: String? {
        if let spectrumRefusal { return spectrumRefusal }
        let typed = asksForEnergies ? energyFields + [beam] : [beam]
        guard typed.contains(where: { !$0.isEmpty }), case .failure(let refusal) = answer else { return nil }
        return refusal.text
    }

    /// "−0.1 to 10.13 keV": where the scale puts the map's channels, the quickest check of a typed one. Nil without a scale; of maps of
    /// different lengths, the longest.
    var range: String? {
        guard case .success(let answer) = answer, let scale = answer.scale,
              let channels = maps.filter({ !$0.statesEnergies }).map(\.channels).max() else { return nil }
        let last = scale.firstChannelEV + scale.perChannelEV * Double(channels - 1)
        return "\(UnitDisplay.number(scale.firstChannelEV / 1000)) to \(UnitDisplay.number(last / 1000)) keV"
    }

    /// Fills the fields from the spectrum at `url`, when it fits every map asked about.
    func take(spectrum url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            var found: RippleOpening.EnergyScale?
            for map in maps where !map.statesEnergies { found = try RippleOpening.scale(ofSpectrum: url, channels: map.channels) }
            if let found { fill(found) }
            spectrumRefusal = nil
        } catch { spectrumRefusal = error.localizedDescription }
    }

    func refused(_ error: any Error) { spectrumRefusal = error.localizedDescription }

    // MARK: The answer

    /// Waits for the sheet: the answer, or nil for Don't Open and for a window that closed.
    func answer(shown: () -> Void) async -> RippleOpening.Answer? {
        await withCheckedContinuation { continuation in
            answered = { continuation.resume(returning: $0) }
            shown()
        }
    }

    /// Ends the question; only the first call counts (the button's, then the sheet's own end, then the window's).
    func finish(_ answer: RippleOpening.Answer?) {
        let answered = answered
        self.answered = nil
        answered?(answer)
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

/// What the question needs of a map: its header, and the scale it was opened on before in this session.
private nonisolated struct RippleLook: Sendable {
    let name: String
    let look: RippleOpening.Look
    let before: RippleOpening.EnergyScale?
}

extension AppState {
    /// The Open of `picked` once the Ripple maps in it were asked about; nil when it holds none that an Open must look at, and goes on as it is.
    /// The maps the person leaves are taken out, without a message.
    func openAfterRippleScales(_ picked: [URL], refused: [String]) -> Task<Void, Never>? {
        // The window that has to show the sheet: a state no window shows asks nothing, and the Open refuses such a map in words.
        guard windows != nil else { return nil }
        let maps = picked.filter { RippleOpening.isRipple(path: $0.path) && !RippleOpening.hasFresh($0) }
        guard !maps.isEmpty else { return nil }
        opensInFlight += 1
        statusText = maps.count == 1 ? "Opening \(maps[0].lastPathComponent)…" : "Opening \(maps.count) files…"
        let task = Task {
            let left = await askRippleScales(maps)
            // In one turn with the Open that follows, which looks whether this window is taken.
            opensInFlight -= 1
            statusText = ""
            let rest = picked.filter { !left.contains($0) }
            guard !windowClosed else { return }
            guard !rest.isEmpty else { presentRefusals(refused); return }
            await openLooked(rest, refused: refused)?.value
        }
        lastOpen = task
        return task
    }

    /// Asks once for the energies of those of `urls` that state none, and keeps the answer for the Open that follows. Returns those the person
    /// leaves closed. A question that is up already is waited for.
    private func askRippleScales(_ urls: [URL]) async -> Set<URL> {
        let asked = await Self.inventories(urls, memory: physicalMemory).filter { $0.inventory.asksForEnergyScale }.map(\.url)
        guard !asked.isEmpty else { return [] }
        let looks = await Self.rippleLooks(asked)
        let before = rippleAsking
        let asking = Task { () -> RippleOpening.Answer? in
            await before?.value
            guard !windowClosed, windows != nil else { return nil }
            let known = looks.lazy.compactMap(\.before).first ?? looks.lazy.compactMap { $0.look.likely ?? $0.look.found }.first
            let question = RippleScaleQuestion(
                maps: looks.map { RippleScaleQuestion.Map(name: $0.name, channels: $0.look.channels, statesEnergies: $0.look.found != nil) },
                filled: known ?? RippleScaleQuestion.last(), isFromLastMap: known == nil)
            let answer = await question.answer { rippleScaleQuestion = question }
            rippleScaleQuestion = nil
            return answer
        }
        rippleAsking = Task { _ = await asking.value }
        guard let answer = await asking.value else { return Set(asked) }
        if let scale = answer.scale { RippleScaleQuestion.remember(scale) }
        for url in asked { RippleOpening.remember(answer, for: url) }
        return []
    }

    @concurrent
    nonisolated private static func rippleLooks(_ urls: [URL]) async -> [RippleLook] {
        urls.compactMap { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return (try? RippleOpening.look(url: url)).map { RippleLook(name: url.lastPathComponent, look: $0, before: RippleOpening.scaleInUse(url)) }
        }
    }
}
