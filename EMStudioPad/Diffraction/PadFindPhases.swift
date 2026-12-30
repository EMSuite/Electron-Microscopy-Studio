//
//  PadFindPhases.swift
//  Role: Find Phases on iPad, for a pattern of an unknown crystal: the candidates, ranked by how many of the measured rings or spots each
//        explains, and Use Phase. The candidates, the ranking and every word about it are the Mac's.
//

import SwiftUI
import TEMCore
import TEMSession

struct PadFindPhases: View {
    let page: PadPatternPage
    let openItems: OpenItems
    @Environment(\.dismiss) private var dismiss
    @State private var selection: PhaseFindingRow.ID?

    var body: some View {
        let search = page.phaseSearch
        let candidates = DiffractionPhaseCandidate.all(for: page.item, openItems: openItems, search: search)
        NavigationStack {
            List {
                if let need { needs(need) }
                elements(search, candidates: candidates)
                if need == nil { ranking(candidates) }
            }
            .navigationTitle("Find Phases")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }.accessibilityIdentifier("pad.findPhases.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Phase", role: .confirm) {
                        if let chosen = chosen(candidates) { page.use(chosen.crystal) }
                        dismiss()
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(chosen(candidates) == nil)
                    .accessibilityIdentifier("pad.findPhases.use")
                }
            }
        }
        .presentationSizing(.page)
        .onDisappear { page.stopFinding() }
    }

    private enum Need {
        case scale, voltage, marks

        var text: String {
            switch self {
            case .scale: "The pattern has no scale yet. Calibrate it first."
            case .voltage: "Spots need the microscope\u{2019}s voltage. Type it in Settings."
            case .marks: "Nothing is measured yet. Fit a ring, or touch some spots."
            }
        }

        var button: String {
            switch self {
            case .scale: "Go to Calibrate"
            case .voltage: "Set Voltage"
            case .marks: "Measure Spots"
            }
        }
    }

    private var need: Need? {
        guard let image = page.image else { return nil }
        if page.calibration == nil { return .scale }
        if DiffractionPhaseFinder.pattern(analysis: page.analysis, image: image) != nil { return nil }
        return page.analysis.volts(for: image) == nil && page.analysis.spots.contains { $0.row != nil } ? .voltage : .marks
    }

    private func needs(_ need: Need) -> some View {
        Section {
            Text(need.text)
            Button(need.button) {
                // The voltage is in the settings behind this sheet.
                if need != .voltage { page.step = .calibrate }
                if need == .marks { page.tool = .spot }
                dismiss()
            }
            .accessibilityIdentifier("pad.findPhases.measure")
        }
    }

    private func elements(_ search: MaterialsProjectPhaseSearch, candidates: [DiffractionPhaseCandidate]) -> some View {
        Section {
            TextField("Elements, such as Al, Cu, Mg", text: Binding(get: { search.elementsText }, set: { search.elementsText = $0 }))
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { search.run() }
                .accessibilityIdentifier("pad.findPhases.elements")
            if search.isRunning {
                HStack {
                    ProgressView()
                    Text("Searching the Materials Project\u{2026}")
                    Spacer()
                    Button("Stop") { search.stop() }.buttonStyle(.borderless).accessibilityIdentifier("pad.findPhases.search.stop")
                }
            } else {
                Button("Search Materials Project") { search.run() }
                    .accessibilityIdentifier("pad.findPhases.search")
            }
            switch search.state {
            case .idle, .searching: EmptyView()
            case .done(let summary): Text(summary.sentence)
            case .refused(let why), .failed(let why): Label(why.asSentence, systemImage: "exclamationmark.triangle")
            }
        } header: {
            Text("Candidates")
        } footer: {
            let online = candidates.count { $0.source == .materialsProject }
            VStack(alignment: .leading, spacing: 4) {
                Text(MaterialsProjectSearch.sourcesSentence(myPhases: candidates.count - online, materialsProject: online))
                if let leftOut = DiffractionPhaseCandidate.leftOutSentence(for: page.item, openItems: openItems, search: search) { Text(leftOut) }
            }
        }
    }

    @ViewBuilder
    private func ranking(_ candidates: [DiffractionPhaseCandidate]) -> some View {
        let finder = page.item.diffractionPhases
        Section {
            Toggle("Fit scale", isOn: Binding(get: { finder.fitScale }, set: { finder.fitScale = $0 }))
                .accessibilityIdentifier("pad.findPhases.fitScale")
            if finder.isRunning {
                HStack {
                    ProgressView()
                    Text("Comparing \(candidates.count) phases\u{2026}")
                    Spacer()
                    Button("Stop") { finder.stop() }.buttonStyle(.borderless).accessibilityIdentifier("pad.findPhases.stop")
                }
            } else {
                Button("Compare \(candidates.count) Phases") {
                    guard let image = page.image else { return }
                    selection = nil
                    finder.run(analysis: page.analysis, image: image, candidates: candidates.map(\.candidate))
                }
                .disabled(candidates.isEmpty)
                .accessibilityIdentifier("pad.findPhases.rank")
            }
            if let refusal = finder.refusal { Label(refusal.asSentence, systemImage: "exclamationmark.triangle") }
        } footer: {
            Text("Fit scale lets each phase take the scale that suits it, within 3 %. Off, two phases with nearly equal lattices are told apart.")
        }
        if let result = finder.result {
            if let image = page.image, finder.current(analysis: page.analysis, image: image) != nil {
                Section("Ranking") {
                    ForEach(result.rows) { row($0, in: result) }
                }
                notes(result)
            } else {
                Section { Label(DiffractionPhaseFinder.staleSentence, systemImage: "arrow.clockwise") }
            }
        }
    }

    private func row(_ row: PhaseFindingRow, in result: PhaseFindingResult) -> some View {
        let isSelected = selection == row.id
        let facts = row.refusal.map { [$0] } ?? ([("Misfit", DiffractionPhaseText.misfit(row)), ("Scale", DiffractionPhaseText.scale(row, fitScale: result.fitScale)),
                                                  ("Strong not seen", DiffractionPhaseText.strongMissing(row))]
            .filter { $0.1 != UnitDisplay.noValue }.map { "\($0.0) \($0.1)" } + (result.isTied(row) ? ["Tie \(row.tie + 1)"] : []))
        return Button { selection = isSelected ? nil : row.id } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).foregroundStyle(Color.primary)
                    Text([row.formula, row.spaceGroup].filter { !$0.isEmpty && $0 != row.name }.joined(separator: " \u{00B7} ")).foregroundStyle(Color.secondary)
                    Text(facts.joined(separator: " \u{00B7} ")).foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 8)
                if row.refusal == nil { Text("Explains \(DiffractionPhaseText.explains(row))").foregroundStyle(Color.primary) }
                Image(systemName: "checkmark").foregroundStyle(.tint).opacity(isSelected ? 1 : 0).accessibilityHidden(true)
            }
            .font(.subheadline.monospacedDigit())
            .contentShape(.rect)
        }
        .disabled(row.refusal != nil)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("pad.findPhases.row.\(row.name)")
    }

    private func notes(_ result: PhaseFindingResult) -> some View {
        let shown = result.rows.first { $0.id == selection } ?? result.rows.first
        return Section {
            if let shown {
                Text(result.sentence(for: shown))
                if let tie = result.tieSentence(shown.tie) { Text(tie) }
            }
            if let weak = result.weakSentence { Label(weak, systemImage: "exclamationmark.triangle") }
            if let note = result.materialsProjectNote { Text(note).foregroundStyle(Color.secondary) }
        }
        .font(.subheadline)
    }

    private func chosen(_ candidates: [DiffractionPhaseCandidate]) -> DiffractionPhaseCandidate? {
        guard let image = page.image, let result = page.item.diffractionPhases.current(analysis: page.analysis, image: image),
              let row = result.rows.first(where: { $0.id == selection }), row.refusal == nil else { return nil }
        return candidates.first { $0.id == row.name }
    }
}
