//
//  FFTExportSnapshot.swift
//  Role: what the Mac app adds to the FFT room's exports (`FFTExportSnapshot` in TEMSession, the same on iPad): when the three
//        commands of its menu are enabled.
//

import ImagoCore
import ImagoFFT
import TEMCore
import TEMSession

/// Which of the three FFT commands is enabled.
nonisolated struct FFTExportAvailability: Sendable, Equatable {
    let transform: Bool
    let profile: Bool
    let spots: Bool
}

extension ExportSnapshot {

    // MARK: Enabled

    /// The transform, the profile and the spots need an image in the FFT room, no read running and the spectrum on screen
    /// current; the profile also a bin outside the DC, the spots a measured spot on that spectrum. Exhaustive over the rooms on
    /// purpose, as `availability` is.
    static func fftAvailability(hasImage: Bool, area: WorkspaceArea, isLoading: Bool, spectrumIsCurrent: Bool,
                                profileHasBins: Bool, measuredSpots: Int) -> FFTExportAvailability {
        let inExportingRoom: Bool
        switch area {
        case .fft: inExportingRoom = true
        case .image, .diffraction, .edx, .eels, .patterns, .indexing, .maps: inExportingRoom = false
        }
        let ready = hasImage && inExportingRoom && !isLoading && spectrumIsCurrent
        return FFTExportAvailability(transform: ready, profile: ready && profileHasBins, spots: ready && measuredSpots > 0)
    }

    static func fftAvailability(of appState: AppState) -> FFTExportAvailability {
        let analysis = appState.openItems.selected?.fft
        let spectrum = analysis?.isSpectrumCurrent == true ? analysis?.spectrum : nil
        let spots = analysis.flatMap { a in spectrum.map { measuredSpots(on: $0.key, in: a.spots) } } ?? []
        return fftAvailability(hasImage: appState.hasImage, area: appState.navigation.workspaceArea,
                               isLoading: appState.imageSession.isLoading, spectrumIsCurrent: spectrum != nil,
                               profileHasBins: spectrum?.profile.map { !$0.points.isEmpty } ?? false,
                               measuredSpots: spots.count)
    }
}
