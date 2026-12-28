//
//  EBSDSavedWork.swift
//  Role: the Patterns room's part of the work kept with an EBSD scan (#1378): the processing where it is not the one the scan opened
//        with, the map and its grid, the colour mix, the simulation overlay, and that the scan was processed with how long it took. No
//        pattern is kept: the scan is processed again by itself when that is quick, else Process waits with its settings in place.
//        `EBSDSession.work` takes it and `EBSDSession.restore(_:)` sets it.
//

import Foundation
import TEMCore

/// The defaults are the room as the app starts it. A field added later is optional.
package nonisolated struct EBSDSavedWork: Codable, Equatable, Sendable {
    /// A Process run that took longer is not run again by itself.
    package static let quickSeconds = 10.0

    package struct Place: Codable, Equatable, Sendable {
        package var row, column: Int
        package init(row: Int, column: Int) { self.row = row; self.column = column }
        package init(_ position: EBSDPosition) { self.init(row: position.row, column: position.column) }
        package init(_ tile: VirtualBSETile) { self.init(row: tile.row, column: tile.column) }
        package var position: EBSDPosition { EBSDPosition(row: row, column: column) }
        package var tile: VirtualBSETile { VirtualBSETile(row: row, column: column) }
    }

    package struct Grid: Codable, Equatable, Sendable {
        package var rows, columns: Int
        package init(rows: Int, columns: Int) { self.rows = rows; self.columns = columns }
    }

    /// The scan map where it is not the mean. The quality maps are a pass of their own, which a pick starts: they are not named.
    package enum Map: Codable, Equatable, Sendable {
        case bse, tile(Place), mix
    }

    /// The stages' settings; nil as the scan opened (`PatternPipeline.asOpened(_:)`).
    package var pipeline: PatternPipeline?
    package var showsProcessed = false
    /// How long Process took with the settings as they are; nil when it has not run with them.
    package var processSeconds: Double?
    package var grid = Grid(rows: 5, columns: 5)
    package var map: Map?
    /// Red, green and blue; empty while none is picked.
    package var mixTiles: [Place?] = []
    package var showsTiles = false
    package var overlayIsOn = false
    package var overlay = KikuchiOverlay.Settings()

    package init() {}
}

extension EBSDSession {
    /// The room's choices as they are kept; nil while the room is as its scan opened (`choicesAtOpen`: the grid and the overlay stay
    /// from scan to scan).
    package var work: EBSDSavedWork? {
        guard let choices, choices != choicesAtOpen else { return nil }
        return choices
    }

    /// While a restored record's processed scan and colour mix are on their way back the choices name them still.
    var choices: EBSDSavedWork? {
        guard let dataset else { return nil }
        var work = EBSDSavedWork()
        if pipeline != .asOpened(dataset) { work.pipeline = pipeline }
        work.showsProcessed = patternDisplay == .processed
        if processed != nil, processedWith == pipeline { work.processSeconds = processSeconds }
        work.grid = EBSDSavedWork.Grid(rows: virtualGrid.rows, columns: virtualGrid.columns)
        switch mapChoice {
        case .bse: work.map = .bse
        case .tile(let tile): work.map = .tile(EBSDSavedWork.Place(tile))
        case .mix: work.map = .mix
        case .mean, .imageQuality, .dotProduct: work.map = nil
        }
        if mixTiles.contains(where: { $0 != nil }) { work.mixTiles = mixTiles.map { $0.map(EBSDSavedWork.Place.init) } }
        work.showsTiles = showsTiles
        work.overlayIsOn = overlayOn
        work.overlay = overlaySettings
        if let returning {
            if returning.pipeline == work.pipeline, work.processSeconds == nil {
                work.processSeconds = returning.processSeconds
                work.showsProcessed = returning.showsProcessed
            }
            if returning.map == .mix, work.map == nil { work.map = .mix }
        }
        return work
    }

    /// Sets the room, just bound to the scan `saved` was kept for, to that work. The choices stand when this returns; the returned task
    /// ends when the map is there and the scan is processed again, which it is by itself when that is quick.
    @discardableResult
    package func restore(_ saved: EBSDSavedWork) -> Task<Void, Never> {
        guard document != nil else { return Task {} }
        returning = saved
        setVirtualGrid(VirtualBSEGrid(rows: saved.grid.rows, columns: saved.grid.columns))
        // The record stays until the room is as the app starts it, whatever the scan before left in the grid and the overlay.
        choicesAtOpen = EBSDSavedWork()
        if saved.mixTiles.count == 3 {
            mixTiles = saved.mixTiles.map { $0?.tile }
            remakeMix(showing: saved.map == .mix)
        }
        switch saved.map {
        case .bse: showMap(.bse)
        case .tile(let place): showMap(.tile(place.tile))
        case .mix, nil: break
        }
        if let pipeline = saved.pipeline { setPipeline(pipeline) }
        showsTiles = saved.showsTiles
        setOverlaySettings(saved.overlay)
        setOverlayOn(saved.overlayIsOn)
        let isQuick = saved.processSeconds.map { $0 <= EBSDSavedWork.quickSeconds } ?? false
        // The one-pattern preview until then; it is what stays when the scan is not processed again.
        if saved.showsProcessed { setPatternDisplay(.processed) }
        let scan = generation
        return Task { [weak self] in
            // Process waits for the map's pass, which also makes the scan's mean.
            await self?.mapTask?.value
            await self?.meanTask?.value
            guard let self, scan == generation, returning != nil else { return }
            if saved.map == .mix, mapChoice == .mean { await setMixTile(mixTiles[2], channel: 2).value }
            if isQuick, scan == generation, returning != nil, processed == nil, pipeline == saved.pipeline ?? pipeline {
                await process().value
                if scan == generation, processed != nil, !saved.showsProcessed { setPatternDisplay(.raw) }
            }
            if scan == generation { returning = nil }
        }
    }
}
