//
//  FFTRoomSections.swift
//  Role: the Mac's FFT Settings sections and their order. The words in them are `FFTRoomFormat`'s (TEMSession: the same on iPad).
//

/// The FFT room's Settings sections, top to bottom, as data: `FFTRoomInspectorSettings` draws exactly this list (pinned by
/// FFTRoomWiringTests). Display is second and open: an image room's order is Calibration · Display · the job (control placement §2);
/// what the room exports is in the toolbar's Export (#1349).
nonisolated enum FFTRoomSections {
    enum Section: CaseIterable, Sendable {
        case calibration, display, region, spots, radialProfile, maskedInverse, strain, filters
    }

    /// Every section once; Masked Inverse and Strain only once a spot is measured (a refused spot has no centroid).
    static func order(hasMeasuredSpot: Bool) -> [Section] {
        [.calibration, .display, .region, .spots, .radialProfile] + (hasMeasuredSpot ? [.maskedInverse, .strain] : [])
            + [.filters]
    }

    /// The sections that wait behind More Settings (#1345): what most transforms never need.
    static let more: Set<Section> = [.calibration, .radialProfile, .filters]
}
