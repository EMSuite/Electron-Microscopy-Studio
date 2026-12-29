//
//  AgentDoorIndex.swift
//  Role: the agent door's tools for Index in the Diffraction room (#791, plan row R8). `index_pattern` presses Index (the toolbar's
//        verb) and answers at once with `get_spot_table`'s answer and indexing true; `get_spot_table` reads Index's answer (the
//        verdict, its whole line, the solutions with their zone axis, tilt off it and score, the fitted scale and
//        misfit, and the flags: tied, zone axis only, a scale or the spots changed since), the Spots table's rows and the spots marked
//        (found or clicked), or the Spots CSV's text; `set_zone_axis` types the Index section's zone axis and turn, steps to a
//        solution, tilts the drawn orientation as the Tilt tool does and flips it; `simulate_pattern` sets the Simulation section
//        (overlay, labels, double diffraction, excitation error); `get_diffraction_picture` draws the pattern shown as the room shows it, with
//        the annulus, the fitted rings, the marked spots (yellow, numbered as the table numbers them) and the simulated spots (cyan,
//        the strongest labelled with hkl), making the room's pass itself when the room has not drawn the pixels shown (#1003).
//
//        ONE SOURCE PER FACT: the answer is `DiffractionAnalysis.indexOutcome` and `indexLine`, the rows `indexSpotRows`, the CSV
//        `ExportSnapshot.diffractionSpotsCSV` (Export Spots CSV…'s, its methods record inside), the simulated spots
//        `simulatedSpots`, as the room shows them. Every change goes through the analysis'
//        intents as the controls' do (`index`, `setZoneAxis`, `setTurn`, `selectSolution`, `turnByHand` with the Tilt tool's
//        `ZoneAxisOverlay.tilted`, `flip`, `setExcitationError`, the simulation's settings, `fitScale`).
//

import CoreGraphics
import DiffractoCore
import DiffractoGeometry
import Foundation
import ImagoCore
import ShellAgentDoor
import ShellMetal
import ShellUndo
import TEMCore
import TEMSession

extension MacTEMAgentDoor {
    static let indexTools: [AgentTool] = [
        AgentTool(name: "get_spot_table", title: "Diffraction spot table",
                  summary: "Index's answer for the pattern shown and the Spots table: indexing (true while it runs), the verdict (found, "
                      + "found but poor, possible, tied, unsure, one row, not found, scale at its limit) and its whole line (fit, misfit and what to check), the "
                      + "solutions (at most five, the best first, then those the pattern cannot tell from it or, with unsure, those a stricter match "
                      + "gives instead: zone axis, degrees off it, orix quaternion, and the scale and stretch each is drawn with), the score, the fitted scale (measured |q| over |g|), the misfit, spots explained, tilt_uncertain_degrees "
                      + "(the tilt off the zone axis is uncertain by at least this; null when it is sure to 1° or no tilt was measured), scale_hint "
                      + "(twice or half the scale explains the spots: check the calibration), centre_off_px (the spots are symmetric "
                      + "about a point that far from the centre: check it), stretch (the detector stretches the pattern and the answer has it "
                      + "taken out: long axis over short, and the long axis in degrees from down the rows toward along the columns; the rows' q and d still "
                      + "have it in them), needs_room (only that stretch or a looser match gives the answer, which "
                      + "wrong crystals pass more often: never found; confirm it another way), zone_axis_only "
                      + "(clicked spots: no tilt), scale_changed, centre_changed and spots_changed (Index again), the rows (spot, hkl, R px, R mm, "
                      + "q, d, d expected, Δd/d %, phase, the dynamical intensity, laue_zone: 0 for the zero-order zone, null where it is not "
                      + "known, on a measured pattern always) and every spot marked, found (with its intensity) "
                      + "or clicked. A Simulation document's rows are its simulated spots, strongest first, as its Spots table "
                      + "lists them. With csv true, the Spots CSV as Export Spots CSV… writes it.",
                  input: .window,
                  parameters: [AgentParameter("csv", .boolean, summary: "The Spots CSV instead.")]) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            switch diffractionItem(appState) {
            case .refused(let refusal): return refusal
            case .item(let item):
                guard let image = item.session.image else { return noIndexPattern }
                if call.arguments["csv"] == "true" {
                    // A Simulation document's Export Spots CSV… writes its simulated spots (#907), as the room's Export does.
                    return .json(["csv": ExportSnapshot.diffractionSpotsCSV(item.diffraction, image: image, openItems: appState.openItems,
                                                                            simulation: DemoDocuments.isSimulation(item.url))])
                }
                return .json(spotTable(item))
            }
        },
        said(AgentTool(name: "index_pattern", title: "Index",
                       summary: "Presses Index, the Diffraction room's verb: with no spot marked it finds the spots (they become marks) "
                           + "and the crystal's full orientation; with spots marked it reads those (a clicked one gives the zone axis "
                           + "only). remove_spots true first removes every spot, so Index finds them again; fit_scale (on by default) "
                           + "fits the scale within ±3 %, off holds the room's. Answers at once with "
                           + "get_spot_table's answer and indexing true; ask get_spot_table until indexing is false. Refused, in the "
                           + "room's words, without a centre, a scale, a beam energy or a crystal.",
                       input: .window,
                       parameters: [
                           AgentParameter("remove_spots", .boolean, summary: "Remove Spots first."),
                           AgentParameter("fit_scale", .boolean, summary: "The Index section's Fit scale."),
                       ], acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            switch diffractionItem(appState) {
            case .refused(let refusal): return refusal
            case .item(let item):
                guard let image = item.session.image else { return noIndexPattern }
                let analysis = item.diffraction
                if analysis.isIndexing || analysis.isFitting {
                    return .refusal(status: 409, message: "\(analysis.isIndexing ? "Index" : "A ring fit") is running; ask again when get_spot_table says indexing false.")
                }
                if let why = analysis.indexBlocker(image: image) { return .refusal(status: 409, message: why + ".") }
                // What the call sets is one undo, Index's answer the next.
                let removesSpots = call.arguments["remove_spots"] == "true"
                analysis.steps.perform(removesSpots && !analysis.spots.isEmpty ? .removeSpots : .changeFitScale, in: appState.undoManager) { analysis in
                    if removesSpots { analysis.removeSpots() }
                    if let fit = call.arguments["fit_scale"] { analysis.fitScale = fit == "true" }
                }
                analysis.index(image: image, undoManager: appState.undoManager)
                return .json(spotTable(item))
            }
        }),
        said(AgentTool(name: "set_zone_axis", title: "Zone axis",
                       summary: "The Index section's zone axis and turn, as typed: zone_axis \"[1 1 0]\", \"1 1 0\", \"110\" or \"-1 1 0\" "
                           + "(three whole numbers, not all 0) and turn (degrees about the beam, counter-clockwise from down the rows "
                           + "toward along the columns). Either takes the simulated spots off Index's orientation. solution n draws "
                           + "Index's n-th solution (1 the best; the Index section's Solution stepper). tilt_down and tilt_across tilt "
                           + "the drawn orientation as a Tilt-tool drag that far down the rows and along the columns would (degrees), "
                           + "turn_by degrees about the beam as an ⌥ drag, and flip true turns it 180° (Flip 180°); they apply in that "
                           + "order. Answers with get_spot_table's answer and the simulation, whose place names the nearest zone axis "
                           + "and the angle off it once the orientation was set by hand.",
                       input: .window,
                       parameters: [
                           AgentParameter("zone_axis", .text, summary: "The beam direction [u v w]."),
                           AgentParameter("turn", .number(-3600...3600), summary: "The in-plane turn, degrees."),
                           AgentParameter("solution", .integer(1...PatternIndexing.solutionLimit), summary: "Index's solution to draw."),
                           AgentParameter("tilt_down", .number(-45...45), summary: "Tilt as a drag down the rows, degrees."),
                           AgentParameter("tilt_across", .number(-45...45), summary: "Tilt as a drag along the columns, degrees."),
                           AgentParameter("turn_by", .number(-360...360), summary: "Turn about the beam, degrees."),
                           AgentParameter("flip", .boolean, summary: "Flip 180°."),
                       ], acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            switch diffractionItem(appState) {
            case .refused(let refusal): return refusal
            case .item(let item):
                let analysis = item.diffraction
                var uvw: SIMD3<Int>?
                if let text = call.arguments["zone_axis"] {
                    guard let parsed = ZoneAxisText.parse(text) else {
                        return .refusal(status: 400, message: "\"\(text)\" is not a zone axis: type three whole numbers, not all 0, such as [1 1 0] or 1̄10.")
                    }
                    uvw = parsed
                }
                let solution = call.arguments["solution"].flatMap(Int.init)
                if let n = solution, !analysis.solutions.indices.contains(n - 1) {
                    return .refusal(status: 409, message: "Index has \(analysis.solutions.count) solution\(analysis.solutions.count == 1 ? "" : "s"); solution \(n) is not one.")
                }
                let down = call.arguments["tilt_down"].flatMap(Double.init) ?? 0, across = call.arguments["tilt_across"].flatMap(Double.init) ?? 0
                let by = call.arguments["turn_by"].flatMap(Double.init) ?? 0
                let turnsByHand = down != 0 || across != 0 || by != 0 || call.arguments["flip"] == "true"
                // Every refusal before anything changes: a refused call has not acted.
                if turnsByHand, uvw == nil, solution == nil, analysis.drawnOrientation == nil {
                    return .refusal(status: 409, message: "No orientation is drawn to tilt or flip: type a zone axis or Index first.")
                }
                // One call is one undo.
                let name: UndoName = if solution != nil { .changeSolution } else if uvw != nil { .changeZoneAxis }
                    else if call.arguments["turn"] != nil || by != 0 { .changeRotation } else if down != 0 || across != 0 { .tiltSpots } else { .flip }
                analysis.steps.perform(name, in: appState.undoManager) { analysis in
                    if let uvw { analysis.setZoneAxis(uvw) }
                    if let turn = call.arguments["turn"].flatMap(Double.init) { analysis.setTurn(degrees: turn) }
                    if let n = solution { analysis.selectSolution(n - 1) }
                    if down != 0 || across != 0, let base = analysis.drawnOrientation {
                        let points = SIMD2(down, across) / ZoneAxisOverlay.degreesPerPoint
                        analysis.turnByHand(to: ZoneAxisOverlay.tilted(base, drag: points))
                    }
                    if by != 0, let base = analysis.drawnOrientation { analysis.turnByHand(to: base.rotatedInPlane(by: by * .pi / 180)) }
                    if call.arguments["flip"] == "true" { analysis.flip() }
                }
                return .json(spotTable(item).merging(["simulation": simulation(item)]) { _, new in new })
            }
        }),
        said(AgentTool(name: "simulate_pattern", title: "Simulated spots",
                       summary: "The Simulation section, only those given: overlay (the crystal's kinematical spots over the pattern, at "
                           + "Index's orientation or the typed zone axis), labels (hkl on the strongest), double_diffraction (also the "
                           + "spots g₁ + g₂ adds where the crystal forbids a reflection, drawn dashed) and excitation_error (σ in Å⁻¹, "
                           + "0.02 by default; spots up to 3σ are kept; 0.001 to 1). Answers with the "
                           + "simulation: the zone axis, the turn, whether Index's orientation is drawn and the stretch it is drawn with, and the spots on the pattern "
                           + "(hkl, row, column, relative intensity, laue_zone, off_ewald_sphere) or why there are none, and laue_zone_rings, the "
                           + "radius of each outer Laue zone's ring in Å⁻¹ and whether it is on the pattern (empty means not known, not none: "
                           + "on a measured pattern, with the crystal tilted off the zone axis, and without a phase, a scale or a beam energy).",
                       input: .window,
                       parameters: [
                           AgentParameter("overlay", .boolean, summary: "Show the simulated spots."),
                           AgentParameter("labels", .boolean, summary: "Show their hkl (on: the label mode chosen, else strongest; off: none)."),
                           AgentParameter("label_mode", .choice(HKLLabelMode.allCases.map(\.rawValue)),
                                          summary: "The hkl labels pop-up: strongest (up to 16 that fit), all (every one that fits) or off."),
                           AgentParameter("double_diffraction", .boolean, summary: "Also the double-diffraction spots."),
                           AgentParameter("excitation_error", .number(0.001...1), summary: "σ of the excitation envelope, Å⁻¹."),
                       ], acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            switch diffractionItem(appState) {
            case .refused(let refusal): return refusal
            case .item(let item):
                if let overlay = call.arguments["overlay"] { item.diffraction.simulation.isShown = overlay == "true" }
                if let labels = call.arguments["labels"] { item.diffraction.simulation.showsLabels = labels == "true" }
                if let text = call.arguments["label_mode"] {
                    guard let mode = HKLLabelMode(rawValue: text) else {
                        return .refusal(status: 400, message: "label_mode is strongest, all or off.")
                    }
                    item.diffraction.simulation.labelMode = mode
                }
                // One call is one undo.
                let double = call.arguments["double_diffraction"], sigma = call.arguments["excitation_error"].flatMap(Double.init)
                let name: UndoName = double == nil ? .changeExcitationError : sigma == nil ? .changeDoubleDiffraction : .changeSimulation
                var isTaken = true
                item.diffraction.steps.perform(name, in: appState.undoManager) { analysis in
                    if let double { analysis.simulation.doubleDiffraction = double == "true" }
                    if let sigma { isTaken = analysis.setExcitationError(sigma) }
                }
                if !isTaken { return .refusal(status: 400, message: "The excitation error is a number from 0.001 to 1 Å⁻¹.") }
                return .json(["simulation": simulation(item)])
            }
        }),
        AgentTool(name: "get_diffraction_picture", title: "Diffraction picture",
                  summary: "The pattern shown now as the Diffraction room draws it (its log or linear display, colormap, window and "
                      + "gamma; a CBED pattern at the stored thickness shown), with the Ring tool's annulus as two dashed white circles, "
                      + "the fitted rings as yellow outlines with their d, the found spots as cyan rings, beside each its number in the "
                      + "Spots table (orange and dashed where Index did not explain one) and, with the overlay on, the simulated spots "
                      + "as cyan dots, the strongest labelled with their hkl, above or below where there is room.",
                  input: .windowPicture) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            switch diffractionItem(appState) {
            case .refused(let refusal): return refusal
            case .item(let item):
                guard let image = item.session.image else { return noIndexPattern }
                return diffractionPicture(item, image: image, side: pictureSide * call.scale)
            }
        },
        said(AgentTool(name: "save_diffraction", title: "Save diffraction file",
                       summary: "Writes into the Agent folder what the Diffraction room's Export writes, the same text: which "
                           + "spots_csv (Export Spots CSV…: Index's spots, or a Simulation document's simulated spots with R in px and "
                           + "mm), readout_csv (Export Readout CSV…), or png (the pattern with its marked and simulated spots, at its "
                           + "own size, as get_diffraction_picture draws it). file names it, relative to the Agent folder (the "
                           + "section's name by default). Refused, writing nothing, while the section's button is off (nothing to "
                           + "write) or when the name leads outside the folder. Changes nothing in the room.",
                       input: .window,
                       parameters: [
                           AgentParameter("which", .choice(["spots_csv", "readout_csv", "png"]), summary: "The file to write.",
                                          required: true),
                           AgentParameter("file", .text, summary: "The file to write, relative to the Agent folder."),
                       ], acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            switch diffractionItem(appState) {
            case .refused(let refusal): return refusal
            case .item(let item):
                guard let image = item.session.image else { return noIndexPattern }
                switch saveDiffraction(call.arguments["which"] ?? "", file: call.arguments["file"], item: item, image: image,
                                       openItems: appState.openItems) {
                case .written(let name): return .json(["written": name])
                case .refused(let refusal): return refusal
                }
            }
        }),
    ]

    /// `save_diffraction`: Export's file, written into the Agent folder; refused where the item is off.
    static func saveDiffraction(_ which: String, file: String?, item: OpenItem, image: CalibratedImage, openItems: OpenItems) -> Written {
        let analysis = item.diffraction
        let simulation = DemoDocuments.isSimulation(item.url)
        switch which {
        case "spots_csv":
            let empty = simulation ? SimulationEmptyState.spotRows(of: item, image: image).isEmpty : analysis.indexSpotRows.isEmpty
            guard !empty else {
                return .refused(.refusal(status: 409, message: simulation
                    ? "No simulated spots to write: show them (simulate_pattern overlay true)."
                    : "No indexed spots to write: index_pattern first."))
            }
            return writeAgentFile(ExportSnapshot.diffractionSpotsCSV(analysis, image: image, openItems: openItems, simulation: simulation),
                                  file: file, fallback: DiffractionReadoutExport.spotsBaseName(of: image.fileName) + ".csv")
        case "readout_csv":
            guard !(analysis.rings.isEmpty && analysis.spots.isEmpty) else {
                return .refused(.refusal(status: 409, message: "No rings or spots to write: fit a ring or add a spot first."))
            }
            return writeAgentFile(ExportSnapshot.diffractionCSV(analysis, image: image, openItems: openItems),
                                  file: file, fallback: DiffractionReadoutExport.baseName(of: image.fileName) + ".csv")
        case "png":
            switch diffractionPicture(item, image: image, side: max(image.width, image.height)) {
            case .png(let data):
                return writeAgentFile(data, file: file, fallback: (image.fileName as NSString).deletingPathExtension + " pattern.png")
            case .refusal(let status, let message):
                return .refused(.refusal(status: status, message: message))
            default:
                return .refused(.refusal(status: 500, message: "The picture could not be drawn."))
            }
        default:
            return .refused(.refusal(status: 400, message: "which is spots_csv, readout_csv or png."))
        }
    }

    private static let noIndexPattern = AgentToolOutput.refusal(
        status: 404, message: "No pattern is shown; open one first (open_demo with demo diffraction opens the demo Au pattern).")

    // MARK: Answers

    /// Index's answer, the Spots table's rows and the spots marked.
    static func spotTable(_ item: OpenItem) -> [String: Any] {
        let analysis = item.diffraction
        var out: [String: Any] = ["indexing": analysis.isIndexing, "fit_scale": analysis.fitScale]
        let crystal = analysis.crystal
        if let o = analysis.indexOutcome {
            let cell = crystal.structure.cell
            // The solutions the Solution stepper and set_zone_axis solution n step through (at most five), so n here is n there.
            let solutions: [[String: Any]] = PatternIndexing.solutions(o).map { solution in
                let near = solution.orientation.nearestZoneAxis(cell: cell)
                let q = solution.orientation.orixQuaternion
                return ["zone_axis": AgentJSON.orNull(near.map { [$0.uvw.x, $0.uvw.y, $0.uvw.z] }),
                        "degrees_off_zone_axis": AgentJSON.number(near.map { $0.angle * 180 / .pi }),
                        "orix_quaternion": [q.x, q.y, q.z, q.w].map { AgentJSON.number($0) },
                        "scale": AgentJSON.number(solution.scale), "stretch": stretchFacts(solution.stretch)]
            }
            var refusal: Any = NSNull()
            if case .notFound(let why) = o.verdict { refusal = why }
            var tied = 0
            if case .tied(let count) = o.verdict { tied = count }
            out["answer"] = [
                "phase": o.phase, "verdict": o.verdict.word, "line": AgentJSON.orNull(analysis.indexLine), "refusal": refusal,
                "solutions": solutions, "tied": tied, "score": AgentJSON.number(o.agreement), "scale": AgentJSON.number(o.scale),
                "misfit_percent": AgentJSON.number(o.misfitPercent), "explained": o.explained, "indexed": o.indexed,
                "tilt_uncertain_degrees": AgentJSON.number(o.wideTilt.map { $0 * 180 / .pi }), "centre_off_px": AgentJSON.number(o.centreOffset),
                "scale_hint": AgentJSON.orNull(o.scaleHint.map { hint -> [String: Any] in
                    ["factor": AgentJSON.number(hint.factor), "explained": hint.explained, "indexed": hint.indexed]
                }),
                "stretch": stretchFacts(o.stretch),
                "needs_room": o.needsRoom, "zone_axis_only": o.zoneAxisOnly, "scale_changed": analysis.indexIsStale, "spots_changed": analysis.indexSpotsChanged,
                "centre_changed": analysis.indexCentreMoved,
                "solution": analysis.solutionIndex + 1,
            ] as [String: Any]
        } else {
            out["answer"] = NSNull()
        }
        // The rows the room's Spots table lists: a Simulation document's simulated spots (#907), none while it shows no phase
        // (#1158), else Index's.
        if DemoDocuments.isSimulation(item.url) {
            let rows: [[String: Any]] = item.session.image.map { SimulationEmptyState.spotRows(of: item, image: $0).map(spotRow) } ?? []
            out["rows"] = rows
        } else {
            let rows: [[String: Any]] = item.indexSpotRows.map(spotRow)
            out["rows"] = rows
        }
        out["spots"] = analysis.spots.enumerated().map { i, s -> [String: Any] in
            ["number": i + 1, "row": AgentJSON.number(s.row), "column": AgentJSON.number(s.column),
             "found": s.intensity != nil, "intensity": AgentJSON.number(s.intensity), "refusal": AgentJSON.orNull(s.refusal)]
        }
        return out
    }

    /// A row of the Spots table, its columns as the table and the Spots CSV name them.
    static func spotRow(_ r: PatternIndexing.SpotRow) -> [String: Any] {
        ["spot": r.number, "hkl": AgentJSON.orNull(r.hkl.map { [$0.h, $0.k, $0.l] }), "r_px": AgentJSON.number(r.radiusPx),
         "r_mm": AgentJSON.number(r.radiusMM), "q_per_angstrom": AgentJSON.number(r.q), "d_angstroms": AgentJSON.number(r.d),
         "d_expected_angstroms": AgentJSON.number(r.dExpected), "delta_percent": AgentJSON.number(r.deltaPercent),
         "phase": r.phase, "laue_zone": AgentJSON.orNull(r.laueZone), "dynamical_percent": AgentJSON.number(r.dynamicalPercent)]
    }

    /// The rings of a Simulation document's outer Laue zones, on the pattern or, the first-order one, outside it.
    static func laueZoneRings(of item: OpenItem, image: CalibratedImage) -> [[String: Any]] {
        item.laueZoneRings(image: image).map {
            ["order": $0.order, "q_per_angstrom": $0.q, "radius_px": $0.radiusPixels, "on_pattern": $0.isOnPattern,
             "sentence": $0.sentence()]
        }
    }

    /// A stretch of the detector: long axis over short, and the long axis from down the rows toward along the columns.
    static func stretchFacts(_ stretch: PatternStretch?) -> Any {
        AgentJSON.orNull(stretch.map { ["ratio": AgentJSON.number($0.ratio), "axis_degrees": AgentJSON.number($0.axisRad * 180 / .pi)] as [String: Any] })
    }

    /// The Simulation section and its spots on the pattern.
    static func simulation(_ item: OpenItem) -> [String: Any] {
        let analysis = item.diffraction, settings = analysis.simulation
        var out: [String: Any] = [
            "overlay": settings.isShown, "labels": settings.showsLabels, "label_mode": settings.labelMode.rawValue,
            "zone_axis": [settings.zoneAxis.x, settings.zoneAxis.y, settings.zoneAxis.z],
            "turn_degrees": AgentJSON.number(settings.inPlaneDegrees), "from_index": settings.indexed != nil,
            "scale": AgentJSON.number(analysis.drawnScale), "stretch": stretchFacts(analysis.drawnStretch), "crystal": analysis.crystal.name,
            "double_diffraction": settings.doubleDiffraction, "excitation_error": AgentJSON.number(settings.excitationError),
            "set_by_hand": analysis.isTurnedByHand, "place": AgentJSON.orNull(analysis.orientationLine),
        ]
        guard let image = item.session.image else { return out }
        out["laue_zone_rings"] = laueZoneRings(of: item, image: image)
        switch analysis.simulatedSpots(image: image) {
        case nil:
            out["spots"] = NSNull()
        case .success(let spots)?:
            out["spots"] = spots.map { s -> [String: Any] in
                ["hkl": [s.hkl.h, s.hkl.k, s.hkl.l], "row": AgentJSON.number(s.row), "column": AgentJSON.number(s.column),
                 "relative": AgentJSON.number(s.relative), "double_diffraction": s.isDoubleDiffraction, "laue_zone": AgentJSON.orNull(s.laueZone),
                 "off_ewald_sphere": s.isOffSphere]
            }
        case .failure(let why)?:
            out["spots"] = NSNull()
            out["absence"] = why.sentence
        }
        return out
    }

    /// The room's pass for the pattern shown, at once, when the room has not drawn those pixels with Log as it is (it is off screen,
    /// or its pass is still to land): the door's picture and figure are then the pattern shown, never an earlier canvas (#1003).
    static func showPatternNow(_ item: OpenItem, image: CalibratedImage) {
        let generation = item.session.generation
        if !item.diffractionView.showsCanvas(generation: generation) {
            item.diffractionView.showNow(image: image, generation: generation, analysis: item.diffraction)
        }
    }

    /// The pattern as the room draws it now, with the marked and simulated spots, the fitted rings and the Ring tool's annulus. When
    /// the room has not drawn the pixels shown (it is off screen, or its pass for a new pattern, a CBED pattern at another thickness or
    /// a Log switch is still to land), the door makes the room's pass at once (`DiffractionViewState.showNow`), so the picture is the
    /// pattern shown with the room's display, never an earlier canvas (#1003).
    static func diffractionPicture(_ item: OpenItem, image: CalibratedImage, side: Int) -> AgentToolOutput {
        let view = item.diffractionView, analysis = item.diffraction
        guard max(image.width, image.height) <= ImageExport.maximumSide else {
            return .refusal(status: 413, message: "The pattern is larger than \(ImageExport.maximumSide) px on a side; the picture is refused.")
        }
        showPatternNow(item, image: image)
        guard let canvas = view.presentation.canvas, canvas.width == image.width, canvas.height == image.height else {
            return .refusal(status: 404, message: "The pattern is still being drawn; ask again in a moment.")
        }
        let simulated = analysis.simulation.isShown ? ((try? item.simulatedSpots(image: image)?.get()) ?? []) : []
        let labels = Dictionary(uniqueKeysWithValues: analysis.figureReadout(image: image).map { ($0.id, ExportSnapshot.figureLabel($0)) })
        let rings = analysis.rings.compactMap { ring -> DiffractionPicture.Ring? in
            guard let ellipse = ring.ellipse else { return nil }
            return DiffractionPicture.Ring(points: RingOverlay.polyline(ellipse).map { ImagePoint(x: $0.x, y: $0.y) }, label: labels[ring.id] ?? "")
        }
        let annulus = analysis.centre.flatMap { DiffractionViewState.drawsAnnulus(url: item.url) ? $0 : nil }.map {
            DiffractionPicture.Annulus(centre: ImagePoint(x: $0.column, y: $0.row), inner: view.annulusInner, outer: view.annulusOuter)
        }
        let marks = DiffractionPicture.marks(annulus: annulus, rings: rings, spots: analysis.spots,
                                             unexplained: DiffractionLegend.unexplained(in: analysis.indexSpotRows), simulated: simulated,
                                             labelMode: analysis.simulation.labelMode,
                                             centre: analysis.centre.map { ImagePoint(x: $0.column, y: $0.row) },
                                             size: (image.width, image.height))
        do {
            let rendered = try ImageExport.render(source: ExportSource(image: image, software: ExportSnapshot.provenance()),
                                                  display: ExportSnapshot.display(canvas: canvas, presentation: view.presentation),
                                                  marks: marks, options: ImageExport.Options(scaleBar: false, marks: true))
            return .png(smaller(rendered.png, side: side) ?? rendered.png)
        } catch {
            return .refusal(status: 500, message: "The picture could not be drawn: \(error.localizedDescription)")
        }
    }
}

/// The Diffraction picture's marks, in the room's order: the simulated spots under the measured marks, then the annulus, the fitted
/// rings and the marked spots, so a measured spot reads on top. Pure.
nonisolated enum DiffractionPicture {
    /// A fitted ring as the room draws it: its ellipse as a polyline (image pixels, x the column) and its d label.
    nonisolated struct Ring: Equatable, Sendable {
        let points: [ImagePoint]
        let label: String
    }

    /// The Ring tool's annulus about the pattern's centre, radii in pixels.
    nonisolated struct Annulus: Equatable, Sendable {
        let centre: ImagePoint
        let inner: Double
        let outer: Double
    }

    /// The points of each annulus edge.
    static let annulusPoints = 128

    /// Simulated spots as cyan dots, the hkl on those the room's `hkl labels` mode places, where it places them (#1053:
    /// `HKLLabelPlacement` in the points of a picture of `size` pixels, so each stands whole inside it and none covers another word, a mark or
    /// the centre at `centre`); the annulus' two edges dashed white; each fitted ring as a yellow outline with its d; then each found spot
    /// with a centre as a ring numbered as the readout and the Spots table number it, cyan, or orange and dashed for those of
    /// `unexplained`. Without a `size` a pixel is a point and the picture has no edge.
    static func marks(annulus: Annulus? = nil, rings: [Ring] = [], spots: [MeasuredSpot], unexplained: Set<UUID> = [],
                      simulated: [ZoneAxisOverlay.Spot], labelMode: HKLLabelMode, centre: ImagePoint? = nil,
                      size: (width: Int, height: Int)? = nil) -> [ImageExport.Mark] {
        let pointsPerPixel = size.map { 1 / Double(ScaleBarMath.overlayScale(width: $0.width, height: $0.height)) } ?? 1
        func place(_ p: ImagePoint) -> SIMD2<Double> { SIMD2(p.x, p.y) * pointsPerPixel }
        let outlines = rings.map { ImageExport.Mark(kind: .ring, points: $0.points, width: 1, label: $0.label) }
        var found: [HKLLabelPlacement.FoundRing] = [], measured: [ImageExport.Mark] = []
        for (i, spot) in spots.enumerated() {
            guard let row = spot.row, let column = spot.column else { continue }
            let kind: ImageExport.MarkKind = unexplained.contains(spot.id) ? .unexplainedSpot : .foundSpot, at = ImagePoint(x: column, y: row)
            found.append(HKLLabelPlacement.FoundRing(centre: place(at), radius: ImageExport.spotReach(kind), isExplained: kind == .foundSpot))
            measured.append(ImageExport.Mark(kind: kind, points: [at], width: 1, label: "\(i + 1)"))
        }
        // A ring's d stands where the export puts it. The hkl keep clear of it and of the marks, and the numbers then take what room is left.
        let picture = size.map { SIMD2(Double($0.width), Double($0.height)) * pointsPerPixel }
        func plate(_ mark: ImageExport.Mark) -> CGRect? { size.flatMap { ImageExport.labelPlate(mark, width: $0.width, height: $0.height) } }
        var words: [HKLLabelPlacement.Box] = outlines.compactMap(plate).map { d in
            // A pixel's centre is drawn half a pixel in.
            (low: place(ImagePoint(x: Double(d.minX) - 0.5, y: Double(d.minY) - 0.5)), high: place(ImagePoint(x: Double(d.maxX) - 0.5, y: Double(d.maxY) - 0.5)))
        }
        var circles: [HKLLabelPlacement.Circle] = []
        if let annulus {
            circles = [annulus.inner, annulus.outer].map { HKLLabelPlacement.Circle(centre: place(annulus.centre), radius: $0 * pointsPerPixel) }
        }
        let dotReach = ImageExport.spotReach(.simulatedSpot)
        let placed = HKLLabelPlacement.place(
            simulated, mode: labelMode, point: { place(ImagePoint(x: $0.column, y: $0.row)) }, radius: { _ in dotReach }, beam: centre.map(place),
            found: found, circles: circles, taken: words, picture: picture)
        words += placed.map { (low: $0.low, high: $0.high) }
        if let picture {
            let sizes = measured.map { mark -> SIMD2<Double> in
                var number = mark
                number.labelCentre = mark.points[0]
                return plate(number).map { SIMD2(Double($0.width), Double($0.height)) * pointsPerPixel } ?? .zero
            }
            let dots = simulated.map { (centre: place(ImagePoint(x: $0.column, y: $0.row)), radius: dotReach) }
            for (i, box) in HKLLabelPlacement.placeNumbers(of: found, sizes: sizes, dots: dots, taken: words, picture: picture).enumerated() {
                let middle = (box.low + box.high) / 2 / pointsPerPixel
                measured[i].labelCentre = ImagePoint(x: middle.x, y: middle.y)
            }
        }
        let places = Dictionary(placed.map { ($0.spot.hkl, $0.middle / pointsPerPixel) }, uniquingKeysWith: { first, _ in first })
        var out = simulated.map { s in
            ImageExport.Mark(kind: .simulatedSpot, points: [ImagePoint(x: s.column, y: s.row)], width: 1,
                             label: places[s.hkl] == nil ? "" : s.label, labelCentre: places[s.hkl].map { ImagePoint(x: $0.x, y: $0.y) })
        }
        if let annulus {
            for radius in [annulus.inner, annulus.outer] {
                let points = (0 ..< annulusPoints).map { i -> ImagePoint in
                    let phi = 2 * Double.pi * Double(i) / Double(annulusPoints)
                    return ImagePoint(x: annulus.centre.x + radius * cos(phi), y: annulus.centre.y + radius * sin(phi))
                }
                out.append(ImageExport.Mark(kind: .annulus, points: points, width: 1, label: ""))
            }
        }
        return out + outlines + measured
    }
}
