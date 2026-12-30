//
//  ColumnExport.swift
//  Role: the files the Atom Columns step writes (#1443), the same on Mac and iPad: the columns, the distances or the strain as a CSV with its
//        methods record inside, and the step's record by itself. The texts and the record are `ColumnFormat`'s (TEMCore).
//

import Foundation
import ImagoColumns
import ShellExport
import ShellMetal
import TEMCore

/// One table of the step as a file.
package nonisolated enum ColumnTableFile: String, CaseIterable, Sendable {
    case columns, distances, strain

    /// The record's kind, and what the file is named after the image's stem.
    var exportKind: String {
        switch self {
        case .columns: "atom-columns-csv"
        case .distances: "atom-column-distances-csv"
        case .strain: "atom-column-strain-csv"
        }
    }

    /// "scan atom columns", "scan column distances", "scan column strain".
    package func baseName(of imageFileName: String) -> String {
        let what = switch self {
        case .columns: "atom columns"
        case .distances: "column distances"
        case .strain: "column strain"
        }
        return ExportSnapshot.stem(of: imageFileName) + " " + what
    }

    package var message: String {
        switch self {
        case .columns: "Each column with its position, widths and nearest neighbour"
        case .distances: "Each distance with its two ends, of the direction shown"
        case .strain: "The strain and rotation at each column, against the reference shown"
        }
    }

    /// Why there is nothing to write of `analysis` now; nil when there is.
    @MainActor package func blocker(_ analysis: ColumnAnalysis) -> String? {
        guard analysis.report != nil else { return "Find Columns in the Atom Columns step first" }
        switch self {
        case .columns: return nil
        case .distances: return analysis.currentDistances == nil ? "Show Distances in the Atom Columns step first" : nil
        case .strain: return analysis.currentStrain == nil ? "Show Strain in the Atom Columns step first" : nil
        }
    }
}

extension ExportSnapshot {
    /// `table` of the file's columns; nil while it is not there (`blocker`). A file read from nothing (a demo in memory) has no record inside.
    /// `leaveOutFileNames` names the image "source 1" in the header and in the record.
    package static func columnsCSV(_ table: ColumnTableFile, of item: OpenItem, leaveOutFileNames: Bool = false, software: String = softwareName()) -> String? {
        let analysis = item.columns
        guard let report = analysis.report, table.blocker(analysis) == nil, let image = item.session.image else { return nil }
        var distances: ColumnDistances?, strain: ColumnStrainMap?
        let text: String, fileName = leaveOutFileNames ? ExportMethods.anonymousName(0) : image.fileName
        switch table {
        case .columns: text = ColumnFormat.csv(report, fileName: fileName)
        case .distances:
            guard let shown = analysis.currentDistances else { return nil }
            distances = shown
            text = ColumnFormat.csv(shown, in: report, fileName: fileName)
        case .strain:
            guard let shown = analysis.currentStrain else { return nil }
            strain = shown
            text = ColumnFormat.csv(shown, in: report, fileName: fileName)
        }
        guard let source = imageSource(of: item, image: image, software: software) else { return text }
        let record = withMadeSteps(ColumnFormat.record(report, distances: distances, strain: strain, app: methodsApp(), source: source,
                                                       exportKind: table.exportKind), of: item)
        return (try? ExportMethods.embedding(leaveOutFileNames ? record.withoutFileNames() : record, inText: text)) ?? text
    }

    /// The record of what the step shows, for File > Export Methods Record and the figure; nil without columns.
    package static func columnsRecord(of analysis: ColumnAnalysis, source: MethodsRecord.Source, exportKind: String, drawn: [String] = []) -> MethodsRecord? {
        guard let report = analysis.report else { return nil }
        return ColumnFormat.record(report, distances: analysis.show == .distances ? analysis.currentDistances : nil,
                                   strain: analysis.show == .strain ? analysis.currentStrain : nil, app: methodsApp(), source: source,
                                   exportKind: exportKind, drawn: drawn)
    }
}

extension ColumnAnalysis {
    /// What the step shows of the columns found, for a figure of the image; nil before a search, and while what is shown is still being
    /// measured: the points a search would start from are no result.
    package var figure: ColumnFigure? {
        guard report != nil, !showsPreview, let picture else { return nil }
        let quantity: String, what: String
        switch show {
        case .columns: (quantity, what) = ("", "the fitted atom columns")
        case .distances:
            guard let shown = currentDistances else { return nil }
            (quantity, what) = (shown.kind.title, "the distances between the atom columns, coloured by length")
        case .strain:
            guard currentStrain != nil else { return nil }
            (quantity, what) = (component.title, "the strain at each atom column, in colour")
        }
        return ColumnFigure(picture, quantity: quantity, what: what, lut: Colormaps.lutRGBA(.rdbu, count: ColumnPicture.shades))
    }
}
