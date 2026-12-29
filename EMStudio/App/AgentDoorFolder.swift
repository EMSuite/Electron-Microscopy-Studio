//
//  AgentDoorFolder.swift
//  Role: the agent door's folder tools (#739): an agent works through the files of the one Agent folder the person chose in
//        Settings > Agents (`AgentFolder`): it lists them and opens one in the window as File > Open does (`AppState.open(urls:)`),
//        so a release recipe can open its reference file and replay a room's action. As mac4DSTEM's `AgentDoorFolder.swift`.
//
//  Listing only looks. Opening acts, so it needs "Let agents run analyses" (`acts: true`). Nothing outside the folder is listed or
//  opened, and nothing is written there.
//

import Foundation
import ShellAgentDoor
import TEMCore

extension MacTEMAgentDoor {
    /// The Agent folder the tools work in.
    static let folder = AgentFolder()

    /// The preference behind Settings > Agents > Agent folder: the folder's security-scoped bookmark; absent while none is chosen.
    static let folderKey = "prefs.agentFolderBookmark"

    /// The bookmark `folder` was last opened from, so a window that appears does not open it again.
    private static var folderBookmark: Data?

    /// Opens the folder a bookmark names (nil: none). Answers a fresh bookmark when the stored one was stale, for the caller to keep.
    @discardableResult
    static func setFolder(bookmark: Data?) -> Data? {
        guard folderBookmark != bookmark || (bookmark != nil && folder.url == nil) else { return nil }
        folderBookmark = bookmark
        let refreshed = folder.use(bookmark: bookmark)
        if let refreshed { folderBookmark = refreshed }
        return refreshed
    }

    /// What a file tool answers when its path names no file; an empty path is the folder itself.
    static func noFileMessage(_ url: URL) -> String {
        guard let root = folder.url, url.standardizedFileURL.path != root.standardizedFileURL.path else {
            return "Give a path: a file of the Agent folder, as list_agent_folder shows it."
        }
        return "There is no file \(folder.relativePath(of: url)) in the Agent folder."
    }

    static let folderTools: [AgentTool] = [
        AgentTool(name: "list_agent_folder", title: "Agent folder files",
                  summary: "The files in the Agent folder the person chose in Settings > Agents (and its subfolders): path relative to "
                      + "the folder, size in bytes, modification date. A HyperSpy .zspy that is a folder is one entry, its bytes null. "
                      + "open_file opens one.",
                  input: .noWindow) { _ in
            guard let listed = folder.listing() else { return .refusal(status: 404, message: folder.missingMessage) }
            return .json(["folder": folder.url?.lastPathComponent ?? "", "files": listed.files, "truncated": listed.truncated])
        },
        AgentTool(name: "open_file", title: "Open file",
                  summary: "Opens a file of the Agent folder as File > Open does: into every room that has data in it, landing in the "
                      + "richest (a file that says it is a diffraction pattern, in Diffraction). "
                      + "A window that already holds a file opens the new one in a tab of its own (list_windows then names it). "
                      + "The work done on the file earlier comes back with it, as for the person; fresh opens it as new. "
                      + "It starts the open and answers at once; get_window shows the file once it is in (and restoring_work until its "
                      + "work is back), and get_log says if it failed.",
                  input: .window,
                  parameters: [AgentParameter("path", .text, summary: "The file, relative to the Agent folder, as list_agent_folder "
                                                  + "names it.", required: true),
                               AgentParameter("room", .choice(TIASpectra.Room.allCases.map { $0.rawValue.lowercased() }),
                                              summary: "eds or eels: the room of TIA spectra (.ser) whose .emi does not say which, the "
                                                  + "question File > Open asks. Refused without it for such spectra; ignored for any other file."),
                               AgentParameter("energy_per_channel_ev", .number(0.1...1000), summary: "With energy_of_first_channel_ev and "
                                                  + "beam_energy_kv: the energy scale of a Ripple map (.rpl) that states none, the question File > Open "
                                                  + "asks. Refused without the three for such a map, and without beam_energy_kv for one that states its energies "
                                                  + "alone; ignored for any other file."),
                               AgentParameter("energy_of_first_channel_ev", .number(-100_000...100_000), summary: "In eV; can be below 0."),
                               AgentParameter("beam_energy_kv", .number(0.1...3000), summary: "Up to 30 kV the map is an SEM's, and the EDS "
                                                  + "room gives line intensities only."),
                               AgentParameter("fresh", .boolean, summary: "true opens the file as if for the first time: the work kept with "
                                                  + "it is not brought back, not changed, and what is done now is not kept. For a run that "
                                                  + "must not depend on earlier work.")],
                  acts: true) { call in
            guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
            guard appState.opensInFlight == 0 else {
                return .refusal(status: 409, message: "An open is still running in this window; wait until get_window shows it.")
            }
            let file: URL
            switch folder.resolve(call.arguments["path"] ?? "") {
            case .success(let url): file = url
            case .failure(let refusal): return .refusal(status: 404, message: refusal.message)
            }
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder), !isFolder.boolValue || FileRouting.isFolderFile(file) else {
                return .refusal(status: 404, message: noFileMessage(file))
            }
            if isFolder.boolValue, !AgentFolder.isFreeOfLinks(file) {
                return .refusal(status: 404, message: "\(folder.relativePath(of: file)) holds a symbolic link, which may lead outside the Agent folder, "
                                + "or cannot be looked through; the person can open it with File > Open.")
            }
            let series = TIASpectra.seriesFiles(of: file)
            let unsure = (series.isEmpty ? [file] : series).filter { TIASpectra.isSpectra($0) && TIASpectra.room(of: $0) == nil }
            if !unsure.isEmpty {
                guard let room = TIASpectra.Room.allCases.first(where: { $0.rawValue.lowercased() == call.arguments["room"] }) else {
                    return .refusal(status: 422, message: "No .emi says whether the TIA spectra of \(file.lastPathComponent) are EDS or "
                                    + "EELS: give room eds or eels.")
                }
                for url in unsure { TIASpectraRooms.remember(room, for: url) }
            }
            var energies: RippleOpening.Answer?
            if RippleOpening.isRipple(path: file.path), let map = try? RippleOpening.look(url: file), map.asksForScale {
                let given = call.arguments
                func number(_ name: String) -> Double? { given[name].flatMap { Double($0) } }
                let beam = number("beam_energy_kv")
                let answer: Result<RippleOpening.Answer, RippleOpening.Refusal> = map.found != nil
                    ? RippleOpening.EnergyScale.typed(beamEnergyKeV: beam).map { RippleOpening.Answer(scale: nil, beamEnergyKeV: $0) }
                    : RippleOpening.EnergyScale.typed(perChannelEV: number("energy_per_channel_ev"), firstChannelEV: number("energy_of_first_channel_ev"),
                                                      beamEnergyKeV: beam).map { RippleOpening.Answer(scale: $0, beamEnergyKeV: $0.beamEnergyKeV ?? 0) }
                switch answer {
                case .success(let answer): energies = answer
                case .failure(let refusal):
                    let missing = map.found != nil ? "its beam energy: give beam_energy_kv."
                        : "its energy scale: give energy_per_channel_ev, energy_of_first_channel_ev and beam_energy_kv."
                    return .refusal(status: 422, message: "\(file.lastPathComponent) does not state \(missing) \(refusal.text)")
                }
            }
            if call.arguments["fresh"] == "true" {
                let files = series.isEmpty ? [file] : series
                guard !files.contains(where: { appState.windows?.holder(of: $0) != nil
                                              || appState.heldFiles.contains($0.standardizedFileURL.path) }) else {
                    return .refusal(status: 409, message: "\(file.lastPathComponent) is open already, with the work done on it. Ask the "
                                    + "person to close it, or open it without fresh.")
                }
                for url in files { appState.freshOpens.insert(url) }
            }
            if let energies { RippleOpening.remember(energies, for: file) }   // after the last refusal: it is for this Open alone
            appState.statusText = "An agent opened \(file.lastPathComponent)."
            appState.open(urls: [file])
            return .json(["opening": folder.relativePath(of: file)])
        },
    ]
}
