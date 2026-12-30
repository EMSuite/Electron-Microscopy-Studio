//
//  PadCrystalChooser.swift
//  Role: where a simulation's crystal is chosen on iPad: the phases kept in My Phases, and the two ways to a new one (the Materials Project and
//        a CIF). It stands in the picture's place until there is a crystal, and comes back from Settings with a Cancel.
//

import DiffractoCore
import ShellPad
import ShellPhaseLibrary
import SwiftUI
import TEMCore
import TEMSession
import UniformTypeIdentifiers

struct PadCrystalChooser: View {
    let page: PadSimulationPage
    @State private var isOpeningCIF = false

    var body: some View {
        let library = PhaseServices.library, phases = DiffractionPhases.ordered(library.phases)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline) {
                    Text("My Phases").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if page.crystal != nil {
                        Button("Cancel") { page.isChoosing = false }
                            .buttonStyle(.glass)
                            .accessibilityIdentifier("pad.simulation.phases.cancel")
                    }
                }
                if phases.isEmpty {
                    Text("No phases yet. One you add is kept here, also without a network.").foregroundStyle(.padSecondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12, alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(phases) { phase in card(phase) }
                }
                if !library.unreadable.isEmpty {
                    Label("Could not be read: \(library.unreadable.joined(separator: "; "))", systemImage: "exclamationmark.triangle")
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { ways }
                    VStack(alignment: .leading, spacing: 12) { ways }
                }
            }
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .fileImporter(isPresented: $isOpeningCIF, allowedContentTypes: [UTType(filenameExtension: "cif") ?? .plainText, .plainText], onCompletion: opened)
    }

    @ViewBuilder private var ways: some View {
        Button("Search Online\u{2026}", systemImage: "magnifyingglass") { page.item.diffractionView.isAddingPhase = true }
            .buttonStyle(.glass)
            .controlSize(.large)
            .accessibilityIdentifier("pad.simulation.phases.search")
        Button("Open CIF\u{2026}", systemImage: "folder") { isOpeningCIF = true }
            .buttonStyle(.glass)
            .controlSize(.large)
            .accessibilityIdentifier("pad.simulation.phases.cif")
    }

    private func card(_ phase: Phase) -> some View {
        let structure = phase.structure(), isInUse = page.crystal?.phaseID == phase.id
        return Button { choose(phase) } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(phase.name).font(.headline)
                    Spacer(minLength: 8)
                    if isInUse { Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityHidden(true) }
                }
                Text(PadCrystalWords.line(structure)).font(.subheadline.monospacedDigit())
                if let source = phase.source.attribution { Text(source).font(.footnote).foregroundStyle(.padSecondary) }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .padding(14)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
            .contentShape(.rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isInUse ? .isSelected : [])
        .accessibilityIdentifier("pad.simulation.phase.\(phase.name)")
    }

    private func choose(_ phase: Phase) {
        guard page.crystal?.phaseID != phase.id || DiffractionPhases.isOutdated(phase, in: page.item.diffraction) else { return page.isChoosing = false }
        DiffractionPhases.set(phase, shown: true, in: page.item.diffraction, undoManager: page.undoManager)
        page.crystalChanged()
    }

    private func opened(_ result: Result<URL, any Error>) {
        let analysis = page.item.diffraction
        page.goOn()
        switch result {
        case .success(let url):
            Task {
                do {
                    let (loaded, bytes) = try await DiffractionCIF.loadWithBytes(url)
                    choose(try DiffractionPhases.addCIF(loaded, bytes: bytes, fileName: url.lastPathComponent, to: PhaseServices.library))
                } catch {
                    analysis.crystalRefused(error.localizedDescription)
                }
            }
        case .failure(let error): analysis.crystalRefused(error.localizedDescription)
        }
    }
}

enum PadCrystalWords {
    /// "Fd-3m, a = 5.431 Å": the space group, where it is known, and the lattice.
    static func line(_ structure: CrystalStructure) -> String {
        [structure.spaceGroupType?.internationalSymbol, DiffractionPhases.latticeText(structure.cell, locale: .autoupdatingCurrent)]
            .compactMap(\.self).joined(separator: ", ")
    }
}
