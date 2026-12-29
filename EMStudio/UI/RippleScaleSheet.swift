//
//  RippleScaleSheet.swift
//  Role: the question File > Open asks for a Ripple map without an energy scale (#1403): energy per channel, energy of the first channel and
//        beam energy, typed or filled in from a spectrum of the same measurement; the beam energy alone when the map states its energies. The range the channels then cover stands under them, so
//        that a slip shows before the map opens. Built as the report sheet is (`ResultsReportSheet`): a grouped form over the two buttons.
//

import ShellLayout
import SwiftUI
import TEMCore
import UniformTypeIdentifiers

struct RippleScaleSheet: View {
    @Bindable var question: RippleScaleQuestion
    @State private var choosesSpectrum = false

    private var answer: RippleOpening.Answer? { if case .success(let answer) = question.answer { answer } else { nil } }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    if question.asksForEnergies {
                        field("Energy per channel", unit: "eV", text: $question.perChannel, prompt: "10", id: "perChannel")
                        field("Energy of the first channel", unit: "eV", text: $question.firstChannel, prompt: "0", id: "firstChannel")
                    }
                    field("Beam energy", unit: "kV", text: $question.beam, prompt: "15", id: "beam")
                    if question.asksForEnergies {
                        LabeledContent("Channels cover", value: question.range ?? "–")
                            .accessibilityIdentifier("ripple.scale.range")
                    }
                } header: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(RippleOpening.askTitle(names: question.maps.map(\.name), energies: question.asksForEnergies))
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(RippleOpening.askDetail(energies: question.asksForEnergies))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .textCase(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                } footer: {
                    if let problem = question.problem {
                        Label(problem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("ripple.scale.problem")
                    } else if let hint = question.hint {
                        Text(hint)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if question.asksForEnergies {
                    Button("Take from a Spectrum…") { choosesSpectrum = true }
                        .help("Fill in the scale and the beam energy of a spectrum (.msa) of the same measurement")
                        .accessibilityIdentifier("ripple.scale.spectrum")
                }
                Spacer()
                Button("Don’t Open", role: .cancel) { question.finish(nil) }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("ripple.scale.cancel")
                Button("Open") { question.finish(answer) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(answer == nil)
                    .accessibilityIdentifier("ripple.scale.open")
            }
            .controlSize(.large)
            .padding()
        }
        .frame(width: LayoutPolicy.readableWidth)
        .fileImporter(isPresented: $choosesSpectrum, allowedContentTypes: UTType.openable(["msa"])) { result in
            switch result {
            case .success(let url): question.take(spectrum: url)
            case .failure(let error): question.refused(error)
            }
        }
        // However the sheet went: the Open that waits is told.
        .onDisappear { question.finish(nil) }
    }

    private func field(_ title: String, unit: String, text: Binding<String>, prompt: String, id: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                TextField(title, text: text, prompt: Text(prompt))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .accessibilityIdentifier("ripple.scale." + id)
                Text(unit).foregroundStyle(.secondary)
            }
        }
    }
}

/// The sheet's host, on the window's column. The question ends the sheet, never the sheet the question: one that follows takes its place in the
/// same sheet (`askRippleScales`), and the end of the first cannot close it.
struct RippleScaleHost: ViewModifier {
    @Environment(AppState.self) private var appState

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { appState.rippleScaleQuestion != nil }, set: { _ in })) {
            if let question = appState.rippleScaleQuestion { RippleScaleSheet(question: question).id(question.id) }
        }
    }
}
