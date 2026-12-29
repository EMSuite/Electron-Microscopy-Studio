//
//  RippleScaleQuestion.swift
//  Role: the energy scale and the beam energy of a Ripple map that states none (#1403, `RippleOpening`): File > Open asks for them on a sheet, once
//        for all such files it holds and before the first of them opens (maps of which something different is known, one after the
//        other). The scale is typed, or taken from a spectrum of the same measurement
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
    struct Map: Equatable {
        let name: String
        let channels: Int
    }

    /// What the fields are filled with, and the word about it: only a scale the map was opened on before needs none.
    enum Filled {
        case nothing
        case before(RippleOpening.EnergyScale)
        /// The spectrum beside the map has more channels than it (`RippleOpening.Look.likely`).
        case likely(RippleOpening.EnergyScale)
        case lastMap(RippleOpening.EnergyScale)

        var scale: RippleOpening.EnergyScale? {
            switch self {
            case .nothing: nil
            case .before(let scale), .likely(let scale), .lastMap(let scale): scale
            }
        }
    }

    /// The scale answered last, kept for the next map: the maps of one microscope mostly share it.
    nonisolated static let lastKey = "eds.rippleScale"
    private static let format = DecimalEntryFormat(FloatingPointFormatStyle<Double>.number.precision(.significantDigits(1...7)))

    let maps: [Map]
    /// False when the maps state their energies: the beam energy alone is asked.
    let asksForEnergies: Bool
    var perChannel = ""
    var firstChannel = ""
    var beam = ""
    /// Where the filled fields come from, when the person should check them.
    let hint: String?
    /// Why a chosen spectrum was not taken, with the fields of then: it goes once one is changed.
    private var spectrumRefusal: (text: String, fields: [String])?
    /// The spectrum the energies were filled from, with what it filled in: a field changed since makes the scale a typed one.
    private var spectrum: (name: String, fields: [String])?
    @ObservationIgnored private var answered: ((RippleOpening.Answer?) -> Void)?

    init(maps: [Map], asksForEnergies: Bool = true, filled: Filled = .nothing) {
        self.maps = maps
        self.asksForEnergies = asksForEnergies
        hint = switch filled {
        case .nothing, .before: nil
        case .likely(let scale): "Filled in from \(scale.source ?? "the spectrum") beside it, which has more channels than the map: check it."
        case .lastMap: "Filled in from the last map: check it."
        }
        if let scale = filled.scale { fill(scale) }
    }

    private var energyFields: [String] { [perChannel, firstChannel] }
    private var fields: [String] { asksForEnergies ? energyFields + [beam] : [beam] }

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
        if let spectrumRefusal, spectrumRefusal.fields == fields { return spectrumRefusal.text }
        guard fields.contains(where: { !$0.isEmpty }), case .failure(let refusal) = answer else { return nil }
        return refusal.text
    }

    /// "−0.1 to 10.13 keV": where the scale puts the map's channels, the quickest check of a typed one. Nil without a scale; of maps of
    /// different lengths, the longest.
    var range: String? {
        guard case .success(let answer) = answer, let scale = answer.scale,
              let channels = maps.map(\.channels).max() else { return nil }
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
        } catch { refused(error) }
    }

    func refused(_ error: any Error) { spectrumRefusal = (error.localizedDescription, fields) }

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
        let closes = windowCloses
        let task = Task {
            let left = await askRippleScales(maps, closes: closes)
            opensInFlight -= 1
            statusText = ""
            let rest = picked.filter { !left.contains($0) }
            guard !windowClosed else { return }
            guard !rest.isEmpty else { presentRefusals(refused); return }
            // The Open looks at once whether this window is taken: an Open that waits for its question comes after it and does not take it.
            let waiting = rippleAsks
            opensInFlight -= waiting
            let open = openLooked(rest, refused: refused)
            opensInFlight += waiting
            await open?.value
        }
        lastOpen = task
        return task
    }

    /// Asks for the energies of those of `urls` that state none, and keeps the answers for the Open that follows. One question for all, except
    /// maps of which something different is known (the scale of before, a spectrum beside it, the energies in the header): one map's scale is
    /// never offered for another without a word. Returns those the person leaves closed. A
    /// question that is up already is waited for, and what it was answered counts.
    private func askRippleScales(_ urls: [URL], closes: Int) async -> Set<URL> {
        let asked = await Self.inventories(urls, memory: physicalMemory).filter { $0.inventory.asksForEnergyScale }.map(\.url)
        guard !asked.isEmpty else { return [] }
        let before = rippleAsking
        rippleAsks += 1
        let asking = Task { () -> Set<URL> in
            await before?.value
            defer {
                rippleAsks -= 1
                if rippleAsks == 0 { rippleScaleQuestion = nil }   // else the next question takes its place in the sheet
            }
            var left: Set<URL> = []
            for group in await Self.rippleGroups(asked) {
                guard windowCloses == closes, windows != nil else { left.formUnion(group.urls); continue }
                let filled = switch (group.filled, RippleScaleQuestion.last()) {
                case (.nothing, let last?): RippleScaleQuestion.Filled.lastMap(last)
                case (let known, _): known
                }
                let question = RippleScaleQuestion(maps: group.maps, asksForEnergies: group.asksForEnergies, filled: filled)
                let answer = await question.answer { rippleScaleQuestion = question }
                guard let answer else { left.formUnion(group.urls); continue }
                if let scale = answer.scale { RippleScaleQuestion.remember(scale) }
                for url in group.urls { RippleOpening.remember(answer, for: url) }
            }
            return left
        }
        rippleAsking = Task { _ = await asking.value }
        return await asking.value
    }

    /// The maps one question asks about.
    private struct RippleGroup {
        let asksForEnergies: Bool
        let filled: RippleScaleQuestion.Filled
        var maps: [RippleScaleQuestion.Map] = []
        var urls: [URL] = []
    }

    /// `urls` by what is known of each: the scale it was opened on before in this session, or a likely one beside it.
    private static func rippleGroups(_ urls: [URL]) async -> [RippleGroup] {
        struct Known: Hashable { let asksForEnergies: Bool, before: RippleOpening.EnergyScale?, likely: RippleOpening.EnergyScale? }
        var groups: [RippleGroup] = [], places: [Known: Int] = [:]
        for (url, look, scale) in await rippleLooks(urls) {
            var before = scale
            if look.found != nil { before?.perChannelEV = 0; before?.firstChannelEV = 0; before?.source = nil }   // the beam alone is asked
            let known = Known(asksForEnergies: look.found == nil, before: before, likely: before == nil ? look.likely : nil)
            let place = places[known] ?? groups.count
            if place == groups.count {
                places[known] = place
                groups.append(RippleGroup(asksForEnergies: known.asksForEnergies,
                                          filled: known.before.map { .before($0) } ?? known.likely.map { .likely($0) } ?? .nothing))
            }
            groups[place].maps.append(RippleScaleQuestion.Map(name: url.lastPathComponent, channels: look.channels))
            groups[place].urls.append(url)
        }
        return groups
    }

    @concurrent
    nonisolated private static func rippleLooks(_ urls: [URL]) async -> [(URL, RippleOpening.Look, RippleOpening.EnergyScale?)] {
        urls.compactMap { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return (try? RippleOpening.look(url: url)).map { (url, $0, RippleOpening.scaleInUse(url)) }
        }
    }
}
