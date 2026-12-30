//
//  PadMapsSettings.swift
//  Role: the EBSD room's settings on iPad: what the colours show with their key, how grains are told apart, the phases and the file. The settings
//        and their words are the Mac room's.
//

import DiffractoOrientation
import ShellControls
import ShellInspector
import ShellOrientation
import ShellPad
import ShellUndo
import SwiftUI
import TEMCore
import TEMSession

struct PadMapsSettings: View {
    let room: PadMaps

    var body: some View {
        if room.isOnPatterns {
            PadScanSettings(room: room).keyboardType(.decimalPad)
        } else if let document = room.session.document {
            if room.step == .texture { PadTextureRows(room: room, document: document) }
            PadColourRows(session: room.session, room: room)
            PadGrainRows(room: room)
            InspectorSection("Phases") { PadPhaseLegend(session: room.session) }
            PadMapFileRows(room: room, document: document)
        }
    }
}

private struct PadTextureRows: View {
    let room: PadMaps
    let document: OrientationMapSession.Document

    var body: some View {
        let phases = PadTexture.phases(of: document)
        InspectorSection("Pole Figures") {
            if phases.count > 1 {
                InspectorRow("Phase") {
                    Picker("Phase", selection: Binding(get: { room.texture.phaseID }, set: { room.texture.show(document, phaseID: $0) })) {
                        ForEach(phases, id: \.id) { Text(MapsRoomFormat.phaseName($0.phase, id: $0.id)).tag(Optional($0.id)) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("pad.maps.texture.phase")
                }
            }
            InspectorNote("The figure lies as the map lies: right and up are the same in both.")
        }
    }
}

private struct PadColourRows: View {
    let session: OrientationMapSession
    let room: PadMaps

    var body: some View {
        InspectorSection("Colour") {
            InspectorRow("Colour by") {
                Picker("Colour by", selection: Binding(get: { session.layer }, set: { session.setLayer($0) })) {
                    ForEach(session.layers) { Text(verbatim: $0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("pad.maps.layer")
            }
            switch session.layer {
            case .ipf(let direction): keys(direction)
            case .derived(let layer):
                InspectorNote(MapsRoomFormat.derivedNote(layer, load: session.loadDirection))
                if layer == .schmid {
                    InspectorRow("Load along") {
                        Picker("Load along", selection: Binding(get: { session.loadDirection }, set: { load in room.set(.change(.init("Load Axis"))) { $0.load = load } })) {
                            ForEach(SampleDirection.allCases, id: \.self) { Text(verbatim: $0.rawValue.uppercased()).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .accessibilityIdentifier("pad.maps.load")
                    }
                }
            case .phase, .property: EmptyView()
            }
        }
        if !session.layer.isColour { PadContrastSection(presentation: session.propertyPresentation) }
    }

    @ViewBuilder private func keys(_ direction: SampleDirection) -> some View {
        if session.hasNoColourKey { InspectorNote("No indexed phase has a point group, so the colours have no key.") }
        let phases = session.document?.phasesInData.filter { $0.phase.pointGroup != nil && $0.id != PhaseList.notIndexedID } ?? []
        ForEach(session.distinctKeys) { key in
            if let phase = phases.first(where: { $0.id == key.phaseID })?.phase, let group = phase.pointGroup {
                OrientationKeyView(OrientationKey(group, lattice: phase.crystalLattice), title: "Along sample \(direction.rawValue.uppercased())", selected: picked(phase, direction))
                    .frame(maxWidth: 260)
                    .accessibilityIdentifier("pad.maps.key.\(key.phaseID)")
            }
        }
    }

    /// The crystal direction at the picked point, marked in the key of its own symmetry.
    private func picked(_ phase: CrystalPhase, _ direction: SampleDirection) -> SIMD3<Double>? {
        guard room.hasPoint, let found = session.orientation(at: session.pinned), found.phase.pointGroup?.laue.name == phase.pointGroup?.laue.name else { return nil }
        return Rotation.rotate(found.rotation, direction.vector)
    }
}

private struct PadGrainRows: View {
    let room: PadMaps

    var body: some View {
        let session = room.session, settings = session.analysisSettings
        InspectorSection("Grains") {
            InspectorSwitchRow("Draw boundaries", help: "Grain boundaries white, phase boundaries black.", isOn: Bindable(session).showsBoundaries)
                .accessibilityIdentifier("pad.maps.boundaries")
            InspectorRow("Split above", help: "Neighbours turned by more than this belong to different grains.") {
                OptionalNumericField(title: "Split above", value: settings.boundaryDegrees, format: MapsRoomFormat.decimal, unit: "\u{00B0}", prompt: "5") { value in
                    room.set(.change(.init("Grain Angle"))) { $0.analysis.boundaryDegrees = value }
                }
                .keyboardType(.decimalPad)
                .accessibilityIdentifier("pad.maps.splitAngle")
            }
            InspectorRow("Smallest grain", help: "Regions of fewer points are no grains.") {
                OptionalNumericField(title: "Smallest grain", value: Double(settings.minimumSize), format: MapsRoomFormat.whole, unit: "points", prompt: "10") { value in
                    room.set(.change(.init("Smallest Grain"))) { $0.analysis.minimumSize = value.isFinite ? Int(min(max(value.rounded(), 1), 1e9)) : 10 }
                }
                .keyboardType(.numberPad)
                .accessibilityIdentifier("pad.maps.smallest")
            }
            InspectorRow("KAM up to", help: "A neighbour turned by more than this is left out of the kernel average misorientation.") {
                OptionalNumericField(title: "KAM up to", value: settings.kamMaxDegrees, format: MapsRoomFormat.decimal, unit: "\u{00B0}", prompt: "5") { value in
                    room.set(.change(.init("KAM Limit"))) { $0.analysis.kamMaxDegrees = value }
                }
                .keyboardType(.decimalPad)
                .accessibilityIdentifier("pad.maps.kam")
            }
        }
    }
}

private struct PadMapFileRows: View {
    let room: PadMaps
    let document: OrientationMapSession.Document

    var body: some View {
        InspectorSection("Map") {
            if room.session.sources.count > 1 {
                InspectorRow("Source") {
                    Picker("Source", selection: Binding(get: { document.id }, set: { room.show(source: $0) })) {
                        ForEach(room.session.sources, id: \.id) { Text(verbatim: MapsRoomFormat.sourceTitle($0)).tag($0.id) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("pad.maps.source")
                }
            }
            if document.dx > 0 { InspectorValueRow("Step size", PadMapFormat.step(document)) }
            InspectorRow("X on the map", help: "Where the sample\u{2019}s X points on the map. The crystal and the pole figures follow it.") {
                Picker("X on the map", selection: Binding(get: { document.sampleX }, set: { x in room.set(.change(.init("X on the Map"))) { $0.sampleX = x } })) {
                    ForEach(SampleXOnMap.allCases, id: \.self) { Text(MapsRoomFormat.sampleXTitle($0)).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .accessibilityIdentifier("pad.maps.sampleX")
            }
            InspectorNote("The usual way of the program that wrote the file, not read from it.")
            InspectorValueRow("Format", document.format)
            InspectorActionRow {
                Button(room.patterns.hasDataset ? "Close Scan" : "Close Map") { PendingEdits.run { room.close() } }.accessibilityIdentifier("pad.maps.close")
            }
        }
    }
}
