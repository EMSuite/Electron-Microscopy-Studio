//
//  PlotWords.swift
//  Role: the words of a chart that its axes and its key don't hold: what VoiceOver says of it, and the name of a line across it.
//  Pixel layer: none.
//
import Charts
import ShellControls
import SwiftUI

extension View {
    /// Goes after `plotAxes`. On macOS a Chart reaches the accessibility tree as a group of its bins and drops a label or a value set on it
    /// (EMSuiteUI#68), so one element that ignores the marks carries the words.
    func spokenChart(_ name: String, _ value: String) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(value)
    }
}

extension ChartContent {
    /// The name of a vertical line, beside its upper end and never past the plot's edge: the space over the plot is the axis's name's.
    func ruleWord(_ word: String, on side: AnnotationPosition = .trailing) -> some ChartContent {
        annotation(position: side, alignment: .top, spacing: 3, overflowResolution: .init(x: .fit(to: .plot), y: .disabled)) {
            Text(word).font(PlotLook.numberFont).foregroundStyle(PlotLook.words).fixedSize()
        }
    }
}
