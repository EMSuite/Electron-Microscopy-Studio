#if os(macOS)
//
//  NextStepLine.swift
//  Role: draws `NextStep` above the room's picture (#1347): a symbol, the sentence, and the button that goes to the step after.
//

import ShellLayout
import SwiftUI

struct NextStepLine: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        if let step = appState.nextStep {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: symbol(step.kind))
                        .foregroundStyle(step.kind == .blocked ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .accessibilityHidden(true)
                    Text(step.text)
                        .font(.callout)
                        .lineLimit(2)
                        .accessibilityIdentifier("nextStep.text")
                    Spacer(minLength: 8)
                    if let next = step.next {
                        Button { appState.movingRoom { appState.go(to: next) } } label: {
                            Label(next.title, systemImage: "arrow.right")
                        }
                        .controlSize(.large)
                        .accessibilityLabel("Next: \(next.title)")
                        .accessibilityIdentifier("nextStep.go")
                    }
                }
                .padding(.horizontal, 12)
                .frame(minHeight: LayoutPolicy.touchRowHeight)
                Divider()
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .contain)
        }
    }

    private func symbol(_ kind: NextStep.Kind) -> String {
        switch kind {
        case .todo: "arrow.right.circle"
        case .blocked: "exclamationmark.circle"
        case .done: "checkmark.circle"
        }
    }
}
#endif // os(macOS) whole file
