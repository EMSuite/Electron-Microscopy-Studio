//
//  FFTSteps.swift
//  Role: Edit > Undo in the FFT room (#1408, after #325 and #1223): what one step takes back, and what each step is called. Every control of the
//        room, its keys and the agent door make their change through the room's one recorder:
//        `analysis.steps.perform(.clearRegion, in: undoManager) { $0.setRegion(nil, committed: true) }`.
//
//  A new region or preprocess takes the spots, the filter run and the strain maps away, for they belong to the old transform. Its undo brings
//  them all back: the spots with their numbers and answers, the results from the ones kept (`FFTAnalysis.keptFilter`) or made again.
//
//  Filter and Map Strain are no steps: they add a result and take nothing away. Nor is what is looked at: the view, the selected spot, the
//  transform's display window.
//

import Foundation
import ImagoCore
import ImagoFilters
import ShellUndo
import TEMCore

extension FFTAnalysis {
    /// What a person sets in the room, and which results stood with it.
    package nonisolated struct Setup {
        /// The region last committed: a drag shows others before it ends.
        package var region: PixelCrop?
        package var preprocess: FFTPreprocess
        package var spots: SpotList
        package var finder: FFTSpotFinder.Settings
        package var maskRadius: Double
        package var maskEdge: Double
        package var filterParameters: HRTEMFilter.Parameters
        package var strainReference: FFTStrainReference
        package var made: Made

        /// What a filter run reads.
        fileprivate func readsSameForFilter(as other: Setup) -> Bool {
            region == other.region && preprocess == other.preprocess && filterParameters == other.filterParameters
        }

        /// What the strain maps read: their two reflections are the first two at an angle of the list.
        fileprivate func readsSameForStrain(as other: Setup) -> Bool {
            guard region == other.region, preprocess == other.preprocess, strainReference == other.strainReference else { return false }
            if let reflections = spots.reflections, let others = other.spots.reflections { return reflections == others }
            return spots.strainPair == other.spots.strainPair
        }
    }

    /// The scale of a picture; nil axes are in pixels.
    package nonisolated struct PictureAxes: Equatable, Sendable {
        package var x: AxisCalibration?
        package var y: AxisCalibration?

        package init(x: AxisCalibration? = nil, y: AxisCalibration? = nil) {
            self.x = Self.known(x)
            self.y = Self.known(y)
        }

        /// A damaged file can give a scale that is not a number. It is no scale, and it would differ from itself at every look.
        private static func known(_ axis: AxisCalibration?) -> AxisCalibration? {
            axis.flatMap { $0.scale.isFinite && $0.origin.isFinite ? $0 : nil }
        }
    }

    /// A picture as the room shows it: its pixels and their scale.
    package nonisolated struct Shown: Equatable, Sendable {
        package var contentVersion: Int
        package var axes: PictureAxes

        package init(contentVersion: Int, axes: PictureAxes) {
            self.contentVersion = contentVersion
            self.axes = axes
        }

        package init(_ image: CalibratedImage, contentVersion: Int) {
            self.init(contentVersion: contentVersion, axes: PictureAxes(x: image.x, y: image.y))
        }
    }

    /// The spots, with what goes with the list. An answer that came meanwhile, or another spot selected, is no change by the person; that an
    /// empty list was emptied by hand is, or the file opened again would find its spots anew.
    package nonisolated struct SpotList: Equatable {
        package var spots: [FFTSpot]
        package var selection: FFTSpot.ID?
        /// The next spot takes the number after it.
        package var lastNumber: Int
        /// The spots the search on open listed and the finder's settings then, and whether the person removed every spot (`FFTAnalysis.work`).
        package var foundOnOpen: [FFTSpot.ID]
        package var foundOnOpenWith: FFTSavedWork.Finder?
        package var wereFoundOnOpen: Bool
        package var clearedByHand: Bool
        /// The search on open had still to come, or was running. Only a step to another transform brings it back (`applied(to:)`).
        package var isFindDue: Bool
        /// The picture's rows and columns: the size of a transform without a region.
        package var pictureRows: Int
        package var pictureColumns: Int
        /// The scale the answers were measured in: after a Set Scale an undo brings the spots back and measures them again.
        package var axes: PictureAxes

        package static func == (a: SpotList, b: SpotList) -> Bool {
            a.clearedByHand == b.clearedByHand && a.spots.elementsEqual(b.spots) { $0.id == $1.id && $0.inMask == $1.inMask }
        }

        private var isMeasuring: Bool { spots.contains { if case .measuring = $0.outcome { true } else { false } } }

        /// The two reflections of the strain maps; nil while a spot is still measured, for it may be one of them.
        var reflections: [FFTStrainReflection]? {
            guard !isMeasuring, let key = spots.first?.spectrumKey, let two = FFTStrainReflection.firstTwo(of: spots, on: key) else { return nil }
            return [two.0, two.1]
        }

        /// The spots of those two, known before they are measured: until then the bin clicked says where a spot is.
        var strainPair: [FFTSpot.ID]? {
            let places = spots.enumerated().compactMap { index, spot -> FFTStrainReflection? in
                switch spot.outcome {
                case .measured(let measurement): return FFTStrainReflection(measurement, spot: index)
                case .measuring:
                    let rows = spot.spectrumKey.crop?.height ?? pictureRows, columns = spot.spectrumKey.crop?.width ?? pictureColumns
                    guard rows > 0, columns > 0 else { return nil }
                    return FFTStrainReflection(row: Double(spot.row - rows / 2) / Double(rows),
                                               column: Double(spot.col - columns / 2) / Double(columns), spot: index)
                case .refused: return nil
                }
            }
            return FFTStrainReflection.firstTwo(of: places).map { [spots[$0.0.spot].id, spots[$0.1.spot].id] }
        }

        /// The list with the answers `now` has for the spots that had none.
        func answered(by now: [FFTSpot]) -> [FFTSpot] {
            let answers = Dictionary(now.map { ($0.id, $0.outcome) }, uniquingKeysWith: { first, _ in first })
            return spots.map { spot in
                guard case .measuring = spot.outcome, let outcome = answers[spot.id] else { return spot }
                var spot = spot
                spot.outcome = outcome
                return spot
            }
        }
    }

    /// The products that take a run, and the view shown.
    package nonisolated struct Made: Equatable {
        package var isFiltered = false
        package var isStrained = false
        /// How long the filter run took, for a result that is made again.
        package var filterSeconds: Double?
        package var view = SourceView.original
    }

    /// A run that an undo or a redo ended, for what it read is no longer there.
    package nonisolated enum StoppedRun: Sendable { case filter, strain }

    /// Which results `take` has to end, and which it has to bring back.
    nonisolated struct Results {
        let endsFilter: Bool
        let endsStrain: Bool

        init(from old: Setup, to new: Setup) {
            endsFilter = !old.readsSameForFilter(as: new)
            endsStrain = !old.readsSameForStrain(as: new)
        }
    }
}

/// The parts of the room a step changed, from one setup to the other. It runs while those are as it left them.
package nonisolated struct FFTSetupChange: UndoChange {
    package typealias State = FFTAnalysis.Setup

    /// One part a step takes back as a whole.
    private struct Part {
        let isSame: (State, State) -> Bool
        let take: (inout State, State) -> Void

        init<Value: Equatable>(_ path: WritableKeyPath<State, Value>) {
            isSame = { $0[keyPath: path] == $1[keyPath: path] }
            take = { $0[keyPath: path] = $1[keyPath: path] }
        }
    }

    private static var parts: [Part] {
        [Part(\.region), Part(\.preprocess), Part(\.spots), Part(\.finder), Part(\.maskRadius), Part(\.maskEdge), Part(\.filterParameters),
         Part(\.strainReference)]
    }

    private let from: State
    private let to: State

    package init?(from: State, to: State) {
        guard Self.parts.contains(where: { !$0.isSame(from, to) }) else { return nil }
        self.from = from
        self.to = to
    }

    package func applied(to state: State) -> State? {
        var new = state
        for part in Self.parts where !part.isSame(from, to) {
            guard part.isSame(state, from) else { return nil }
            part.take(&new, to)
        }
        // On another transform the list is the step's: spots the room found by itself since belong to the transform left.
        if state.region != new.region || state.preprocess != new.preprocess { new.spots = to.spots } else { new.spots.isFindDue = state.spots.isFindDue }
        new.spots.spots = new.spots.answered(by: state.spots.spots)
        // A result made since stays while what it was made from does; otherwise there is the one that stood there before, or none.
        let results = FFTAnalysis.Results(from: state, to: new)
        if results.endsFilter {
            new.made.isFiltered = to.made.isFiltered
            new.made.filterSeconds = to.made.filterSeconds
        }
        if results.endsStrain { new.made.isStrained = to.made.isStrained }
        // The view goes back where the step changed it (a result it took away was on show) and nobody chose another since.
        if from.made.view != to.made.view, state.made.view == from.made.view { new.made.view = to.made.view }
        return new
    }
}

/// The room's steps as Edit > Undo names them; adding a spot is the Diffraction room's `.addSpot`.
package nonisolated extension UndoName {
    static let drawRegion = UndoName("Draw Region")
    static let moveRegion = UndoName("Move Region")
    static let resizeRegion = UndoName("Resize Region")
    static let changeRegion = UndoName("Change Region")
    static let clearRegion = UndoName("Clear Region")
    static let useCentredSquare = UndoName("Use Centred Square")
    static let changeWindow = UndoName("Change Window")
    static let changeSmoothing = UndoName("Change Smoothing")
    static let changeBandPass = UndoName("Change Band-Pass")

    static let findSpots = UndoName("Find Spots")
    static let putSpotInMask = UndoName("Put Spot in Mask")
    static let takeSpotOutOfMask = UndoName("Take Spot out of Mask")
    static let changeSpotFinder = UndoName("Change Spot Finder")

    static let changeMaskRadius = UndoName("Change Mask Radius")
    static let changeMaskEdge = UndoName("Change Mask Edge")
    static let changeStrainReference = UndoName("Change Strain Reference")
    static let changeFilterParameters = UndoName("Change Filter Parameters")

    /// The agent door's `set_fft` and `set_fft_spots`, which change several at once.
    static let changeFFTSettings = UndoName("Change FFT Settings")
    static let changeSpots = UndoName("Change Spots")
}

package extension FFTAnalysis {
    /// Commits `crop` as the region, as one step: a typed number, Clear Region, Use Centred Square.
    func commitRegion(_ crop: PixelCrop?, _ name: UndoName, undoManager: UndoManager?) {
        steps.perform(name, in: undoManager) { $0.setRegion(crop, committed: true) }
    }

    /// One arrow key on the region; a held one is one step.
    func nudgeRegion(to crop: PixelCrop, undoManager: UndoManager?) {
        steps.nudge(.moveRegion, in: undoManager) { $0.setRegion(crop, committed: true) }
    }

    /// One position of a drag on the picture, which `steps.endDrag()` ends: the whole drag is one step.
    func dragRegion(to crop: PixelCrop?, undoManager: UndoManager?) {
        steps.drag({ before, after in
            guard let old = before.region, let new = after.region else { return .drawRegion }
            return old.width == new.width && old.height == new.height ? .moveRegion : .resizeRegion
        }, in: undoManager) { $0.setRegion(crop, committed: false) }
    }

    func setPreprocess(_ new: FFTPreprocess, _ name: UndoName, undoManager: UndoManager?) {
        steps.perform(name, in: undoManager) { $0.setPreprocess(new) }
    }

    /// A click on the transform, or Measure at…: on a spot already there it only selects it, which is no step.
    func measureSpot(row: Int, col: Int, undoManager: UndoManager?) {
        steps.perform(.addSpot, in: undoManager) { $0.measureSpot(row: row, col: col) }
    }

    /// Removes the spots `ids`, as one step.
    func remove(_ ids: [FFTSpot.ID], undoManager: UndoManager?) {
        let count = spots.count { ids.contains($0.id) }
        guard count > 0 else { return }
        steps.perform(.remove(.spot, count: count, of: spots.count), in: undoManager) { analysis in
            if count == analysis.spots.count { analysis.removeAllSpots() } else { ids.forEach(analysis.removeSpot) }
        }
    }

    func setInMask(_ id: FFTSpot.ID, _ inMask: Bool, undoManager: UndoManager?) {
        steps.perform(inMask ? .putSpotInMask : .takeSpotOutOfMask, in: undoManager) { $0.setInMask(id, inMask) }
    }

    /// One position of the Radius or Edge slider, or a typed value: positions that follow each other are one step.
    func setMaskRadius(_ radius: Double, undoManager: UndoManager?) {
        steps.nudge(.changeMaskRadius, in: undoManager) { $0.setMask(radius: radius, edge: $0.maskEdge) }
    }

    func setMaskEdge(_ edge: Double, undoManager: UndoManager?) {
        steps.nudge(.changeMaskEdge, in: undoManager) { $0.setMask(radius: $0.maskRadius, edge: edge) }
    }
}
