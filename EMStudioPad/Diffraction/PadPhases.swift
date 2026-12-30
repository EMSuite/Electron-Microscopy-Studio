//
//  PadPhases.swift
//  Role: the crystal of a pattern on iPad: the list to choose it from (My Phases, the standards), the ways to a new one (the Materials Project
//        or a CIF, in the sheet the Mac has too), and which of these sheets is up.
//

import DiffractoCore
import ShellPhaseLibrary
import SwiftUI
import TEMCore
import TEMSession

/// One sheet at a time: one that leads to the next goes first.
@Observable
final class PadPhaseSheets {
    enum Next { case add, find }
    var isChoosing = false
    var isFinding = false
    @ObservationIgnored var next: Next?

    func chooserIsGone(_ page: PadPatternPage) {
        defer { next = nil }
        switch next {
        case .add: page.view.isAddingPhase = true
        case .find: isFinding = true
        case nil: break
        }
    }
}

struct PadPhaseChooser: View {
    let page: PadPatternPage
    let sheets: PadPhaseSheets
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let analysis = page.analysis, library = PhaseServices.library
        NavigationStack {
            List {
                if let inUse = DiffractionPhases.inUseBesideLibrary(analysis, library: library.phases), case .phase = inUse {
                    Section("In Use") {
                        row(inUse, source: "Kept with this pattern, not in My Phases", isInUse: true, id: "inUse")
                    }
                }
                Section {
                    ForEach(DiffractionPhases.ordered(library.phases)) { phase in
                        row(DiffractionPhases.crystal(for: phase), source: phase.source.attribution, isInUse: analysis.crystal.phaseID == phase.id, id: phase.id)
                    }
                    if !library.unreadable.isEmpty {
                        Label("Could not be read: \(library.unreadable.joined(separator: "; "))", systemImage: "exclamationmark.triangle")
                    }
                    Button("Add Phase\u{2026}", systemImage: "plus") { go(.add) }
                        .accessibilityIdentifier("pad.phases.add")
                } header: {
                    Text("My Phases")
                } footer: {
                    Text("Add Phase searches the Materials Project or opens a CIF. A phase added once is there offline too.")
                }
                Section {
                    Button("Find Phases\u{2026}", systemImage: "magnifyingglass") { go(.find) }
                        .accessibilityIdentifier("pad.phases.find")
                } footer: {
                    Text("For an unknown crystal: compares the pattern with many phases.")
                }
                Section("Standards") {
                    ForEach(StandardCrystals.all, id: \.name) { standard in
                        let crystal = DiffractionCrystal.preset(standard)
                        row(crystal, source: nil, isInUse: analysis.isCrystalChosen && analysis.crystal == crystal, id: standard.name)
                    }
                }
            }
            .navigationTitle("Choose Phase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }.accessibilityIdentifier("pad.phases.cancel")
                }
            }
        }
        .presentationSizing(.form)
    }

    private func go(_ next: PadPhaseSheets.Next) {
        sheets.next = next
        dismiss()
    }

    private func row(_ crystal: DiffractionCrystal, source: String?, isInUse: Bool, id: String) -> some View {
        Button {
            // The crystal in use again: a CIF refused after it is put aside.
            if !isInUse || page.analysis.cifRefusal != nil { page.use(crystal) }
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(crystal.name).foregroundStyle(Color.primary)
                    Text([crystal.structure.spaceGroupType?.internationalSymbol, DiffractionCrystal.latticeText(crystal.structure.cell, locale: UnitDisplay.reader)]
                        .compactMap(\.self).joined(separator: " \u{00B7} "))
                        .font(.subheadline).monospacedDigit().foregroundStyle(Color.secondary)
                    if let source { Text(source).font(.subheadline).foregroundStyle(Color.secondary) }
                }
                Spacer(minLength: 8)
                if isInUse { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
            }
            .contentShape(.rect)
        }
        .tint(.accentColor)
        .accessibilityAddTraits(isInUse ? .isSelected : [])
        .accessibilityIdentifier("pad.phases.row.\(id)")
    }
}
