//
//  AgentDoorImage.swift
//  Role: the agent door's tools for the Image room (#558). `get_image_room` reads the room for the file shown: its stack and frame,
//        the measuring tool, the marks with their values as the Measure section words them, the SEM rows and vendor fields, and the
//        Particles section (settings, region, the last Show Objects' counts, sizes and density). `get_particles` gives the object
//        table (a page of it) or Particles CSV…'s text; `get_profile` a profile mark's samples as Export Profile… writes them.
//        `set_image_room` sets the tool, the image shown of a file of several, the stack's frame and its held contrast;
//        `set_marks` adds, selects and removes marks and sets a profile's width; `set_particles` sets the Particles section and presses Show Objects or Hide.
//
//        ONE SOURCE PER FACT: a mark's value is `MarkFormat.value`, the row's own text; the SEM rows are `SEMRows.rows`; the counts,
//        sizes and density lines are `ParticleFormat`'s; the CSVs are `ParticleFormat.csv` and `ProfileCSV.text`, what the exports
//        write. A mark goes through `ImageMeasurements.add` as the pane's drag does (`MarkMaking`), a removal through `MarkUndo.remove`,
//        a width through `MarkEdits.setWidth`; a frame through `OpenItems.showFrame` and `stepFrame`, as the slider and the steps.
//

import Foundation
import ImagoCore
import ShellAgentDoor
import TEMCore
import TEMSession

extension MacTEMAgentDoor {
    static let imageTools: [AgentTool] = [
        AgentTool(name: "get_image_room", title: "Image room",
                  summary: "What the Image room holds for the file shown: its size and calibration, the images of a "
                      + "file of several (a Velox file's detectors) and those not read, the stack's frame, the measuring "
                      + "tool, the marks (numbered from 1, each with its points in image pixels and its value as the Measure section "
                      + "words it), the databar found and whether it is left out, an SEM file's rows and vendor fields, and the Particles section: every setting (in set_particles' "
                      + "names), the region, the image's raw range, the last Show Objects' counts, sizes and areal density, and for an image the app made (a series' sum, an edited copy) what it is made of.",
                  input: .window) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let item = appState.openItems.selected, item.session.image != nil else { return noImage }
            return .json(imageRoom(appState, item))
        },
        AgentTool(name: "get_particles", title: "Particle objects",
                  summary: "After Show Objects: the object table (a page of it, by number or largest first; counted_only as the table's "
                      + "switch), or with csv true the CSV Particles CSV… writes, its provenance lines first.",
                  input: .window,
                  parameters: [
                      AgentParameter("first", .integer(1...10_000_000), summary: "The first row, from 1. Default 1."),
                      AgentParameter("count", .integer(1...10_000), summary: "Rows to give. Default 100."),
                      AgentParameter("sort", .choice(["number", "area"]), summary: "number (the default) or area, largest first."),
                      AgentParameter("counted_only", .boolean, summary: "Only the counted objects, as the table's switch."),
                      AgentParameter("csv", .boolean, summary: "The whole CSV instead of rows."),
                  ]) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let item = appState.openItems.selected, let image = item.session.image else { return noImage }
            guard let report = item.particles.report else {
                return .refusal(status: 404, message: "No objects yet: Show Objects first (set_particles with show true).")
            }
            let scale = ParticleCompute.scale(of: image)
            if call.arguments["csv"] == "true" {
                return .json(["csv": ParticleFormat.csv(report, scale: scale, fileName: image.fileName), "current": item.particles.isCurrent])
            }
            var rows = report.objects.map { ParticleRow($0, scale: scale) }
            if call.arguments["counted_only"] == "true" { rows = rows.filter(\.counted) }
            if call.arguments["sort"] == "area" { rows.sort { $0.area != $1.area ? $0.area > $1.area : $0.id < $1.id } }
            let first = max((call.arguments["first"].flatMap(Int.init) ?? 1) - 1, 0)
            let count = call.arguments["count"].flatMap(Int.init) ?? 100
            let page = rows.dropFirst(first).prefix(count)
            return .json([
                "unit": scale.unit, "rows": rows.count, "first": first + 1, "current": item.particles.isCurrent,
                "objects": page.map { r in
                    ["number": Int(r.id), "counted": r.counted, "note": r.note, "length": AgentJSON.number(r.length),
                     "width": AgentJSON.number(r.width), "angle_degrees": AgentJSON.number(r.angle), "area": AgentJSON.number(r.area)] as [String: Any]
                },
            ])
        },
        AgentTool(name: "get_profile", title: "Line profile",
                  summary: "A profile mark's samples as Export Profile… writes them (CSV, provenance lines first): the selected mark, "
                      + "or the mark numbered.",
                  input: .window,
                  parameters: [AgentParameter("mark", .integer(1...100_000), summary: "The mark's number, as get_image_room lists it.")]) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let item = appState.openItems.selected, let image = item.session.image else { return noImage }
            let measurements = item.measurements
            let picked: ImageMark?
            if let n = call.arguments["mark"].flatMap(Int.init) {
                guard measurements.marks.indices.contains(n - 1) else { return noMark(n, measurements) }
                picked = measurements.marks[n - 1]
            } else {
                picked = measurements.mark(measurements.selection)
            }
            guard let mark = picked, mark.kind == .profile, let profile = measurements.profiles[mark.id], mark.points.count == 2 else {
                return .refusal(status: 409, message: "That is not a profile mark; give the number of one (get_image_room lists the marks).")
            }
            guard let text = ProfileCSV.text(profile, start: mark.points[0], end: mark.points[1],
                                             source: ExportSource(image: image, software: ExportSnapshot.provenance()),
                                             shown: ExportSnapshot.shownPositions(of: profile, x: image.x, y: image.y)) else {
                return .refusal(status: 409, message: "The profile has no samples.")
            }
            return .json(["mark": (measurements.marks.firstIndex { $0.id == mark.id } ?? 0) + 1, "samples": profile.samples.count, "csv": text])
        },
        said(AgentTool(name: "set_image_room", title: "Image room settings",
                       summary: "The Measure section's tool (pan, distance, angle, profile: what a drag on the picture draws for the "
                           + "person; an agent adds marks with set_marks), image (which image of a file of several is shown), a stack's Stack section: frame (from 1), step (next or "
                           + "previous, as the arrows), hold_contrast (Same contrast for every frame), contrast (the Display section's Contrast), databar (the Calibration section's Databar switch: true leaves the databar out of every measurement, false measures the image with it; get_image_room's databar says changing until the picture is made), and the Calibration section's Set "
                           + "Scale (scale_pixels, scale_length and scale_unit together: a line of that many pixels spans that length; "
                           + "get_image_room's calibration_source then reads Set by hand) and use_file_calibration. Only those given.",
                       input: .window,
                       parameters: [
                           AgentParameter("tool", .choice(ImageRoomTools.Tool.allCases.map(\.rawValue)), summary: "The measuring tool."),
                           AgentParameter("image", .text, summary: "The image to show of a file of several, by name as get_image_room lists "
                                              + "them (a Velox file's detectors). Asked before the other settings."),
                           AgentParameter("frame", .integer(1...1_000_000), summary: "The stack's frame to show, from 1."),
                           AgentParameter("step", .choice(["next", "previous"]), summary: "One frame on or back."),
                           AgentParameter("hold_contrast", .boolean, summary: "true keeps this frame's contrast window for every frame; "
                                              + "false lets go of a window held or set by hand, back to auto or to the full range asked for before it."),
                           AgentParameter("contrast", .choice(["auto", "full_range"]),
                                          summary: "auto leaves out the darkest and brightest half percent of the pixels (a render and a simulated image have no "
                                              + "outliers to leave out: auto is their full range); full_range shows every value. It changes the picture, no number."),
                           AgentParameter("databar", .boolean, summary: "true leaves the databar out, false keeps it in the image."),
                           AgentParameter("scale_pixels", .number(1e-6...1e9),
                                          summary: "Set Scale: the length in image pixels of a line over a known length (with scale_length and scale_unit)."),
                           AgentParameter("scale_length", .number(1e-12...1e12), summary: "Set Scale: the length that line is known to span."),
                           AgentParameter("scale_unit", .choice(HandScale.units), summary: "Set Scale: the unit of scale_length."),
                           AgentParameter("use_file_calibration", .boolean, summary: "true takes a scale set by hand back (Use the File's Calibration)."),
                       ], acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard var item = appState.openItems.selected, item.session.image != nil else { return noImage }
            let a = call.arguments
            // The Images section's Detector menu. An image not in memory is read first: the answer says loading, the other settings wait.
            if let name = a["image"] {
                let images = appState.openItems.images(ofFileOf: item)
                guard let other = images.first(where: { $0.part?.name == name }) else {
                    let names = images.compactMap { $0.part?.name }
                    return .refusal(status: 404, message: names.isEmpty ? "This file holds one image."
                        : "The file holds no image named \(name); it holds \(names.joined(separator: ", ")).")
                }
                appState.openItems.select(other.id)
                item = other
                if item.session.image == nil {
                    appState.openItems.restoreSelected()
                    return .json(imageRoom(appState, item))
                }
            }
            // Set Scale, through `OpenItem.setScale`, the call Apply makes; all three or none.
            if a["scale_pixels"] != nil || a["scale_length"] != nil || a["scale_unit"] != nil {
                guard let pixels = a["scale_pixels"].flatMap(Double.init), let length = a["scale_length"].flatMap(Double.init),
                      let unit = a["scale_unit"], let scale = HandScale(pixels: pixels, length: length, unit: unit) else {
                    return .refusal(status: 400, message: "Set Scale takes scale_pixels, scale_length (both above zero) and scale_unit "
                                    + "(\(HandScale.units.joined(separator: ", "))) together.")
                }
                if let refusal = ScaleUndo.set(scale, on: item, appState: appState, undoManager: nil) {
                    return .refusal(status: 409, message: "The scale was not set: \(refusal.reason).")
                }
            }
            if a["use_file_calibration"] == "true" { _ = ScaleUndo.set(nil, on: item, appState: appState, undoManager: nil) }
            if a["frame"] != nil || a["step"] != nil || a["hold_contrast"] != nil {
                guard let stack = item.stack else { return .refusal(status: 409, message: "This file is one image, not a stack.") }
                if let frame = a["frame"].flatMap(Int.init) {
                    guard frame <= stack.frameCount else {
                        return .refusal(status: 400, message: "The stack has frames 1 to \(stack.frameCount).")
                    }
                }
            }
            if let leaveOut = a["databar"].map({ $0 == "true" }) {
                guard item.databarCut != nil else { return .refusal(status: 409, message: "No databar was found on this image.") }
                if leaveOut, let refusal = item.databarRefusal { return .refusal(status: 409, message: refusal) }
                item.setKeepsDatabar(!leaveOut)
            }
            if let tool = a["tool"].flatMap(ImageRoomTools.Tool.init(rawValue:)) { appState.imageRoomTools.tool = tool }
            if let frame = a["frame"].flatMap(Int.init) { appState.openItems.slideFrame(item, to: frame - 1) }
            if let step = a["step"] { appState.openItems.stepFrame(item, by: step == "next" ? 1 : -1) }
            // The contrast asked for first, then the hold: `hold_contrast: true` holds that window, and `false` lets go only of a window
            // that is held or set by hand, so it never undoes the `contrast` beside it.
            if let contrast = a["contrast"] {
                if contrast == "auto" { item.presentation.resetWindow() } else { item.presentation.showFullRange() }
            }
            if let hold = a["hold_contrast"] {
                if hold == "true" { item.presentation.holdCurrentRange() } else { item.presentation.releaseRange() }
            }
            return .json(imageRoom(appState, item))
        }),
        said(AgentTool(name: "set_marks", title: "Image marks",
                       summary: "The Measure section's marks on the file shown. add (distance, angle or profile) with points "
                           + "\"x0 y0 x1 y1\" in image pixels (an angle's three: A, the vertex, C) adds a mark as a drag does, "
                           + "selected; select picks a mark by number; remove takes a number, several (\"2, 3\") or all; width sets the "
                           + "selected profile's width in pixels. The record can refuse an add or a width; the refusal is get_window's error.",
                       input: .window,
                       parameters: [
                           AgentParameter("add", .choice(ImageMark.Kind.allCases.map(\.rawValue)), summary: "The kind of mark to add."),
                           AgentParameter("points", .text, summary: "With add: x y pairs in image pixels, e.g. \"10 20 200 20\"."),
                           AgentParameter("select", .integer(1...100_000), summary: "The mark to select, by number."),
                           AgentParameter("remove", .text, summary: "Mark numbers to remove, e.g. \"2\" or \"2, 3\", or all."),
                           AgentParameter("width", .integer(1...ImageMeasurements.maximumWidth), summary: "The selected profile's width, px."),
                       ], acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let item = appState.openItems.selected, let image = item.session.image else { return noImage }
            if let refusal = applyMarks(call.arguments, item: item, image: image, appState: appState) { return refusal }
            return .json(imageRoom(appState, item))
        }),
        said(AgentTool(name: "set_particles", title: "Particles settings",
                       summary: "The Image room's Particles section, only those given: polarity (automatic, bright or dark objects), "
                           + "method (automatic: what stands above the image's noise; manual or otsu: a level), threshold (the Level slider's raw "
                           + "intensity, manual only), sigma (smoothing, px), uneven_background and leave_out_weaker (automatic only), "
                           + "connectivity (4 or 8), minimum_area (px²), split_touching (Split touching particles) with split_at (necks, or centres with centre_distance, px, the smallest distance between two), leave_out_edge (Leave out edge particles), region (\"x y width height\" in image pixels, as Draw Region) "
                           + "or whole_image, tint_mask; show true presses Show Objects (answers at once; get_image_room says "
                           + "computing), hide true hides the objects; select picks an object by number as the table does, 0 none.",
                       input: .window,
                       parameters: [
                           AgentParameter("polarity", .choice(ParticleSettings.Polarity.allCases.map(\.rawValue)), summary: "Bright or dark objects; automatic reads it from the image."),
                           AgentParameter("method", .choice(ParticleSettings.Method.allCases.map(\.rawValue)), summary: "How objects are told from the background."),
                           AgentParameter("threshold", .number(-1e30...1e30), summary: "The level in the image's raw intensity; given without a method it sets manual."),
                           AgentParameter("sigma", .number(0...1_000), summary: "Gaussian smoothing first, px; 0 none, or with automatic the one that suits the image."),
                           AgentParameter("uneven_background", .boolean, summary: "Automatic: level a slope or shading first."),
                           AgentParameter("leave_out_weaker", .boolean, summary: "Automatic: leave out what is under half as high as the typical object."),
                           AgentParameter("connectivity", .choice(["4", "8"]), summary: "4- or 8-connected objects."),
                           AgentParameter("minimum_area", .integer(1...100_000), summary: "Smaller objects are removed, px²."),
                           AgentParameter("split_touching", .boolean, summary: "Part particles that touch; on by default."),
                           AgentParameter("split_at", .choice(ParticleSettings.Split.allCases.map(\.rawValue)),
                                          summary: "Where: at necks (a long particle stays whole), or one for each centre."),
                           AgentParameter("centre_distance", .integer(1...ParticleAnalysis.largestCentreDistance),
                                          summary: "The smallest distance between two centres, px; given without split_at it sets centres."),
                           AgentParameter("leave_out_edge", .boolean, summary: "Leave out the particles cut by the edge."),
                           AgentParameter("region", .text, summary: "The region to analyse: \"x y width height\" in image pixels."),
                           AgentParameter("whole_image", .boolean, summary: "Analyse the whole image again (clears the region)."),
                           AgentParameter("tint_mask", .boolean, summary: "Tint the pixels taken for objects while editing."),
                           AgentParameter("show", .boolean, summary: "Show Objects: find, count and outline the objects."),
                           AgentParameter("hide", .boolean, summary: "Hide the objects' outlines."),
                           AgentParameter("select", .integer(0...10_000_000), summary: "The object to outline heavier, by its number in the last table read; "
                               + "0 none. Not in a call that changes settings, whose objects have other numbers."),
                       ], acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let item = appState.openItems.selected, let image = item.session.image else { return noImage }
            if let refusal = applyParticles(call.arguments, item: item, image: image, rawRange: item.presentation.canvas?.rawRange,
                                             undoManager: appState.undoManager) {
                return refusal
            }
            return .json(imageRoom(appState, item))
        }),
    ]

    private static let noImage = AgentToolOutput.refusal(
        status: 404, message: "No image is shown; open one first (open_demo with demo lattice opens the demo lattice image).")

    private static func noMark(_ n: Int, _ measurements: ImageMeasurements) -> AgentToolOutput {
        .refusal(status: 404, message: measurements.marks.isEmpty
            ? "There is no mark \(n): the file has no marks."
            : "There is no mark \(n); the file has marks 1 to \(measurements.marks.count).")
    }

    private static let imagePoint = Locale(identifier: "en_US_POSIX")

    // MARK: Answers

    static func imageRoom(_ appState: AppState, _ item: OpenItem) -> [String: Any] {
        let image = item.session.imageOrBlank
        var answer: [String: Any] = [
            "file_name": item.url.lastPathComponent,
            "width": image.width, "height": image.height,
            "x_calibration": calibration(image.x), "y_calibration": calibration(image.y),
            "calibration_source": ImageInfoFormat.calibrationSource(image, hand: item.session.handScale,
                                                                    semSource: item.session.sem?.pixelSizeSource, made: item.made),
            "scale_file_note": AgentJSON.orNull(ImageInfoFormat.closedScaleFile(item.closedScaleFile, image: image)),
            "hand_scale": AgentJSON.orNull(item.session.handScale.map { scale in
                ["pixels": AgentJSON.number(scale.pixels), "length": AgentJSON.number(scale.length), "unit": scale.unit,
                 "per_pixel": AgentJSON.number(scale.perPixel), "sentence": scale.sentence] as [String: Any]
            }),
            "tool": appState.imageRoomTools.tool.rawValue,
            "marks": marks(item.measurements, image: image),
            "selected_mark": AgentJSON.orNull(item.measurements.marks.firstIndex { $0.id == item.measurements.selection }.map { $0 + 1 }),
            "particles": particles(item, image: image),
            "loading": item.session.isLoading,
            "contrast": contrast(item.presentation),
            "databar": AgentJSON.orNull(item.databarCut.map { bar in
                ["rows": bar.rows, "edge": bar.edge.rawValue, "found_from": bar.source.rawValue,
                 "left_out": item.databarRowsLeftOut > 0, "changing": item.isChangingDatabar,
                 "note": bar.note(leftOut: !item.keepsDatabar)] as [String: Any]
            }),
        ]
        answer["images"] = appState.openItems.images(ofFileOf: item).compactMap { image in
            image.part.map { ["name": $0.name, "shown": image === item] as [String: Any] }
        }
        answer["images_not_read"] = AgentJSON.orNull(item.notRead)
        answer["made"] = AgentJSON.orNull(madeImage(item))
        answer["editing"] = appState.imageRoomTools.editsRunning > 0 || item.made?.edits.isWorking == true
        answer["edit_refusal"] = AgentJSON.orNull(appState.editRefusal(on: item))
        if let stack = item.stack {
            answer["stack"] = [
                "frames": stack.frameCount, "frame": item.frame + 1, "asked_for": item.requestedFrame + 1,
                "failed_frame": AgentJSON.orNull(item.failedFrame.map { $0 + 1 }), "frame_failure": AgentJSON.orNull(item.frameFailure),
                "hold_contrast": item.presentation.contrast == .own,
            ] as [String: Any]
        } else {
            answer["stack"] = NSNull()
        }
        if let sem = item.session.sem {
            let hidden = UserDefaults.standard.object(forKey: SEMImageSettings.cropDatabarKey) as? Bool ?? SEMImageSettings.cropDatabarDefault
            answer["sem"] = [
                "rows": SEMRows.rows(sem, locale: imagePoint).map { r in
                    ["id": r.id, "label": r.label, "value": r.value, "note": AgentJSON.orNull(r.note)] as [String: Any]
                },
                "vendor_fields": sem.rawFields.map { ["key": $0.key, "value": $0.value] },
                "databar_rows": AgentJSON.orNull(sem.databarRows),
                "databar_note": AgentJSON.orNull((item.databarRowsLeftOut > 0 ? sem.databarRows : nil).map { SEMDatabarNote.note(rows: $0, hidden: hidden) }),
            ] as [String: Any]
        } else {
            answer["sem"] = NSNull()
        }
        return answer
    }

    /// The Display section's contrast: where the window comes from (auto, full_range or by_hand) and its two edges in raw values.
    private static func contrast(_ presentation: ImagePresentation) -> [String: Any] {
        let mode = switch presentation.contrast {
        case .automatic: "auto"
        case .fullRange: "full_range"
        case .own: "by_hand"
        }
        let range = presentation.canvas?.rawRange
        return ["mode": mode, "low": AgentJSON.number(presentation.windowLow ?? range?.lowerBound),
                "high": AgentJSON.number(presentation.windowHigh ?? range?.upperBound)]
    }

    private static func marks(_ measurements: ImageMeasurements, image: CalibratedImage) -> [[String: Any]] {
        measurements.marks.enumerated().map { index, mark in
            [
                "number": index + 1, "kind": mark.kind.rawValue,
                "points": mark.points.map { [AgentJSON.number($0.x), AgentJSON.number($0.y)] },
                "width": mark.width,
                "value": MarkFormat.value(mark, x: image.x, y: image.y, locale: imagePoint),
                "selected": mark.id == measurements.selection,
                "profile_samples": AgentJSON.orNull(measurements.profiles[mark.id]?.samples.count),
            ]
        }
    }

    private static func particles(_ item: OpenItem, image: CalibratedImage) -> [String: Any] {
        let analysis = item.particles, s = analysis.settings
        let range = item.presentation.canvas?.rawRange
        let region = ParticleRegion.clamped(s.region, width: image.width, height: image.height)
        let scale = ParticleCompute.scale(of: image)
        var answer: [String: Any] = [
            "polarity": s.polarity.rawValue, "method": s.method.rawValue,
            "threshold": AgentJSON.number(range.map { Double($0.lowerBound) + s.thresholdFraction * Double($0.upperBound - $0.lowerBound) }),
            "threshold_fraction": AgentJSON.number(s.thresholdFraction),
            "sigma": AgentJSON.number(s.sigma), "connectivity": s.connectivity.rawValue, "minimum_area": s.minimumArea,
            "uneven_background": s.unevenBackground, "leave_out_weaker": s.leavesOutWeaker,
            "split_touching": s.splitsTouching, "split_at": s.split.rawValue, "centre_distance": s.minimumCentreDistance, "leave_out_edge": s.leavesOutEdge,
            "databar_rows": item.databarRowsLeftOut,
            "region": AgentJSON.orNull(region.map { ["x": $0.col, "y": $0.row, "width": $0.width, "height": $0.height] }),
            "region_text": ParticleRegion.text(region),
            "raw_range": AgentJSON.orNull(range.map { [AgentJSON.number($0.lowerBound), AgentJSON.number($0.upperBound)] }),
            "can_show": range != nil && !analysis.isComputing && !item.isChangingDatabar,
            "tint_mask": analysis.previewsMask, "computing": analysis.isComputing, "failure": AgentJSON.orNull(analysis.failure),
            "shows_objects": analysis.showsObjects,
            "selected_object": AgentJSON.orNull(analysis.selectedLabel.map { Int($0) }),
            "render_note": AgentJSON.orNull(ParticleFormat.renderNote(notes: image.notes)),
            "unit": scale.unit,
        ]
        if let report = analysis.report {
            let summary = report.summary
            answer["result"] = [
                "current": analysis.isCurrent,
                "level": AgentJSON.number(report.thresholdValue), "side": report.side.rawValue,
                "above_noise": AgentJSON.orNull(report.limit.map { limit in
                    ["smoothing": AgentJSON.number(limit.smoothing), "noise": AgentJSON.number(limit.noise),
                     "limit": AgentJSON.number(limit.height), "background_scale": AgentJSON.number(limit.backgroundScale)]
                }),
                "chosen_line": AgentJSON.orNull(ParticleFormat.chosen(report, locale: imagePoint)),
                "weaker_left_out": summary.weakerLeftOut,
                "total": summary.total, "counted": summary.counted, "edge": summary.edge, "small": summary.small,
                "edge_left_out": summary.edgeLeftOut, "databar_rows": report.databarRows,
                "databar_line": AgentJSON.orNull(ParticleFormat.databar(report)),
                "median_length": AgentJSON.number(summary.medianLengthPx.map { $0 * scale.perPixel }),
                "mean_length": AgentJSON.number(summary.meanLengthPx.map { $0 * scale.perPixel }),
                "mean_width": AgentJSON.number(summary.meanWidthPx.map { $0 * scale.perPixel }),
                "areal_density_per_unit_squared": AgentJSON.number(scale.isCalibrated ? summary.arealDensity : nil),
                "counts_line": ParticleFormat.counts(summary),
                "sizes_line": ParticleFormat.sizes(summary, scale: scale, locale: imagePoint),
                "density_line": ParticleFormat.density(summary, scale: scale),
            ] as [String: Any]
        } else {
            answer["result"] = NSNull()
        }
        return answer
    }

    // MARK: Acting

    /// `set_marks`: add, then select, then the width of the selected profile, then remove, so one call can add a profile and widen it.
    static func applyMarks(_ a: [String: String], item: OpenItem, image: CalibratedImage, appState: AppState) -> AgentToolOutput? {
        let measurements = item.measurements
        if let kind = a["add"].flatMap(ImageMark.Kind.init(rawValue:)) {
            let words = (a["points"] ?? "").split(whereSeparator: { $0 == "," || $0 == " " })
            let values = words.compactMap { Double(String($0)) }.filter(\.isFinite)
            guard words.count == 2 * kind.pointCount, values.count == words.count else {
                return .refusal(status: 400, message: "A \(kind.rawValue) takes \(kind.pointCount) points: \(2 * kind.pointCount) numbers in points.")
            }
            let points = stride(from: 0, to: values.count, by: 2).map { ImagePoint(x: values[$0], y: values[$0 + 1]) }
            if let refusal = measurements.add(ImageMark(kind: kind, points: points), on: image) {
                SessionPanels.markRefused(refusal, .added, appState: appState)
                return .refusal(status: 409, message: MarkRefusalText.refused(refusal, .added))
            }
        } else if a["points"] != nil {
            return .refusal(status: 400, message: "points go with add (distance, angle or profile).")
        }
        if let n = a["select"].flatMap(Int.init) {
            guard measurements.marks.indices.contains(n - 1) else { return noMark(n, measurements) }
            measurements.selection = measurements.marks[n - 1].id
        }
        if let width = a["width"].flatMap(Int.init) {
            guard let mark = measurements.mark(measurements.selection), mark.kind == .profile else {
                return .refusal(status: 409, message: "width is a profile's: select a profile mark first.")
            }
            if MarkEdits.setWidth(mark.id, width, on: image, in: measurements) {
                SessionPanels.markRefused(nil, .widthChanged, appState: appState)
                return .refusal(status: 409, message: MarkRefusalText.refused(nil, .widthChanged))
            }
        }
        if let words = a["remove"] {
            let ids: [ImageMark.ID]
            if words.trimmingCharacters(in: .whitespaces) == "all" {
                ids = measurements.marks.map(\.id)
            } else {
                let parts = words.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init)
                let numbers = parts.compactMap(Int.init)
                guard !numbers.isEmpty, numbers.count == parts.count else {
                    return .refusal(status: 400, message: "remove takes mark numbers separated by commas, or all.")
                }
                if let missing = numbers.first(where: { !measurements.marks.indices.contains($0 - 1) }) { return noMark(missing, measurements) }
                ids = numbers.map { measurements.marks[$0 - 1].id }
            }
            MarkUndo.remove(ids, in: measurements, session: item.session, undoManager: appState.undoManager)
        }
        return nil
    }

    /// `set_particles`: the settings through the section's own `change`, as one step of Edit > Undo, then Show Objects or Hide and the selection.
    static func applyParticles(_ a: [String: String], item: OpenItem, image: CalibratedImage, rawRange: ClosedRange<Float>?,
                               undoManager: UndoManager?) -> AgentToolOutput? {
        let analysis = item.particles
        let number = { (key: String) -> Double? in a[key].flatMap(Double.init) }
        // Every check before any change, so a refused call changes nothing.
        // A level or a centre distance given alone asks for the setting it belongs to, as calls written before the automatic outlines do.
        let method = a["method"].flatMap(ParticleSettings.Method.init(rawValue:))
            ?? (a["threshold"] != nil && analysis.settings.method == .automatic ? .manual : analysis.settings.method)
        var fraction: Double?
        if let level = number("threshold") {
            guard method == .manual else {
                return .refusal(status: 409, message: method == .otsu
                    ? "Otsu chooses the level; set method manual to give a threshold."
                    : "The automatic outlines take no level; set method manual to give a threshold.")
            }
            guard let range = rawRange, range.upperBound > range.lowerBound else {
                return .refusal(status: 409, message: "The image has no range to threshold (constant or no finite value).")
            }
            guard level >= Double(range.lowerBound), level <= Double(range.upperBound) else {
                return .refusal(status: 400, message: "The level runs from \(range.lowerBound) to \(range.upperBound).")
            }
            fraction = (level - Double(range.lowerBound)) / Double(range.upperBound - range.lowerBound)
        }
        var region: PixelCrop??
        if let words = a["region"] {
            let n = words.split(whereSeparator: { $0 == "," || $0 == " " }).compactMap { Int(String($0)) }
            guard n.count == 4, n[2] > 0, n[3] > 0 else {
                return .refusal(status: 400, message: "region takes \"x y width height\" in image pixels.")
            }
            guard let clamped = ParticleRegion.clamped(PixelCrop(row: n[1], col: n[0], height: n[3], width: n[2]), width: image.width, height: image.height)
            else { return .refusal(status: 400, message: "That region is off the image or covers all of it; whole_image analyses all of it.") }
            region = .some(clamped)
        }
        if a["whole_image"] == "true" { region = .some(nil) }
        if a["show"] == "true", item.isChangingDatabar {
            return .refusal(status: 409, message: "The picture is being made with its databar switched: show again when get_image_room's databar says changing false.")
        }
        if a["show"] == "true", rawRange == nil {
            return .refusal(status: 409, message: "The image has no range to threshold (constant or no finite value).")
        }
        if let select = a["select"].flatMap(Int.init), select != 0 {
            guard let report = analysis.report else { return .refusal(status: 409, message: "No objects yet: Show Objects first.") }
            guard report.objects.contains(where: { $0.id == Int32(select) }) else {
                return .refusal(status: 404, message: "There is no object \(select) in the table.")
            }
        }

        var new = analysis.settings
        if let v = a["polarity"].flatMap(ParticleSettings.Polarity.init(rawValue:)) { new.polarity = v }
        new.method = method
        if let fraction { new.thresholdFraction = fraction }
        if let v = number("sigma") { new.sigma = v }
        if let v = a["connectivity"].flatMap(Int.init).flatMap(Segmentation.Connectivity.init(rawValue:)) { new.connectivity = v }
        if let v = a["minimum_area"].flatMap(Int.init) { new.minimumArea = v }
        if let v = a["uneven_background"] { new.unevenBackground = v == "true" }
        if let v = a["leave_out_weaker"] { new.leavesOutWeaker = v == "true" }
        if let v = a["split_at"].flatMap(ParticleSettings.Split.init(rawValue:)) {
            new.split = v
        } else if a["centre_distance"] != nil {
            new.split = .centres
        }
        if let v = a["split_touching"] { new.splitsTouching = v == "true" }
        if let v = a["centre_distance"].flatMap(Int.init) { new.minimumCentreDistance = v }
        if let v = a["leave_out_edge"] { new.leavesOutEdge = v == "true" }
        if let region { new.region = region }
        // Another run lists other objects, so a number read before it would outline the wrong one, or none.
        if a["select"].map({ $0 != "0" }) == true, new != analysis.settings || (a["show"] == "true" && !analysis.isCurrent) {
            return .refusal(status: 409, message: "These settings find other objects, with other numbers: show them first, then select one from get_particles.")
        }
        analysis.change(.changeParticleSettings, undoManager: undoManager) { $0 = new }
        if region != nil { analysis.setDrawingRegion(false) }
        if let tint = a["tint_mask"] {
            analysis.setPreviewsMask(tint == "true")
            if tint == "true" { analysis.updatePreview(image: image) }
        }
        if a["hide"] == "true" { analysis.hideObjects() }
        if a["show"] == "true" { analysis.analyse(image: image, databarRows: item.databarRowsLeftOut) }
        if let select = a["select"].flatMap(Int.init) { analysis.selectedLabel = select == 0 ? nil : Int32(select) }
        return nil
    }
}
