//
//  ParticleSettings+ByLevel.swift
//  The settings a drawn image is counted with: it has no noise the automatic outlines could be told from.
//

import TEMCore

extension ParticleSettings {
    /// Bright objects above half the raw range, parted by the distance between their centres: how the view started before the automatic outlines.
    nonisolated static var byLevel: ParticleSettings {
        var settings = ParticleSettings()
        settings.polarity = .bright
        settings.method = .manual
        settings.split = .centres
        return settings
    }
}
