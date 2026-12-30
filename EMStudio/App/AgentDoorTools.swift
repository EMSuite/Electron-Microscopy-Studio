//
//  AgentDoorTools.swift
//  Role: macTEM's half of the agent door (MacEMUI's `ShellAgentDoor`, docs/agent-door.md there): the door this app opens and the
//        tools it hands it. The tools here are read-only: each looks at what the window shows and answers. The ones that act (a
//        room, the EDS room's picks, region and runs) are in AgentDoorRooms.swift (#558).
//
//        ONE SOURCE PER FACT: the picture is Export Image…'s own (`ExportSnapshot.imageSnapshot` into `ImageExport.render`: the
//        display window, colormap, scale bar and marks as the file exports them), made smaller when it is large; the results are
//        Export Results…'s CSV (`ResultsCSV.text`). Nothing here draws or computes a number of its own.
//
//        Each window (a tab is a window) enrols with its `AppState`; the door names them `w1`, `w2`, ... Every tool looks at the
//        file its window shows (`openItems.selected`), as an export does. The switch is in Settings > Agents (`AgentSettingsView`).
//

import CoreGraphics
import Foundation
import ImageIO
import ImagoCore
import ShellAgentDoor
import ShellLayout
import TEMCore
import TEMSession

enum MacTEMAgentDoor {
    /// The app's one door. Opened by the Settings switch, and at launch when it was left on.
    static let shared: AgentDoor = {
        let door = AgentDoor(appName: AppName.display, appVersion: version(), preferredPort: port)
        door.register(MacTEMAgentDoor.allTools)
        return door
    }()

    /// macTEM's own port on 127.0.0.1 (mac4DSTEM's is 47811), so the copied connection command stays good; another when taken.
    static let port: UInt16 = 47812

    /// The preference behind Settings > Agents: off until the person turns it on.
    static let enabledKey = "prefs.agentDoorEnabled"

    /// The preference behind Settings > Agents' second switch: whether the tools that act may run (#558). Off until the person turns it on.
    static let runsKey = "prefs.agentRunsEnabled"

    /// A picture's longest side at scale 1; scale 2 and 3 allow twice and three times as much. An agent judges a figure, it does
    /// not measure from it: a 4096² export is tens of MB.
    static let pictureSide = 1024

    nonisolated static func version(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        info?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// Enrols a window and opens the door when the person left it on (never in a UI-testing launch).
    static func start(with appState: AppState, defaults: UserDefaults = .standard) {
        shared.enroll(appState) { [weak appState] in appState.map { MacTEMAgentDoor.summary(of: $0) } ?? [:] }
        guard !appState.launch.isUITesting else { return }
        if let refreshed = setFolder(bookmark: defaults.data(forKey: folderKey)) { defaults.set(refreshed, forKey: folderKey) }
        shared.runsAllowed = defaults.bool(forKey: runsKey)
        shared.setEnabled(defaults.bool(forKey: enabledKey))
    }

    /// A window closed: the door forgets it.
    static func withdraw(_ appState: AppState) {
        shared.withdraw(appState)
    }

    // MARK: Tools

    static let tools: [AgentTool] = [
        AgentTool(name: "get_window", title: "Window state",
                  summary: "What one \(AppName.display) window shows: the room, the open files (the shown one first in its row), each file's size, "
                      + "calibration and voltage once read, how many finished results the shown file has, and the status line; the line above the picture "
                      + "(next_step: what to do next, or the finished step's result; result_covers: what its numbers are of; "
                      + "result_warnings: what to know before they are used); whether an "
                      + "open is running, the rooms with work in flight, the files the one-document rooms hold, and the app's memory "
                      + "footprint now and at its peak since launch, in bytes.",
                  input: .window) { call in
            guard let appState = call.window?.state as? AppState else { return MacTEMAgentDoor.notAWindow }
            return .json(MacTEMAgentDoor.window(appState))
        },
        AgentTool(name: "get_image", title: "Image picture",
                  summary: "The shown file's image as Export Figure… draws its PNG: its display window, gamma and colormap, the scale bar "
                      + "when shown and the marks (distances, angles, profiles; in the Atom Columns step the columns, distances or strain it shows, "
                      + "with their colour key). Longest side up to 1024 pixels per scale step.",
                  input: .windowPicture) { call in
            guard let appState = call.window?.state as? AppState else { return MacTEMAgentDoor.notAWindow }
            return MacTEMAgentDoor.image(appState, scale: call.scale)
        },
        AgentTool(name: "get_results", title: "Results",
                  summary: "The shown file's finished measurements as Export Results… writes them (CSV): marks, diffraction calibration "
                      + "and rings, EDS composition, EELS thickness and edges, each with its unit, uncertainty and source.",
                  input: .window) { call in
            guard let appState = call.window?.state as? AppState else { return MacTEMAgentDoor.notAWindow }
            return MacTEMAgentDoor.results(appState)
        },
        AgentTool(name: "get_log", title: "Output log",
                  summary: "The window's Output lines, oldest first: what was read, what ran, what was refused and why.",
                  input: .window) { call in
            guard let appState = call.window?.state as? AppState else { return MacTEMAgentDoor.notAWindow }
            return .json(["lines": appState.activityLog.messages])
        },
    ]

    private static let notAWindow = AgentToolOutput.refusal(status: 500, message: "That window is not a \(AppName.display) window.")

    // MARK: Answers

    /// `list_windows`' line: the shown file and the room.
    static func summary(of appState: AppState) -> [String: Any] {
        [
            "file_name": AgentJSON.orNull(appState.openItems.selected.map { $0.url.lastPathComponent }),
            "room": appState.navigation.workspaceArea.title,
            "open_files": appState.openItems.items.count,
        ]
    }

    static func window(_ appState: AppState) -> [String: Any] {
        // Numbers with a decimal point, whatever the reader's.
        let selected = appState.openItems.selected, step = appState.nextStep(locale: UnitDisplay.point)
        return [
            "room": appState.navigation.workspaceArea.title,
            // The Diffraction workspace's part (#1044), whichever room is in front: the one it shows when entered.
            "diffraction_part": AgentJSON.orNull(selected.map { _ in appState.diffractionPart.rawValue }),
            // The Imaging workspace's step (#1345), whichever room is in front.
            "imaging_step": AgentJSON.orNull(selected.map { _ in appState.imagingStep.rawValue }),
            // The line above the picture (#1347): what to do next, or the result and the step after.
            "next_step": AgentJSON.orNull(step?.text),
            // The finished step's result: what its numbers cover, and every warning (#1348).
            "result_covers": AgentJSON.orNull(step?.subject),
            "result_warnings": step?.warnings ?? [],
            "shown_file": AgentJSON.orNull(selected.map { $0.url.lastPathComponent }),
            "files": appState.openItems.items.map { file($0, shown: $0 === selected) },
            "results": selected.map { appState.resultRows(of: $0).count } ?? 0,
            "status": appState.statusText,
            "error": AgentJSON.orNull(appState.errorMessage),
            "opening": appState.opensInFlight > 0,
            // The work done on a file earlier is on its way back (#1378): wait for it before reading or setting a room.
            "restoring_work": !appState.work.restoring.isEmpty,
            "busy_rooms": BusyOperation.runningRooms.filter { BusyOperation.isBusy($0, appState: appState) }.map(\.title),
            "room_files": appState.roomDocuments.map(\.lastPathComponent),
            "memory": memory(),
        ]
    }

    /// The app's footprint now and its peak since launch, in bytes (`ProcessMemory`), for the size table (#904).
    static func memory() -> Any {
        guard let footprint = ProcessMemory.footprint() else { return NSNull() }
        return ["footprint_bytes": footprint.now, "peak_footprint_bytes": footprint.peak]
    }

    static func file(_ item: OpenItem, shown: Bool) -> [String: Any] {
        var line: [String: Any] = ["name": item.url.lastPathComponent, "shown": shown]
        if let part = item.part { line["image"] = part.name }   // which image of a file of several (a Velox file's detector)
        switch item.residency {
        case .reading: line["state"] = "reading"
        case .resident: line["state"] = "read"
        case .cold: line["state"] = "set aside (read again when shown)"
        }
        guard let image = item.session.image else { return line }
        line["width"] = image.width
        line["height"] = image.height
        line["object"] = image.source
        line["x_calibration"] = calibration(image.x)
        line["y_calibration"] = calibration(image.y)
        line["voltage_volts"] = AgentJSON.number(image.voltage)
        line["notes"] = image.notes
        return line
    }

    /// An axis as the file states it: units per pixel and the unit; null for a file without one (positions are then in pixels).
    nonisolated static func calibration(_ axis: AxisCalibration?) -> Any {
        guard let axis else { return NSNull() }
        return ["per_pixel": AgentJSON.number(axis.scale), "unit": axis.unit]
    }

    static func image(_ appState: AppState, scale: Int) -> AgentToolOutput {
        // Refused from the size first, as Export Image… is: never a full-size copy built on the main actor to be refused (#639).
        if let refusal = ExportSnapshot.imageRefusal(in: appState.openItems) {
            return .refusal(status: 413, message: refusal.localizedDescription)
        }
        guard let snapshot = ExportSnapshot.imageSnapshot(in: appState.openItems, showingColumns: appState.imageRoomStep == .columns) else {
            return .refusal(status: 404, message: "No image is shown: open a file in \(AppName.display), or wait until its read finishes.")
        }
        let options = ExportSnapshot.options(scaleBar: snapshot.defaults.scaleBar, marks: snapshot.defaults.marks,
                                             offersMarks: snapshot.defaults.offersMarks)
        do {
            // A picture that fits is the export itself, byte for byte (its Description included); a larger one is drawn and scaled to
            // the asked size before the one encode: never the full-size PNG decoded and shrunk again (#640).
            if max(snapshot.display.width, snapshot.display.height) <= pictureSide * scale {
                return .png(try ImageExport.render(source: snapshot.source, display: snapshot.display, marks: snapshot.marks, columns: snapshot.columns,
                                                    options: options).png)
            }
            let picture = try ImageExport.picture(source: snapshot.source, display: snapshot.display, marks: snapshot.marks,
                                                  columns: snapshot.columns, options: options, longestSide: pictureSide * scale)
            return .png(try ImageExport.encodePNG(picture))
        } catch {
            return .refusal(status: 500, message: "The image could not be drawn: \(error.localizedDescription)")
        }
    }

    /// The PNG with its longest side at most `side`; nil when it already fits or ImageIO cannot make it smaller.
    nonisolated static func smaller(_ png: Data, side: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) > side else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: side,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return AgentJSON.png(thumbnail)
    }

    static func results(_ appState: AppState) -> AgentToolOutput {
        guard let snapshot = ExportSnapshot.resultsSnapshot(in: appState),
              let csv = ResultsCSV.text(snapshot.rows, source: snapshot.source, session: snapshot.session) else {
            return .refusal(status: 404, message: "The shown file has no finished result yet.")
        }
        return .json(["file_name": snapshot.source.fileName, "rows": snapshot.rows.count, "csv": csv])
    }
}
