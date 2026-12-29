//
//  EELSSavedWork.swift
//  Role: the EELS room's work on one file as it is kept (#1378): the choices of every section, the picked edges with the windows moved,
//        the references, the regions and lines, and which stages had run, each with the seconds it took. No cube, map or fitted number is
//        kept: the stages run again on the same counts when that is quick (`quickSeconds`), and wait for Run when it is not, as only
//        cheap steps run by themselves when a file opens. `EELSSession.work` takes it and `EELSSession.restore(_:)` sets it.
//

import Foundation
import ShellEDXModel
import SpectroEDX
import SpectroEELS
import TEMCore

/// The defaults are the room as a file opens: a value equal to `EELSSavedWork()` is no work.
package nonisolated struct EELSSavedWork: FileWork {
    package static let schema = 1

    /// Stages that together took longer than this are not run again by themselves.
    package static let quickSeconds = 10.0

    package struct Edge: Codable, Equatable, Sendable {
        package var element, subshell: String
        package var onsetEV: Double
        package init(_ edge: CoreLossEdge) { element = edge.element; subshell = edge.subshell; onsetEV = edge.onsetEV }
        package var edge: CoreLossEdge { CoreLossEdge(element: element, subshell: subshell, onsetEV: onsetEV) }
    }

    package struct Colour: Codable, Equatable, Sendable {
        package var red, green, blue: Double
        package init(_ colour: EDXPinColor) { red = colour.red; green = colour.green; blue = colour.blue }
        package var colour: EDXPinColor { EDXPinColor(red: red, green: green, blue: blue) }
    }

    package struct Point: Codable, Equatable, Sendable {
        package var x, y: Double
        package init(_ point: PixelPoint) { x = point.x; y = point.y }
        package var point: PixelPoint { PixelPoint(x: x, y: y) }
    }

    package struct Box: Codable, Equatable, Sendable {
        package var x0, y0, x1, y1: Int
        package init(_ rect: PixelRect) { x0 = rect.x0; y0 = rect.y0; x1 = rect.x1; y1 = rect.y1 }
        package var rect: PixelRect { PixelRect(x0: x0, y0: y0, x1: x1, y1: y1) }
    }

    package enum Shape: Codable, Equatable, Sendable {
        case rectangle(Box), ellipse(Box), polygon([Point])

        /// Nil for the shapes this room never keeps (the whole map, the 4D app's pools).
        package init?(_ region: EDXRegion) {
            switch region {
            case .rectangle(let rect): self = .rectangle(Box(rect))
            case .ellipse(let rect): self = .ellipse(Box(rect))
            case .polygon(let vertices): self = .polygon(vertices.map(Point.init))
            case .wholeMap, .pool: return nil
            }
        }

        package var region: EDXRegion {
            switch self {
            case .rectangle(let box): .rectangle(box.rect)
            case .ellipse(let box): .ellipse(box.rect)
            case .polygon(let vertices): .polygon(vertices.map(\.point))
            }
        }
    }

    package struct Region: Codable, Equatable, Sendable {
        package var id: UUID
        package var name: String
        package var number: Int
        package var colour: Colour?
        package var isVisible: Bool
        package var shape: Shape

        package init?(_ pin: EDXPin) {
            guard let shape = Shape(pin.region) else { return nil }
            id = pin.id; name = pin.name; number = pin.number; colour = pin.color.map(Colour.init); isVisible = pin.isVisible
            self.shape = shape
        }

        package var pin: EDXPin {
            EDXPin(id: id, name: name, region: shape.region, number: number, color: colour?.colour, isVisible: isVisible)
        }
    }

    package struct Line: Codable, Equatable, Sendable {
        package var id: UUID
        package var name: String
        package var number: Int
        package var colour: Colour?
        package var isVisible: Bool
        package var from, to: Point

        package init(_ line: EDXLine) {
            id = line.id; name = line.name; number = line.number; colour = line.color.map(Colour.init); isVisible = line.isVisible
            from = Point(line.from); to = Point(line.to)
        }

        package var line: EDXLine {
            EDXLine(id: id, name: name, number: number, from: from.point, to: to.point, color: colour?.colour, isVisible: isVisible)
        }
    }

    /// The numbers the next region, colour and line take, so a new region never has the name of a kept one.
    package struct Issued: Codable, Equatable, Sendable {
        package var regions = 0, colours = 0, lines = 0
        package init(regions: Int = 0, colours: Int = 0, lines: Int = 0) { self.regions = regions; self.colours = colours; self.lines = lines }
    }

    // Processing
    package var threshold = EELSThresholdChoice.estimated
    package var meanFreePath = EELSMeanFreePathChoice.none
    package var align = EELSAlignChoice()
    package var deconvolution = EELSDeconvolutionChoice.off
    package var zeroLossFWHM: Double?
    // The microscope, where typed over the file's
    package var beamEnergyKeV: Double?
    package var convergenceMrad: Double?
    package var collectionMrad: Double?
    // Edges and Fitting
    package var edges: [Edge] = []
    package var windows: [String: EELSEdgeWindows] = [:]
    /// Sorted, so the same choice is the same record.
    package var fitOnly: [String] = []
    package var model = EELSFitModel.exactNNLS
    package var background = EELSBackgroundChoice.powerLaw
    package var convolves = true
    package var fitToEV: Double?
    package var references: [EELSReference] = []
    // Drawn on the maps
    package var regions: [Region] = []
    package var selectedRegion: UUID?
    package var lines: [Line] = []
    package var selectedLine: UUID?
    package var issued = Issued()
    /// The stages whose result was on screen and made from the choices above, by `EELSStage`'s name, with the seconds each took. The
    /// thickness map is not one: the room makes it whenever a file opens.
    package var ran: [String: Double] = [:]

    package init() {}
}

extension EELSSavedWork {
    /// This work with `saved` wherever it is as a file opens. The edges with what belongs to them, and the regions and lines, whose numbers
    /// run on, are each taken whole or not at all; the stages that had run stay this work's own, since they were made from its choices.
    nonisolated func filled(from saved: EELSSavedWork) -> EELSSavedWork {
        let fresh = EELSSavedWork()
        var work = self
        func fill<Value: Equatable>(_ field: WritableKeyPath<EELSSavedWork, Value>) {
            if work[keyPath: field] == fresh[keyPath: field] { work[keyPath: field] = saved[keyPath: field] }
        }
        fill(\.threshold); fill(\.meanFreePath); fill(\.align); fill(\.deconvolution); fill(\.zeroLossFWHM)
        fill(\.beamEnergyKeV); fill(\.convergenceMrad); fill(\.collectionMrad)
        fill(\.model); fill(\.background); fill(\.convolves); fill(\.fitToEV); fill(\.references)
        if edges.isEmpty, windows.isEmpty, fitOnly.isEmpty {
            work.edges = saved.edges; work.windows = saved.windows; work.fitOnly = saved.fitOnly
        }
        if regions.isEmpty, lines.isEmpty {
            work.regions = saved.regions; work.selectedRegion = saved.selectedRegion
            work.lines = saved.lines; work.selectedLine = saved.selectedLine
            work.issued = saved.issued
        }
        return work
    }

    /// This work with `saved`, for a file closed before its record was read. Nil where one of the two would take the place of the other's edges,
    /// regions and lines, or references: there is no room open any more to see it in. No stage counts as run: with choices added, what ran is no longer theirs.
    package nonisolated func joined(with saved: EELSSavedWork) -> EELSSavedWork? {
        func hasEdges(_ work: EELSSavedWork) -> Bool { !work.edges.isEmpty || !work.windows.isEmpty || !work.fitOnly.isEmpty }
        func hasRegions(_ work: EELSSavedWork) -> Bool { !work.regions.isEmpty || !work.lines.isEmpty }
        guard !(hasEdges(self) && hasEdges(saved)), !(hasRegions(self) && hasRegions(saved)),
              references.isEmpty || saved.references.isEmpty else { return nil }
        var both = filled(from: saved)
        both.ran = [:]
        return both
    }
}
