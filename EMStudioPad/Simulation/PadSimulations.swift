//
//  PadSimulations.swift
//  Role: the Simulation room's state on iPad: its items (the shared `OpenItems`, apart from the images'), one page for each simulation, the
//        ready example the library opens, and what a run asks of iPadOS.
//

import DiffractoCore
import Foundation
import Observation
import ShellLibrary
import ShellUndo
import SwiftUI
import TEMBase
import TEMCore
import TEMImages
import TEMSession
import UIKit

@Observable
final class PadSimulations: PadRoom {
    let items = OpenItems(frameReader: ImageFileReading.readFrame(_:_:), reader: ImageFileReading.read(_:))
    private var pages: [OpenItem.ID: PadSimulationPage] = [:]
    let undo = UndoAvailability()
    /// Silicon is the first.
    @ObservationIgnored private var lastNumber = 1
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored var comeForward: () -> Void = {}
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    init() {
        // An undo brings its simulation on screen: unseen, it looks like none.
        items.onStep = { [weak self] item, model, outcome in
            guard let self, let page = pages[item.id] else { return }
            items.select(item.id)
            comeForward()
            page.undone(outcome.name, of: model)
        }
        observeSystem()
        keepAwake()
    }

    // MARK: What iPadOS asks of an app that computes for minutes

    // These are the room's, not a view's: a run goes on while the window shows a file of another room.

    private func observeSystem() {
        // The GPU is not for an app out of sight. The run keeps what it has, and Continue goes on.
        observe(UIApplication.didEnterBackgroundNotification) { room in
            room.stopRuns()
            for page in room.pages.values { page.sleep() }
        }
        observe(UIApplication.willEnterForegroundNotification) { for page in $0.pages.values { page.wake() } }
        observe(UIApplication.didReceiveMemoryWarningNotification) { $0.freeMemory() }
    }

    private func observe(_ name: Notification.Name, _ body: @escaping @MainActor (PadSimulations) -> Void) {
        // The room lives as long as the app, so nothing takes these back.
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { body(self) } }
        })
    }

    /// Nobody touches the iPad during a run: it would lock, and the run would stop.
    /// Asked again at each start and end: a run begins some time after its button was pressed.
    private func keepAwake() {
        UIApplication.shared.isIdleTimerDisabled = withObservationTracking { isRunning } onChange: { [weak self] in
            Task { @MainActor in self?.keepAwake() }
        }
    }

    // MARK: The room the window sees

    /// It has no files yet: a simulation is started from the library.
    var landings: Set<FileInventory.Landing> { [] }
    var extensions: [String] { [] }
    var fileKinds: String { "" }
    var openStage: String? { nil }
    var hasPicture: Bool { page != nil }
    var fileID: UUID? { page?.id }
    func keepWork() {}

    var examples: [LibraryExample] {
        [LibraryExample(name: "Silicon", kind: "STEM simulation", picture: nil) { [weak self] in try await self?.openExample() },
         LibraryExample(name: PadSimulationPage.newName, kind: "Diffraction, HRTEM, CBED and STEM of a crystal", picture: nil) { [weak self] in try await self?.openNew() }]
    }

    func open(_ access: LibraryAccess) async throws -> LibraryOpened {
        throw PadRooms.Refusal(sentence: "A simulation is started from the examples, not from a file.")
    }

    func screen(in window: PadWindowParts) -> some View { PadSimulationScreen(room: self, window: window) }

    // MARK: Simulations

    /// The simulation on screen; nil while none is open.
    var page: PadSimulationPage? { items.selectedID.flatMap { pages[$0] } }

    /// Silicon along [0 0 1], 10 nm thick, in a corrected 200 kV probe of 20 mrad, its atoms vibrating. One that is open comes back as it is.
    func openExample() async throws {
        let page = try await open(1, on: .stem)
        guard page.item.diffraction.simulatedPhase == nil else { return }
        // Room temperature: B = 0.485 Å² at 293 K (Peng, Ren, Dudarev and Whelan, Acta Cryst. A 52, 1996, 456, table 10), σ² = B / 8π².
        page.start(with: PhaseCrystal(id: "example.silicon", name: "Silicon", structure: CrystalPresets.silicon), sigmas: [14: 0.078])
    }

    /// A simulation with no crystal yet: its first step asks for one.
    func openNew() async throws {
        lastNumber += 1
        _ = try await open(lastNumber, on: .crystal)
    }

    /// The simulation and the items that hold its pictures, as the Mac opens them.
    private func open(_ number: Int, on step: SimulationStep) async throws -> PadSimulationPage {
        let url = DemoDocuments.simulationURL(number)
        var opened: [OpenItem] = []
        do {
            for url in [DemoDocuments.hrtemURL(of: url), DemoDocuments.cbedURL(of: url), DemoDocuments.stemURL(of: url), url] { opened.append(try await read(url)) }
        } catch {
            for item in opened where pages[item.id] == nil { items.close(item.id) }
            throw error
        }
        let item = opened[3]
        items.select(item.id)
        if let page = pages[item.id] { return page }
        let page = PadSimulationPage(item: item, hrtem: opened[0], cbed: opened[1], stem: opened[2], step: step, room: self)
        pages[item.id] = page
        return page
    }

    private func read(_ url: URL) async throws -> OpenItem {
        let outcome = items.open(urls: [url])
        guard let id = outcome.opened.first ?? outcome.alreadyOpen.first else { throw CocoaError(.fileReadUnknown) }
        await items.settled()
        guard let item = items.item(id) else { throw CocoaError(.fileReadUnknown) }
        return item
    }

    func close(_ page: PadSimulationPage) {
        page.stop()
        pages[page.id] = nil
        for picture in page.pictures { items.close(picture.id) }
        items.close(page.item.id)
        if let next = pages.keys.first { items.select(next) }
        undo.refresh()
    }

    /// A run goes on while the window shows another file.
    var isRunning: Bool { pages.values.contains(where: \.isRunning) }

    func stopRuns() { for page in pages.values { page.stop() } }

    /// The potentials of stopped runs can be built again, so they go first when memory is short.
    func freeMemory() { for page in pages.values where !page.stem.isRunning { page.stem.releasePreparation() } }
}

private struct PadSimulationScreen: View {
    let room: PadSimulations
    let window: PadWindowParts

    var body: some View {
        if let page = room.page {
            PadSimulationRoom(simulations: room, page: page, frame: window.frame, export: window.export).id(page.id)
        }
    }
}
