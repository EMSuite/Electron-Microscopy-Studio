//
//  AgentDoorColumnTools.swift
//  Role: the agent door's two tools for the Image room's Atom Columns step (#1443). `get_atom_columns` reads the step for the file shown, a page
//        of its table or one of its CSVs; `set_atom_columns` sets it, presses Find Columns or Stop, and adds, deletes or selects a column. What
//        they say and do is `ColumnDoor`'s, beside the step's owner.
//

import Foundation
import ImagoColumns
import ShellAgentDoor
import TEMCore
import TEMSession

extension MacTEMAgentDoor {
    static let columnTools: [AgentTool] = [getColumns, setColumns]

    private static let noImageForColumns = AgentToolOutput.refusal(status: 404, message: "No image is shown; open one first.")

    private static let getColumns = AgentTool(
        name: "get_atom_columns", title: "Atom columns",
        summary: "The Image room's Atom Columns step for the file shown: every setting (in set_atom_columns' names), the points a search would start "
            + "from, and what the last search found: the columns, how well their positions repeat, the directions they repeat in, and the distances "
            + "or the strain shown. computing true: ask again. Lengths are in the unit given, those named _px in pixels. warnings are the step's own; read them before a number is used. With table true a "
            + "page of the columns, with csv the text an export writes.",
        input: .window,
        parameters: [
            AgentParameter("table", .boolean, summary: "The columns themselves, a page at a time."),
            AgentParameter("first", .integer(1...10_000_000), summary: "With table: the first row, from 1. Default 1."),
            AgentParameter("count", .integer(1...ColumnDoor.longestPage), summary: "With table: how many rows. Default 100."),
            AgentParameter("sort", .choice(ColumnDoor.Order.allCases.map(\.rawValue)), summary: "With table: by number, nearest neighbour first, or widest first."),
            AgentParameter("csv", .choice(ColumnDoor.Table.allCases.map(\.rawValue)), summary: "The CSV of the columns, or of the distances or the strain shown."),
        ]
    ) { call in
        guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
        guard let item = appState.openItems.selected, let image = item.session.image else { return noImageForColumns }
        guard call.arguments["table"] == "true" || call.arguments["csv"] != nil else { return .json(ColumnDoor.state(item.columns, notes: image.notes)) }
        switch ColumnDoor.table(call.arguments, of: item.columns, fileName: image.fileName) {
        case .success(let answer): return .json(answer)
        case .failure(let refusal): return .refusal(status: refusal.status, message: refusal.message)
        }
    }

    private static let setColumns = said(AgentTool(
        name: "set_atom_columns", title: "Atom columns settings",
        summary: "The Image room's Atom Columns step, only what is given: the settings, find (answers at once; get_atom_columns says computing) or "
            + "stop, what is shown, and one column selected, deleted or added. A refused call changes nothing. Edits by hand can be undone. Places are image pixels (the table's x_px and y_px).",
        input: .window,
        parameters: [
            AgentParameter("polarity", .choice(ColumnSettings.Polarity.allCases.map(\.rawValue)), summary: "Bright or dark columns."),
            AgentParameter("separation_px", .integer(ColumnSettings.separations), summary: "Smallest distance between two columns, px."),
            AgentParameter("separation_from_image", .boolean, summary: "Read the smallest distance from the image."),
            AgentParameter("weakest", .number(0...1), summary: "The weakest column, as a part of the brightest pixel."),
            AgentParameter("weakest_from_image", .boolean, summary: "Read the weakest column from the image."),
            AgentParameter("level_background", .boolean, summary: "Level the background before the columns are found."),
            AgentParameter("fit_radius", .number(ColumnSettings.fitRadii), summary: "The part of the distance to the nearest column that each fit uses."),
            AgentParameter("find", .boolean, summary: "Find Columns."),
            AgentParameter("stop", .boolean, summary: "Stop the search."),
            AgentParameter("show", .choice(ColumnAnalysis.Show.allCases.map(\.rawValue)), summary: "What the picture, the chart and the exports show."),
            AgentParameter("distances", .choice(ColumnDoor.distanceChoices), summary: "Distances from row to row, or from column to column along a row."),
            AgentParameter("direction", .integer(1...1_000), summary: "The direction of the rows, by its number in get_atom_columns."),
            AgentParameter("strain", .choice(ColumnStrainMap.Component.allCases.map(\.rawValue)), summary: "The strain shown."),
            AgentParameter("reference", .text, summary: "The part of the image that counts as unstrained: \"x y width height\" in image pixels."),
            AgentParameter("whole_image", .boolean, summary: "Strain against the mean of the whole image (clears the reference)."),
            AgentParameter("select", .integer(0...10_000_000), summary: "The column to select, by number; 0 none."),
            AgentParameter("delete", .integer(1...10_000_000), summary: "The column to delete, by number."),
            AgentParameter("add", .text, summary: "Fit and add a column at \"x y\" in image pixels."),
        ],
        acts: true
    ) { call in
        guard let appState = call.window?.state as? AppState else { return notAWindowRefusal }
        guard let item = appState.openItems.selected, let image = item.session.image else { return noImageForColumns }
        if let refusal = ColumnDoor.apply(call.arguments, to: item.columns, width: image.width, height: image.height, undoIn: appState.undoManager) {
            return .refusal(status: refusal.status, message: refusal.message)
        }
        return .json(ColumnDoor.state(item.columns, notes: image.notes))
    })
}
