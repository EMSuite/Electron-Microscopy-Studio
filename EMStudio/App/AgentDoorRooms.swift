//
//  AgentDoorRooms.swift
//  Role: the agent door's first tools that act in macEM (#558): move a window to a room, as the room bar does; open a demo document, as
//        Help > Open Demo Data does; the shared EDS room's tools (MacEMUI's `EDXAgentTools`, written once for both apps, as mac4DSTEM
//        registers them); and the EDS maps as the room's "Maps as PNG…" draws them. Every acting tool runs only while Settings > Agents lets agents run analyses (`acts: true`), goes
//        through what the window's own control calls, and leaves an Output line that starts "An agent", as mac4DSTEM's do.
//
//        ONE SOURCE PER FACT: the room's refusal is `roomUnavailableReason`'s; the maps picture is `EDXMapsFigure.png` of the room's
//        `mapsContentNow`, which draws the same pictures as "Maps as PNG…".
//

import Foundation
import TEMCore
import ShellAgentDoor
import ShellEDXAgent
import ShellEDXModel
import ShellSpectroscopy

extension MacTEMAgentDoor {
    /// Every tool the door offers: the read-only ones and the guide, then the ones that act.
    static var allTools: [AgentTool] { (tools + guideTools + folderTools + roomTools + verbTools + edsTools + patternsTools + indexingTools + mapsTools + eelsTools + imageTools + imageSeriesTools + columnTools + fftTools + diffractionTools + indexTools + phaseTools + diffractionScienceTools + simulationTools + hrtemTools + cbedSTEMTools + sessionTools + methodsTools).map(answering) }

    /// `tool` with every number in its answer written with a decimal point, whatever the Mac's region: a text whose `locale` is the reader's
    /// (`UnitDisplay.reader`) is read by a program here.
    static func answering(_ tool: AgentTool) -> AgentTool {
        let run = tool.run
        return AgentTool(name: tool.name, title: tool.title, summary: tool.summary, input: tool.input, parameters: tool.parameters, acts: tool.acts) { call in
            UnitDisplay.$asked.withValue(UnitDisplay.point) { run(call) }
        }
    }

    /// The EDS room's tools on the window's `EDXSession`, each acting one leaving its Output line.
    static let edsTools: [AgentTool] = EDXAgentTools.tools { ($0 as? AppState)?.edx }.map { said($0) } + [edsMapsTool]

    static let roomTools: [AgentTool] = [
        AgentTool(name: "select_room", title: "Select room",
                  summary: "Moves the window to a room, as the room bar does: "
                      + WorkspaceArea.allCases.map { "\($0.rawValue) (\($0.title))" }.joined(separator: ", ")
                      + ". A room the window's files do not fill is refused with the reason the room bar gives. Nothing runs.",
                  input: .window,
                  parameters: [AgentParameter("room", .choice(WorkspaceArea.allCases.map(\.rawValue)), summary: "The room to show.",
                                              required: true)],
                  acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let room = call.arguments["room"].flatMap(WorkspaceArea.init(rawValue:)) else {
                return .refusal(status: 400, message: "Name a room: " + WorkspaceArea.allCases.map(\.rawValue).joined(separator: ", ") + ".")
            }
            if let reason = appState.roomUnavailableReason(room) { return .refusal(status: 409, message: reason) }
            appState.selectWorkspace(room)
            appState.statusText = "An agent selected the \(room.title) room."
            return .json(window(appState))
        },
        AgentTool(name: "set_diffraction_part", title: "Diffraction part",
                  summary: "Shows a part of the Diffraction workspace, as its step in the sidebar or, for tiltPlan and powder, the Beside the Pattern control inside Index and Simulate does: "
                      + DiffractionPart.allCases.map { "\($0.rawValue) (\($0.title))" }.joined(separator: ", ")
                      + ". Only the inspector's sections, the pane beside the pattern and the table under it follow the part; every "
                      + "Diffraction tool works whatever part is shown. A part the document has nothing for is refused with its "
                      + "reason. Nothing runs.",
                  input: .window,
                  parameters: [AgentParameter("part", .choice(DiffractionPart.allCases.map(\.rawValue)), summary: "The part to show.",
                                              required: true)],
                  acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let part = call.arguments["part"].flatMap(DiffractionPart.init(rawValue:)) else {
                return .refusal(status: 400, message: "Name a part: " + DiffractionPart.allCases.map(\.rawValue).joined(separator: ", ") + ".")
            }
            if let reason = appState.diffractionPartUnavailableReason(part) { return .refusal(status: 409, message: reason) }
            appState.selectDiffractionPart(part)
            appState.statusText = "An agent showed the Diffraction room's \(part.title) part."
            return .json(window(appState))
        },
        AgentTool(name: "set_imaging_step", title: "Imaging step",
                  summary: "Shows a step of the Imaging workspace, as its row in the sidebar does: "
                      + ImagingStep.allCases.map { "\($0.rawValue) (\($0.title))" }.joined(separator: ", ")
                      + ". simulate is a simulated HRTEM or STEM image's alone. The inspector's sections and the toolbar's verb follow the "
                      + "step (particles: Show Objects; columns: Find Columns; fft: Find Spots); every Image and FFT tool works whatever step is shown. Nothing runs.",
                  input: .window,
                  parameters: [AgentParameter("step", .choice(ImagingStep.allCases.map(\.rawValue)), summary: "The step to show.",
                                              required: true)],
                  acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let step = call.arguments["step"].flatMap(ImagingStep.init(rawValue:)) else {
                return .refusal(status: 400, message: "Name a step: " + ImagingStep.allCases.map(\.rawValue).joined(separator: ", ") + ".")
            }
            if let reason = appState.imagingStepUnavailableReason(step) { return .refusal(status: 409, message: reason) }
            appState.selectImagingStep(step)
            appState.statusText = "An agent showed Imaging's \(step.title) step."
            return .json(window(appState))
        },
        AgentTool(name: "set_simulation_step", title: "Simulation step",
                  summary: "Shows a step of the simulation the window's file belongs to, as its row in the sidebar's Simulation section does: "
                      + SimulationStep.allCases.map { "\($0.rawValue) (\($0.title))" }.joined(separator: ", ")
                      + ". hrtem, cbed and stem are pictures in tabs of their own, brought forward or opened; opening cbed or stem runs "
                      + "nothing (run_cbed and run_stem do), and hrtem with a static lattice is computed as it opens. cbed sets the beam Convergent. "
                      + "Refused with the reason while there is no phase. list_windows names the tab opened.",
                  input: .window,
                  parameters: [AgentParameter("step", .choice(SimulationStep.allCases.map(\.rawValue)), summary: "The step to show.",
                                              required: true)],
                  acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let step = call.arguments["step"].flatMap(SimulationStep.init(rawValue:)) else {
                return .refusal(status: 400, message: "Name a step: " + SimulationStep.allCases.map(\.rawValue).joined(separator: ", ") + ".")
            }
            if let reason = appState.simulationStepUnavailableReason(step) { return .refusal(status: 409, message: reason) }
            appState.selectSimulationStep(step)
            appState.statusText = "An agent showed the simulation's \(step.title) step."
            return .json(window(appState))
        },
        AgentTool(name: "open_demo", title: "Open demo data",
                  summary: "Opens one of the demo documents in its room, as Help > Open Demo Data does: "
                      + DemoDocument.allCases.map { "\($0.rawValue) (\($0.title), \($0.room.title) room)" }.joined(separator: ", ")
                      + ". A file opens beside the window's other files; a generated spectrum image takes the EDS or EELS room's place. "
                      + "It answers at once; get_window says the file is reading until it is read.",
                  input: .window,
                  parameters: [AgentParameter("demo", .choice(DemoDocument.allCases.map(\.rawValue)), summary: "The demo document.",
                                              required: true)],
                  acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard let demo = call.arguments["demo"].flatMap(DemoDocument.init(rawValue:)) else {
                return .refusal(status: 400, message: "Name a demo: " + DemoDocument.allCases.map(\.rawValue).joined(separator: ", ") + ".")
            }
            appState.openDemo(demo)
            appState.statusText = "An agent opened the demo \(demo.title)."
            return .json(window(appState))
        },
    ]

    static let edsMapsTool = AgentTool(
        name: "get_eds_maps", title: "EDS maps picture",
        summary: "The EDS room's maps as its Maps as PNG… export draws them: the colour mix if one is chosen, the shown element tiles in a grid with "
            + "their titles, colours and display filter, the kept regions and the selected one, and the scale bar. Run quantify first for "
            + "composition tiles.",
        input: .windowPicture) { call in
        guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
        let session = appState.edx
        guard session.hasImage else { return .refusal(status: 404, message: "No spectrum image is open in the EDS room; open one first.") }
        guard let content = appState.edxRoom.mapsContentNow(of: session), let png = EDXMapsFigure.png(content) else {
            return .refusal(status: 404, message: "The EDS room shows no map yet; wait until get_eds says not busy.")
        }
        return .png(smaller(png, side: pictureSide * call.scale) ?? png)
    }

    /// `tool` with an Output line after each call that acted and was not refused, naming the tool and what it was given.
    static func said(_ tool: AgentTool) -> AgentTool {
        guard tool.acts else { return tool }
        let run = tool.run
        return AgentTool(name: tool.name, title: tool.title, summary: tool.summary, input: tool.input, parameters: tool.parameters,
                         acts: true) { call in
            let output = run(call)
            if case .refusal = output { return output }
            if let appState = call.window?.state as? AppState { appState.setAgentStatus(agentLine(tool.title, [:]), record: agentLine(tool.title, call.arguments)) }
            return output
        }
    }

    /// "An agent used EDS room settings (add Fe, Ni; region whole)." The arguments in name order, so a line reads the same each time.
    nonisolated static func agentLine(_ title: String, _ arguments: [String: String]) -> String {
        let given = arguments.keys.sorted().compactMap { key in arguments[key].map { "\(key) \($0)" } }
        return "An agent used \(title)" + (given.isEmpty ? "." : " (\(given.joined(separator: "; "))).")
    }

    static let notAWindowRefusal = AgentToolOutput.refusal(status: 500, message: "That window is not a \(AppName.display) window.")
}
