//
//  NextStepLine.swift
//  Role: draws `NextStep` above the room's picture (#1347): a symbol, the sentence, and the button that goes to the step after. For a
//        finished step it is the result's header (#1348): what the numbers cover first (a menu where a region can be chosen), then the
//        numbers, and every warning below in words: two at most, a long one by its first clause, and a button that opens all of them
//        in a popover, so the picture keeps its place.
//

import ShellLayout
import SwiftUI

struct NextStepLine: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let step = appState.nextStep {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if step.kind == .running {
                        ProgressView().controlSize(.small).accessibilityHidden(true)
                    } else {
                        Image(systemName: symbol(step.kind))
                            .foregroundStyle(step.kind == .blocked ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .accessibilityHidden(true)
                    }
                    if let subject = step.subject { NextStepSubject(name: subject) }
                    Text(step.text)
                        .font(step.subject == nil ? .callout : .callout.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("nextStep.text")
                    Spacer(minLength: 8)
                    if let next = step.next {
                        Button { appState.movingRoom { appState.go(to: next) } } label: {
                            Label(next.title, systemImage: "arrow.right").frame(minHeight: LayoutPolicy.touchRowHeight).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Next: \(next.title)")
                        .accessibilityIdentifier("nextStep.go")
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: LayoutPolicy.touchRowHeight)
                if !step.warnings.isEmpty {
                    // A new result starts closed again.
                    NextStepWarnings(warnings: step.warnings).id(step.warnings)
                }
                Divider()
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
        }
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

/// The warnings: the first two, a long one by its first clause, and a button that opens every one whole.
private struct NextStepWarnings: View {
    let warnings: [String]
    @State private var showsAll = false
    private static let shown = 2

    var body: some View {
        let brief = warnings.prefix(Self.shown).map(ResultHeader.short)
        VStack(alignment: .leading, spacing: 4) {
            rows(brief)
            if brief != warnings {
                Button { showsAll = true } label: {
                    Text(warnings.count > Self.shown ? "Show All \(warnings.count)" : "Show All")
                        .frame(minHeight: LayoutPolicy.touchRowHeight).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .popover(isPresented: $showsAll, arrowEdge: .bottom) { all }
                .accessibilityIdentifier("nextStep.moreWarnings")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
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

    /// Every warning whole, as wide and as tall at most as the EELS fit's notes, scrolling beyond.
    private var all: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) { rows(warnings) }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: EELSFitNotesList.width)
        .frame(maxHeight: EELSFitNotesList.maximumHeight)
        .fixedSize(horizontal: false, vertical: true)
    }
}
