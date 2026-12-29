//
//  NextStepLine.swift
//  Role: draws `NextStep` above the room's picture (#1347): a symbol, the sentence, and the button that goes to the step after. For a
//        finished step it is the result's header (#1348): what the numbers cover first (a menu where a region can be chosen), then the
//        numbers and the warnings in words. The line has two rows of text at any time, so the picture under it keeps its place (#1397):
//        where the words need more, the first warning stands by its first clause, and Show All opens every word in a popover.
//

import ShellLayout
import SwiftUI

struct NextStepLine: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        SteadyRow(isReserved: appState.keepsNextStepPlace) {
            if let step = appState.nextStep { NextStepRow(step: step) }
        }
    }
}

private struct NextStepRow: View {
    @Environment(AppState.self) private var appState
    let step: NextStep

    var body: some View {
        HStack(spacing: 8) {
            if step.kind == .running {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                Image(systemName: symbol(step.kind))
                    .foregroundStyle(step.kind == .blocked ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
            }
            if let subject = step.subject { NextStepSubject(name: subject) }
            NextStepWords(step: step)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let next = step.next {
                Button { appState.movingRoom { appState.go(to: next) } } label: {
                    Label(next.title, systemImage: "arrow.right").frame(minHeight: LayoutPolicy.touchRowHeight).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .accessibilityLabel("Next: \(next.title)")
                .accessibilityIdentifier("nextStep.go")
            }
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private func symbol(_ kind: NextStep.Kind) -> String {
        switch kind {
        case .todo, .running: "arrow.right.circle"
        case .blocked: "exclamationmark.circle"
        case .done: "checkmark.circle"
        }
    }
}

/// What the numbers cover: its name, or a menu of the whole map and the regions where there are any.
private struct NextStepSubject: View {
    @Environment(AppState.self) private var appState
    let name: String

    var body: some View {
        let choices = appState.nextStepSubjects
        if choices.isEmpty {
            Text(name).font(.callout.weight(.semibold)).lineLimit(1).accessibilityIdentifier("nextStep.subject")
        } else {
            Menu {
                Picker("Results of", selection: Binding(get: { appState.nextStepSubjectID }, set: { appState.selectNextStepSubject($0) })) {
                    ForEach(choices) { choice in Text(choice.name).tag(choice.id) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } label: {
                Text(ResultHeader.subjectName(name)).font(.callout.weight(.semibold)).lineLimit(1)
                    .frame(minHeight: LayoutPolicy.touchRowHeight).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.visible)
            .fixedSize()
            .accessibilityLabel("Results of")
            .accessibilityValue(name)
            .accessibilityIdentifier("nextStep.subjectMenu")
        }
    }
}

/// The sentence and its warnings: all of them where the row has room, else the sentence, the first warning by its first clause, and a button
/// that opens every word.
private struct NextStepWords: View {
    let step: NextStep
    @State private var showsAll = false

    var body: some View {
        // The row's height is given, so what fits is decided by the words and the window's width.
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 2) {
                sentence
                rows(step.warnings)
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    sentence.lineLimit(step.warnings.isEmpty ? 2 : 1)
                    rows(step.warnings.prefix(1).map(ResultHeader.short)).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { showsAll = true } label: {
                    Text(step.warnings.count > 1 ? "Show All \(step.warnings.count)" : "Show All")
                        .frame(minHeight: LayoutPolicy.touchRowHeight).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .fixedSize()
                .accessibilityHint(step.warnings.isEmpty ? "Opens the whole sentence." : "Opens the whole sentence and every warning.")
                .popover(isPresented: $showsAll, arrowEdge: .bottom) { all }
                .accessibilityIdentifier("nextStep.moreWarnings")
            }
        }
        // A new result starts closed again.
        .onChange(of: step) { showsAll = false }
    }

    private var sentence: some View {
        Text(step.text)
            .font(step.subject == nil ? .callout : .callout.monospacedDigit())
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .accessibilityIdentifier("nextStep.text")
    }

    private func rows(_ warnings: [String]) -> some View {
        ForEach(Array(warnings.enumerated()), id: \.offset) { _, warning in
            Label {
                Text(ResultHeader.sentence(warning)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            .font(.callout)
            .accessibilityIdentifier("nextStep.warning")
        }
    }

    /// Every word whole, as wide and as tall at most as the EELS fit's notes, scrolling beyond.
    private var all: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(step.text).font(.callout).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                rows(step.warnings)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: EELSFitNotesList.width)
        .frame(maxHeight: EELSFitNotesList.maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
    }
}
