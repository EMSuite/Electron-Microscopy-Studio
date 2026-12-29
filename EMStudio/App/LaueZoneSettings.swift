//
//  LaueZoneSettings.swift
//  Role: whether a simulated diffraction pattern draws the circles of its outer Laue zones (`LaueZoneCircles`). Off at first. One switch
//        for every document, so it is in Settings > Images (control-placement §10) and kept in UserDefaults; every window reads it
//        through `@AppStorage`, so a change shows at once.
//

import Foundation

nonisolated enum LaueZoneSettings {
    static let circlesKey = "diffraction.laueZoneCircles"
    static let circlesDefault = false
}
