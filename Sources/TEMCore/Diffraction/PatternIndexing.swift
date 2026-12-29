//
//  PatternIndexing.swift
//  Role: Index on one measured spot pattern (plan rows R2 and R2b, #783, #784): the spots DiffractoKit finds (`PatternSpots.find`) or
//        the room's marks, a clicked one giving the zone axis only (`ZoneAxisSolver.solve`, clicked), their q in the
//        room's scale and centre, and the full orientation of one crystal (`PatternOrientation.index`, the kit's S6), with the
//        verdict in words and the header's line. Every number is the kit's; this file maps pixels to q (the inverse of
//        `ZoneAxisOverlay`'s map: qx down the rows, qy along the columns, |q| the readout's `DiffractionCalibration.q(radius:)`) and
//        reads the kit's answer into the room's verdicts. Pure and nonisolated: the room runs it off the main actor.
//        A pattern the strict match explains poorly is matched again with more room, a wider window and a stretch of the detector
//        (`PatternOrientation.index(spots:intensities:stretchLimit:)`); what only that explains is "possible", never "found".
//

import Foundation
import ImagoCore
import DiffractoCore
import DiffractoGeometry
import DiffractoOrientation
import TEMBase
import simd

package nonisolated enum PatternIndexing {

    /// The template library's reach (Å⁻¹, the kit's default `kMax`); spots farther out are found and shown but not indexed.
    package static let reach = 1.5

    /// One spot Index reads: its centre in pixels and, for a spot the kit found, its intensity (nil: a clicked spot, #784).
    package struct Mark: Sendable, Equatable {
        /// The spot mark's id (`MeasuredSpot.id`), so a row of the Spots table selects its mark.
        package let id: UUID
        package let row: Double
        package let column: Double
        package let intensity: Double?
        package init(id: UUID, row: Double, column: Double, intensity: Double?) {
            self.id = id; self.row = row; self.column = column; self.intensity = intensity
        }
    }

    /// One spot Index read, in pixels and q, with the hkl the orientation gives it (nil: not explained, or past `reach`).
    package struct Spot: Sendable, Equatable {
        /// The mark's id.
        package let id: UUID
        package let row: Double
        package let column: Double
        package let intensity: Double?
        /// The distance from the centre Index ran about, pixels.
        package let radiusPx: Double
        /// (qx, qy), Å⁻¹.
        package let q: SIMD2<Double>
        package var hkl: MillerIndex?
        /// The listed d of `hkl`, Å.
        package var dListed: Double?
        package var qLength: Double { (q.x * q.x + q.y * q.y).squareRoot() }
        /// d = 1/|q|, Å.
        package var d: Double { 1 / qLength }
        /// (d − d_listed) / d_listed in percent, under the room's scale.
        package var deltaPercent: Double? { dListed.map { 100 * (d - $0) / $0 } }

        package init(id: UUID, row: Double, column: Double, intensity: Double?, radiusPx: Double, q: SIMD2<Double>, hkl: MillerIndex?,
                     dListed: Double?) {
            self.id = id; self.row = row; self.column = column; self.intensity = intensity; self.radiusPx = radiusPx; self.q = q
            self.hkl = hkl; self.dListed = dListed
        }
    }

    /// What Index says about the pattern.
    package enum Verdict: Sendable, Equatable {
        /// One orientation explains the pattern.
        case found
        /// One orientation, but it explains too little of the pattern, or it rests on few spots (`sureSpots`) whose intensities fix the tilt
        /// poorly. On more spots a poorly fixed tilt is `Outcome.wideTilt` beside a plain find.
        case poor
        /// One orientation, but only with more room than Index's own match gives: spots farther off, or a stretch of the detector taken out
        /// (`Outcome.stretch`), and on at least `sureSpots` spots. More room fits more wrong crystals too, so it takes something else to
        /// confirm it.
        case possible
        /// `count` orientations (2 or more) explain the pattern equally.
        case tied(count: Int)
        /// `count` orientations (2 or more) that do not: Index's own match gives one, and the one with more room explains more spots with
        /// another. The latter comes first.
        case unsure(count: Int)
        /// The spots lie on one row through the beam.
        case oneRow
        /// No orientation; the kit's sentence.
        case notFound(String)
        /// The orientation needs the scale at the edge of its window: the calibration (or the lattice) is off.
        case scaleAtLimit

        /// One orientation, or several that explain the pattern equally.
        fileprivate var isAnswer: Bool {
            switch self {
            case .found, .tied: true
            default: false
            }
        }

        /// The verdict's word for the header ("found", "found but poor", ...).
        package var word: String {
            switch self {
            case .found: "found"
            case .poor: "found but poor"
            case .possible: "possible"
            case .tied: "tied"
            case .unsure: "unsure"
            case .oneRow: "one row"
            case .notFound: "not found"
            case .scaleAtLimit: "scale at its limit"
            }
        }
    }

    /// One orientation Index lists, with the scale and the stretch it explains the spots at: another one needs its own.
    package struct Solution: Sendable, Equatable {
        package let orientation: CrystalOrientation
        /// The measured |q| over the predicted |g|.
        package let scale: Double
        package let stretch: PatternStretch?
        package init(orientation: CrystalOrientation, scale: Double = 1, stretch: PatternStretch? = nil) {
            self.orientation = orientation; self.scale = scale; self.stretch = stretch
        }

        fileprivate init(_ found: IndexedOrientation) { self.init(orientation: found.orientation, scale: found.scale, stretch: found.stretch) }
    }

    /// Index's answer for one crystal.
    package struct Outcome: Sendable, Equatable {
        package let phase: String
        package let verdict: Verdict
        /// Every spot Index read: the marks, in their order (found ones brightest first).
        package let spots: [Spot]
        /// How many of the spots within `reach` were indexed, and how many there were.
        package let explained: Int
        package let indexed: Int
        /// The best orientation; nil when not found or one row.
        package let orientation: CrystalOrientation?
        /// The other orientations: those the pattern cannot tell from the best, and with `.unsure` those the best does not agree with.
        package let alternatives: [Solution]
        /// The low-index zone axis nearest the beam (|u|, |v|, |w| ≤ 3) and the angle to it, radians.
        package let zoneAxis: SIMD3<Int>?
        package let zoneAxisAngle: Double?
        /// The measured |q| over the predicted |g| (1: the room's scale is exact for this lattice).
        package let scale: Double?
        /// The rms of the explained spots' Δd/d under the room's scale, percent.
        package let misfitPercent: Double?
        /// The spots carried no intensities (a clicked one among them): the zone axis and the turn only, the tilt unmeasured.
        package let zoneAxisOnly: Bool
        /// The kit's agreement of the best orientation with the spots (F_β of recall and precision, 0 to 1): its score.
        package let agreement: Double?
        /// How far the tilt can move before the intensities disagree, radians (the kit's `tiltSpread`); nil without an orientation from
        /// found spots.
        package let tiltSpread: Double?
        /// Twice or half the room's scale explains the pattern this one does not (#1377); nil when it does not, or was not tried.
        package let scaleHint: ScaleHint?
        /// How far (px) the spots' own centre lies from the one Index ran about, when they are symmetric about
        /// another and the answer is no plain find (#1377).
        package let centreOffset: Double?
        /// The stretch of the pattern by the detector (the projector's elliptical distortion) this answer needs; nil for none. The spots'
        /// q and d are the readout's, with the stretch still in them. A calibrated ring on the same pattern takes it out.
        package let stretch: PatternStretch?
        /// The strict match does not give this answer by itself: more room (a stretch, or spots farther off) does, and that fits wrong
        /// crystals more often. Never true beside `.found`.
        package let needsRoom: Bool

        /// One orientation, or several that explain the pattern equally.
        package var isAnswer: Bool { verdict.isAnswer }

        /// `tiltSpread` when it is over the kit's 1° limit: the intensities fix the tilt no better than this, and it can be off by more.
        package var wideTilt: Double? {
            tiltSpread.flatMap { $0 <= PatternOrientation.Settings.defaultTiltSpreadLimit ? nil : $0 }
        }

        package init(phase: String, verdict: Verdict, spots: [Spot], explained: Int, indexed: Int, orientation: CrystalOrientation?,
                     alternatives: [Solution], zoneAxis: SIMD3<Int>?, zoneAxisAngle: Double?, scale: Double?,
                     misfitPercent: Double?, zoneAxisOnly: Bool = false, agreement: Double? = nil, tiltSpread: Double? = nil,
                     scaleHint: ScaleHint? = nil, centreOffset: Double? = nil, stretch: PatternStretch? = nil, needsRoom: Bool = false) {
            self.phase = phase; self.verdict = verdict; self.spots = spots; self.explained = explained; self.indexed = indexed
            self.orientation = orientation; self.alternatives = alternatives; self.zoneAxis = zoneAxis
            self.zoneAxisAngle = zoneAxisAngle; self.scale = scale; self.misfitPercent = misfitPercent; self.zoneAxisOnly = zoneAxisOnly
            self.agreement = agreement; self.tiltSpread = tiltSpread; self.scaleHint = scaleHint
            self.centreOffset = centreOffset; self.stretch = stretch; self.needsRoom = needsRoom
        }
    }

    /// What Index finds at another scale when the room's explains too little (#1377): said in the header, never applied.
    package struct ScaleHint: Sendable, Equatable {
        /// Times the room's scale: 2 or 0.5.
        package let factor: Double
        package let explained: Int
        package let indexed: Int
        package init(factor: Double, explained: Int, indexed: Int) { self.factor = factor; self.explained = explained; self.indexed = indexed }
    }

    // MARK: Finding the spots

    /// The spot finder's margin at the picture's edge, px: py4DSTEM's 20 px (`edgeBoundary`) from 500 px up, 4 % of the shorter side on
    /// a smaller frame and never under 4 px. 20 px of a 112 px frame leaves 41 % of the picture to search (#1377).
    package static func edgeMargin(width: Int, height: Int) -> Int { min(20, max(4, min(width, height) / 25)) }

    /// The kit's spot finder on the pattern about `centre`, at its defaults (py4DSTEM's `find_Bragg_disks` values, a 10 px
    /// spacing) but for the margin at the edge (`edgeMargin`) and the direct beam: maxima nearer the centre than half the crystal's
    /// shortest reflection (at least 5 px) are the beam, not a spot. A pattern of discs (a direct beam of at least
    /// `DiscSpots.discRadiusThreshold` px, NBED) is found by its discs instead (`DiscSpots.find`, #1153).
    package static func findSpots(pattern: DiffractionPattern, centre: DiffractionCentre, shortestG: Double,
                                  calibration: DiffractionCalibration) throws -> [FoundSpot] {
        var settings = PatternSpots.Settings()
        let beam = ZoneAxisOverlay.radius(q: shortestG / 2, calibration: calibration)
        settings.beamExclusionRadius = max(5, beam.isFinite ? beam : 5)
        settings.edgeBoundary = edgeMargin(width: pattern.width, height: pattern.height)
        let at = SIMD2(centre.row, centre.column)
        // A centre off the pattern is the kit's refusal, before the beam is read there.
        guard at.x.isFinite, at.y.isFinite, at.x >= 0, at.x <= Double(pattern.height - 1), at.y >= 0,
              at.y <= Double(pattern.width - 1) else { throw PatternSpots.Failure.centreOutside }
        let spots = try PatternSpots.find(in: pattern, centre: at, settings: settings)
        if let radius = DiscSpots.beamRadius(pattern: pattern, centre: at), radius >= DiscSpots.discRadiusThreshold,
           DiscSpots.reflectionsAreDiscs(pattern: pattern, brightest: spots, beamRadius: radius) {
            return try DiscSpots.find(pattern: pattern, centre: at, radius: radius, beamExclusionRadius: settings.beamExclusionRadius)
        }
        return spots
    }

    /// The fewest pairs of opposite spots that give a centre.
    package static let centrePairs = 4

    /// The centre the found spots are symmetric about (#1377): g and −g lie opposite each other, so the midpoints of opposite spots meet
    /// at the beam. The midpoints within reach of `centre` are grouped to `floorPixels`, and the largest group's mean is the centre.
    /// The reach is 3 px, and never more than a sixth of the nearest spot's distance: other midpoints of a lattice start at half of it, or
    /// at a quarter along a row with absent reflections, so `indexRefining` keeps a new centre only when it explains more.
    /// nil with fewer than `centrePairs` pairs or under half the spots in one, or when the centre moves less than a quarter of a pixel.
    package static func symmetryCentre(of spots: [SIMD2<Double>], about centre: DiffractionCentre) -> DiffractionCentre? {
        let at = SIMD2(centre.row, centre.column)
        func length(_ v: SIMD2<Double>) -> Double { (v.x * v.x + v.y * v.y).squareRoot() }
        guard let nearest = spots.map({ length($0 - at) }).min() else { return nil }
        let reach = min(3, nearest / 6)
        var middles: [SIMD2<Double>] = []
        for (i, a) in spots.enumerated() {
            for b in spots[(i + 1)...] {
                let middle = (a + b) / 2
                if length(middle - at) <= reach { middles.append(middle) }
            }
        }
        let groups = middles.map { m in middles.filter { length($0 - m) <= floorPixels } }
        guard let best = groups.max(by: { $0.count < $1.count }), best.count >= centrePairs, 4 * best.count >= spots.count else { return nil }
        let mean = best.reduce(SIMD2(0, 0), +) / Double(best.count)
        guard length(mean - at) >= 0.25 else { return nil }
        return DiffractionCentre(row: mean.x, column: mean.y, source: .spots)
    }

    /// (qx, qy) of a pixel: its direction from the centre, its length the readout's q of its radius. nil at the centre. With the
    /// calibrating ring's `ellipse` the offset is the readout's corrected one (`DiffractionCompute.offset`), so a spot has one q and
    /// one d in the readout and in Index (#1231).
    package static func q(row: Double, column: Double, centre: DiffractionCentre, calibration: DiffractionCalibration,
                          ellipse: RingEllipse? = nil) -> SIMD2<Double>? {
        let offset = DiffractionCompute.offset(row: row, column: column, centre: centre, ellipse: ellipse)
        let dr = offset.row, dc = offset.column
        let r = (dr * dr + dc * dc).squareRoot()
        let length = calibration.q(radius: r)
        guard r > 0, length.isFinite, length > 0 else { return nil }
        return SIMD2(dr, dc) * (length / r)
    }

    // MARK: Indexing

    /// The fewest explained spots on which a wide tilt spread leaves the answer a find. On the kit's planted Index matrix cut to its
    /// innermost or brightest spots, a wide-spread answer on 3 to 6 spots is mostly wrong; from 8 its zone axis held, from 12 its tilt
    /// held in 4 of 5.
    package static let sureSpots = 12

    /// `index`, about the spots' own centre (`symmetryCentre`) when that explains the pattern, or more of it than `centre` does; the
    /// centre it ran about comes with the answer. `centre` stays when neither explains the pattern, and the answer says how far off it is; and
    /// where it gives a find or a tie by itself while about the spots' own centre only `roomier` explains the pattern.
    package static func indexRefining(marks: [Mark], centre: DiffractionCentre, calibration: DiffractionCalibration,
                                      indexer: PatternOrientation, phase: String, ellipse: RingEllipse? = nil,
                                      roomier: (() throws -> PatternOrientation)? = nil) -> (outcome: Outcome, centre: DiffractionCentre) {
        func run(_ at: DiffractionCentre, withRoom: Bool) -> Outcome {
            index(marks: marks, centre: at, calibration: calibration, indexer: indexer, phase: phase, ellipse: ellipse, roomier: withRoom ? roomier : nil)
        }
        guard let refined = symmetryCentre(of: marks.map { SIMD2($0.row, $0.column) }, about: centre) else { return (run(centre, withRoom: true), centre) }
        return chosen(centre, refined, least: indexer.solver.settings.minimumAgreement, run: run)
    }

    /// `indexRefining`'s choice between the centre given and the spots' own, from the answers about them (`run`: with or without the room).
    package static func chosen(_ centre: DiffractionCentre, _ refined: DiffractionCentre, least: Double,
                               run: (DiffractionCentre, _ withRoom: Bool) -> Outcome) -> (outcome: Outcome, centre: DiffractionCentre) {
        let moved = run(refined, true)
        if (moved.agreement ?? 0) >= least {
            // Where only the room explains the pattern about the new centre, a find or a tie of the strict match about `centre` that the room does
            // not doubt is worth more. The strict matches are asked first: most patterns end there.
            if moved.needsRoom, run(centre, false).isAnswer, (run(refined, false).agreement ?? 0) < least,
               case let kept = run(centre, true), kept.isAnswer, !kept.needsRoom { return (kept, centre) }
            return (moved, refined)
        }
        let kept = run(centre, true)
        return (kept.agreement ?? 0) >= least || kept.explained >= moved.explained ? (kept, centre) : (moved, refined)
    }

    /// The orientation of the marked spots for one crystal (`indexer` built for its structure and the beam energy). Spots that all
    /// carry the kit's intensities (found ones) give the full orientation (`PatternOrientation.index`, the tilt off the zone axis
    /// from the intensities); a clicked spot among them gives the zone axis and the turn only (`ZoneAxisSolver.solve`, clicked: a
    /// subset a person picked, so a predicted spot without a mark does not count against an orientation).
    ///
    /// Found spots that `indexer` leaves unexplained, with an agreement under `wellExplained`, are matched again with `roomier`'s wider window (`roomyFloor`), and, unless
    /// a ring's `ellipse` is already taken out, a stretch of the detector up to `stretchLimit`. That answer stands when it explains more spots,
    /// and is `.found` only where `indexer` alone found the same orientation, so no crystal reads "found" that did not without the room (`settled`).
    /// A crystal with a large cell of low symmetry (`roomCell`) keeps the strict match.
    package static func index(marks: [Mark], centre: DiffractionCentre, calibration: DiffractionCalibration,
                              indexer: PatternOrientation, phase: String, ellipse: RingEllipse? = nil,
                              roomier: (() throws -> PatternOrientation)? = nil) -> Outcome {
        var spots = marks.compactMap { m -> Spot? in
            guard let position = Self.q(row: m.row, column: m.column, centre: centre, calibration: calibration, ellipse: ellipse)
            else { return nil }
            return Spot(id: m.id, row: m.row, column: m.column, intensity: m.intensity,
                        radiusPx: DiffractionCompute.radius(row: m.row, column: m.column, centre: centre, ellipse: ellipse),
                        q: position, hkl: nil, dListed: nil)
        }
        let clicked = spots.contains { $0.intensity == nil }
        let inReach = spots.indices.filter { spots[$0].qLength <= reach }
        let measured = inReach.map { spots[$0].q }
        // Said only from half a pixel, where it starts to cost explained spots, and never beside a plain find.
        let offset = symmetryCentre(of: spots.map { SIMD2($0.row, $0.column) }, about: centre)
            .map { hypot($0.row - centre.row, $0.column - centre.column) }.flatMap { $0 >= floorPixels ? $0 : nil }
        func refused(_ verdict: Verdict, hint: ScaleHint? = nil) -> Outcome {
            Outcome(phase: phase, verdict: verdict, spots: spots, explained: 0, indexed: measured.count, orientation: nil, alternatives: [],
                    zoneAxis: nil, zoneAxisAngle: nil, scale: nil, misfitPercent: nil, zoneAxisOnly: clicked, scaleHint: hint,
                    centreOffset: offset)
        }
        func refusal(_ why: ZoneAxisRefusal) -> Verdict { why == .oneRow ? .oneRow : .notFound(why.description) }
        guard measured.count >= 2 else {
            return refused(.notFound(ZoneAxisRefusal.tooFewSpots(measured.count).description),
                           hint: clicked ? nil : scaleHint(spots: spots.map(\.q), solver: indexer.solver))
        }

        // The best orientation, its hkl per spot in reach, its scale, the others the pattern cannot tell from it, and its zone axis.
        let orientation: CrystalOrientation, assignments: [MillerIndex?], scale: Double, agreement: Double, matched: Int
        let alternatives: [Solution], tiltSpread: Double?, verdict: Verdict
        let hint: ScaleHint?, stretch: PatternStretch?, needsRoom: Bool
        let near: (uvw: SIMD3<Int>, angle: Double)?
        let cell = indexer.solver.structure.cell
        if clicked {
            let solution = indexer.solver.solve(measured, clicked: true)
            guard let best = solution.candidates.first else {
                if case .refused(let why) = solution.verdict { return refused(refusal(why)) }
                return refused(.notFound(ZoneAxisRefusal.noCandidate.description))
            }
            orientation = best.orientation; assignments = best.assignments; scale = best.scale
            agreement = best.agreement; matched = best.matched
            var tied = 1, isRefused = false
            if case .tie(let count) = solution.verdict { tied = count }
            if case .refused = solution.verdict { isRefused = true }
            alternatives = solution.candidates.dropFirst().prefix(tied - 1).map { Solution(orientation: $0.orientation, scale: $0.scale) }
            verdict = Self.verdict(count: tied, scale: scale, isDoubted: isRefused, agreement: agreement, solver: indexer.solver)
            hint = nil; stretch = nil; needsRoom = false
            tiltSpread = nil
            near = best.zoneAxisAngle.isFinite ? (SIMD3(best.zoneAxis.u, best.zoneAxis.v, best.zoneAxis.w), best.zoneAxisAngle) : nil
        } else {
            let intensities = inReach.map { spots[$0].intensity ?? 0 }
            let strict = indexer.index(spots: measured, intensities: intensities)
            // Another scale that explains the spots says more than room for spots farther off at this one.
            let explains = strict?.best.positions.agreement ?? 0
            hint = explains >= indexer.solver.settings.minimumAgreement ? nil : scaleHint(spots: spots.map(\.q), solver: indexer.solver)
            let isExplained = explains >= wellExplained || strict?.best.positions.matched == measured.count
            let roomy = isExplained || !hasRoom(indexer.solver.structure) || hint != nil || Task.isCancelled ? nil
                : (try? roomier?()).flatMap { more($0, measured, intensities, than: strict, stretches: ellipse == nil) }
            let solver = indexer.solver
            let reading = settled(strict: strict.map { Match($0, solver: solver) }, roomy: roomy.map { Match($0, solver: solver) }) {
                solver.angle(between: $0, and: $1, includingHalfTurn: false)
            }
            guard let answer = reading, let result = answer.showsRoomy ? roomy : strict else {
                // No start explains two spots: the solver says why (one row, no pair, too little).
                if case .refused(let why) = indexer.solver.solve(measured).verdict { return refused(refusal(why), hint: hint) }
                return refused(.notFound(ZoneAxisRefusal.noCandidate.description), hint: hint)
            }
            let best = result.best
            needsRoom = answer.needsRoom; verdict = answer.verdict; alternatives = answer.alternatives
            stretch = best.stretch
            orientation = best.orientation; assignments = best.positions.assignments; scale = best.scale
            agreement = best.positions.agreement; matched = best.positions.matched
            tiltSpread = best.tiltSpread
            near = best.orientation.nearestZoneAxis(cell: cell)
        }

        // each indexed spot's hkl and listed d (1/|g| of the hkl in the cell)
        var squares: [Double] = []
        for (k, i) in inReach.enumerated() where k < assignments.count {
            guard let hkl = assignments[k] else { continue }
            let d = cell.d(hkl)
            guard d.isFinite, d > 0 else { continue }
            spots[i].hkl = hkl
            spots[i].dListed = d
            if let delta: Double = spots[i].deltaPercent { squares.append(delta * delta) }
        }
        let misfit = squares.isEmpty ? nil : (squares.reduce(0, +) / Double(squares.count)).squareRoot()
        return Outcome(phase: phase, verdict: verdict, spots: spots, explained: matched, indexed: measured.count,
                       orientation: orientation, alternatives: alternatives, zoneAxis: near.map { $0.uvw },
                       zoneAxisAngle: near.map { $0.angle }, scale: scale, misfitPercent: misfit, zoneAxisOnly: clicked,
                       agreement: agreement, tiltSpread: tiltSpread,
                       scaleHint: hint, centreOffset: verdict == .found ? nil : offset, stretch: stretch, needsRoom: needsRoom)
    }

    /// The kit's answer as a verdict. The scale's limit and a poor agreement come before a tie: at the edge of the window the lattice or the
    /// calibration is off, and orientations that explain a few spots each explain nothing equally well.
    private static func verdict(of result: PatternOrientationResult, solver: ZoneAxisSolver) -> Verdict {
        // The kit flags every wide spread; on enough spots it is said beside the verdict (`Outcome.wideTilt`).
        verdict(count: result.alternatives.count + 1, scale: result.best.scale,
                isDoubted: result.isFlagged() && result.best.positions.matched < sureSpots, agreement: result.best.positions.agreement, solver: solver)
    }

    private static func verdict(count: Int, scale: Double, isDoubted: Bool, agreement: Double, solver: ZoneAxisSolver) -> Verdict {
        let window = solver.settings.scaleWindow
        if window > 0, abs(scale - 1) >= window - 1e-3 { return .scaleAtLimit }
        if agreement < solver.settings.minimumAgreement { return .poor }
        if count > 1 { return .tied(count: count) }
        return isDoubted ? .poor : .found
    }

    /// What `settled` needs of a match: the solution it shows, the others that explain the pattern equally, its own verdict and its explained spots.
    package struct Match {
        package let shown: Solution
        package let others: [Solution]
        package let verdict: Verdict
        package let explained: Int

        /// An answer of its own: one orientation, or several that explain the pattern equally.
        fileprivate var isAnswer: Bool { verdict.isAnswer }

        package init(shown: Solution, others: [Solution], verdict: Verdict, explained: Int) {
            self.shown = shown; self.others = others; self.verdict = verdict; self.explained = explained
        }

        fileprivate init(_ result: PatternOrientationResult, solver: ZoneAxisSolver) {
            self.init(shown: Solution(result.best), others: result.alternatives.map { Solution($0) },
                      verdict: PatternIndexing.verdict(of: result, solver: solver), explained: result.best.positions.matched)
        }
    }

    /// Which match is Index's answer, the strict one or the one with more room (nil: none explains more spots), and what may be said of it: the
    /// strict match's own words where it gave the same orientation by itself, "possible" where only the room gives one, and where the two differ
    /// every orientation of both. `apart`: the angle between two orientations under the crystal's symmetry; within `sameOrientation` one of each
    /// match are one answer. Nil without a match.
    package static func settled(strict: Match?, roomy: Match?, apart: (CrystalOrientation, CrystalOrientation) -> Double)
        -> (showsRoomy: Bool, verdict: Verdict, alternatives: [Solution], needsRoom: Bool)? {
        guard let roomy else { return strict.map { (false, $0.verdict, $0.others, false) } }
        guard let strict, strict.isAnswer else {
            // Only the room gives an answer: never a find.
            return (true, roomy.verdict == .found ? (roomy.explained >= sureSpots ? .possible : .poor) : roomy.verdict, roomy.others, true)
        }
        // A room without an answer (little explained, the scale at its limit, an unsure tilt on few spots) changes nothing.
        guard roomy.isAnswer else { return (false, strict.verdict, strict.others, false) }
        // One orientation of the one match for one of the other, the nearest first: a match can list two that are less than `sameOrientation`
        // apart, tilted to either side of a zone axis, and each stays an answer of its own.
        let own = [strict.shown] + strict.others, read = [roomy.shown] + roomy.others
        var pairs: [(own: Int, read: Int, angle: Double)] = []
        for i in own.indices {
            for j in read.indices { pairs.append((i, j, apart(own[i].orientation, read[j].orientation))) }
        }
        var partner: [Int: Int] = [:], taken: Set<Int> = []
        for pair in pairs.filter({ $0.angle <= sameOrientation }).sorted(by: { ($0.angle, $0.own, $0.read) < ($1.angle, $1.own, $1.read) })
            where partner[pair.own] == nil && !taken.contains(pair.read) {
            partner[pair.own] = pair.read
            taken.insert(pair.read)
        }
        // The strict match's orientations but the one the room shows (which of equal ones comes first is chance), each as the room places it
        // where the room has it too, then what the room adds.
        let added = read.indices.dropFirst().filter { !taken.contains($0) }.map { read[$0] }
        let others = own.indices.filter { partner[$0] != 0 }.map { i in partner[i].map { read[$0] } ?? own[i] } + added
        // Neither match is sure where the room shows an orientation the strict one does not know. It cannot tell the two apart when it lists
        // one of the strict match's beside its own; else they do not explain the pattern equally.
        let count = others.count + 1
        return (true, count == 1 ? strict.verdict : taken.isEmpty ? .unsure(count: count) : .tied(count: count), others, !taken.contains(0) || !added.isEmpty)
    }

    /// `roomier`'s answer when it explains more spots than `strict`.
    private static func more(_ roomier: PatternOrientation, _ q: [SIMD2<Double>], _ intensities: [Double], than strict: PatternOrientationResult?,
                             stretches: Bool) -> PatternOrientationResult? {
        let result = stretches ? roomier.index(spots: q, intensities: intensities, stretchLimit: stretchLimit)
            : roomier.index(spots: q, intensities: intensities)
        return result.flatMap { $0.best.positions.matched > (strict?.best.positions.matched ?? 0) ? $0 : nil }
    }

    /// The scales tried when the room's explains too little: twice and half, the binning and diameter-for-radius slips.
    package static let hintFactors = [2.0, 0.5]
    /// What another scale must reach to be named: this agreement on at least this many spots. On the kit's planted Index matrix (every
    /// third case of the eight crystals, Δq 0.0267 Å⁻¹/px) it names the right scale for 155 of 160 patterns read at half of it, and a
    /// scale for 37 of 1120 patterns read as another crystal of the matrix: a hint to check, not a finding.
    package static let hintAgreement = 0.85
    package static let hintSpots = 10
    /// No other scale is tried past this cell volume over the Laue group's order, Å³: the solver's time grows with the reflections it cannot
    /// fold (a monoclinic 8 Å cell takes most of a minute, a 6 Å one 2.5 s), and Index answers in seconds.
    package static let hintCell = 60.0
    /// The match with more room is not made past this cell volume over the Laue group's order, Å³. It costs three to seven times the strict one: in
    /// a Linux build cementite (19) took 4 s more, monoclinic ZrO2 (35) 11 s and forsterite (36) 21 s.
    package static let roomCell = 25.0
    /// Whether the match with more room of this crystal is quick enough to be made.
    package static func hasRoom(_ structure: CrystalStructure) -> Bool {
        structure.cell.volume <= roomCell * Double(structure.laueGroup.order)
    }

    /// The better of `hintFactors` that explains the found spots; nil when neither does. Positions only (the kit's zone-axis solver):
    /// the question is the spacing, and half a pixel is the solver's floor at the scale tried too.
    package static func scaleHint(spots: [SIMD2<Double>], solver: ZoneAxisSolver) -> ScaleHint? {
        guard solver.structure.cell.volume <= hintCell * Double(solver.structure.laueGroup.order) else { return nil }
        return hintFactors.compactMap { factor -> (hint: ScaleHint, agreement: Double)? in
            let read = spots.map { factor * $0 }.filter { ($0.x * $0.x + $0.y * $0.y).squareRoot() <= reach }
            var settings = solver.settings
            settings.floor = max(kitFloor, factor * settings.floor)
            guard read.count >= hintSpots, !Task.isCancelled,
                  let other = try? ZoneAxisSolver(structure: solver.structure, volts: solver.volts, kMax: reach + 0.1, settings: settings),
                  let best = other.solve(read).candidates.first, best.agreement >= hintAgreement, best.matched >= hintSpots else { return nil }
            return (ScaleHint(factor: factor, explained: best.matched, indexed: read.count), best.agreement)
        }.max { $0.agreement < $1.agreement }?.hint
    }

    // MARK: The Spots table (#785)

    /// One row of the Spots table: the spot's number in the readout ("Spot 3"), its hkl, R (px, and mm when the detector's
    /// scale is known), q, d, the expected d of its hkl, Δd/d and its phase. The sort keys are never nil (an unexplained spot sorts
    /// after every explained one).
    package struct SpotRow: Sendable, Equatable, Identifiable {
        package let id: UUID
        package let number: Int
        package let hkl: MillerIndex?
        package let radiusPx: Double
        /// R on the detector, mm: R px times the pixel pitch on a measured pattern, λ L |g| on a simulated one (#907); nil when
        /// neither is known.
        package let radiusMM: Double?
        package let q: Double
        package let d: Double
        package let dExpected: Double?
        package let deltaPercent: Double?
        /// The phase the hkl is of; "" for a spot the orientation does not explain.
        package let phase: String
        /// A Simulation document's dynamical intensity of the spot's hkl at the shown thickness, percent of the incident beam
        /// (#911); nil with Dynamical off, for an unexplained spot or an hkl that is not a zone-axis beam.
        package private(set) var dynamicalPercent: Double?
        /// The Laue zone of a simulated spot (`ZoneAxisOverlay.Spot.laueZone`); nil on a measured pattern, whose zones nobody works out.
        package let laueZone: Int?

        package init(id: UUID, number: Int, hkl: MillerIndex?, radiusPx: Double, radiusMM: Double? = nil, q: Double, d: Double,
                     dExpected: Double?, deltaPercent: Double?, phase: String, laueZone: Int? = nil) {
            self.laueZone = laueZone
            self.id = id; self.number = number; self.hkl = hkl; self.radiusPx = radiusPx; self.radiusMM = radiusMM; self.q = q; self.d = d
            self.dExpected = dExpected; self.deltaPercent = deltaPercent; self.phase = phase
        }

        package var hklText: String { hkl.map { ZoneAxisText.label($0) } ?? "" }
        package var dExpectedKey: Double { dExpected ?? .infinity }
        package var deltaKey: Double { deltaPercent ?? .infinity }
        package var radiusMMKey: Double { radiusMM ?? .infinity }
        package var dynamicalKey: Double { dynamicalPercent ?? -1 }

        /// This row with the dynamical intensity of its hkl among `beams` (#911); the row as it is without beams.
        package func withDynamical(_ beams: DynamicalBeams?) -> SpotRow {
            var row = self
            row.dynamicalPercent = hkl.flatMap { beams?.intensities[$0] }.map { $0 * 100 }
            return row
        }
    }

    /// The rows of `outcome`'s spots that are still marked, numbered as the readout numbers them (`numbers`: a mark's id to its
    /// number), in the marks' order. A spot the orientation does not explain that sits on a spot double diffraction adds (`added`,
    /// #786; within the solver's tolerance, 1 % of |q| and at least 0.004 Å⁻¹, at Index's fitted scale) carries that spot's hkl, its
    /// d from `cell`, and the phase "<phase> · double diffraction". With the camera's pixel pitch (mm), R in mm is R px times it.
    package static func rows(_ outcome: Outcome, numbers: [UUID: Int], added: [AddedSpot] = [], cell: UnitCell? = nil,
                            pitchMM: Double? = nil) -> [SpotRow] {
        let pitch = pitchMM.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        // An added spot sits where the pattern shows it: at Index's scale and stretch, as the overlay draws it.
        let scale = outcome.scale ?? 1, stretch = outcome.stretch?.applying
        let shown = added.map { a -> (AddedSpot, SIMD2<Double>) in
            let q = scale * a.q
            return (a, stretch.map { $0 * q } ?? q)
        }
        let settings = ZoneAxisSolver.Settings()
        return outcome.spots.compactMap { s in
            guard let number = numbers[s.id] else { return nil }
            if s.hkl == nil, let cell {
                let window = max(settings.tolerance * s.qLength, settings.floor)
                let near = shown.map { a, q in (spot: a, distance: simd_distance(s.q, q)) }
                    .filter { $0.distance <= window }.min { $0.distance < $1.distance }
                if let a = near?.spot, case let d = cell.d(a.hkl), d.isFinite, d > 0 {
                    return SpotRow(id: s.id, number: number, hkl: a.hkl, radiusPx: s.radiusPx, radiusMM: pitch.map { s.radiusPx * $0 },
                                   q: s.qLength, d: s.d, dExpected: d,
                                   deltaPercent: 100 * (s.d - d) / d, phase: outcome.phase + doubleDiffractionPhase)
                }
            }
            return SpotRow(id: s.id, number: number, hkl: s.hkl, radiusPx: s.radiusPx, radiusMM: pitch.map { s.radiusPx * $0 },
                           q: s.qLength, d: s.d, dExpected: s.dListed,
                           deltaPercent: s.deltaPercent, phase: s.hkl == nil ? "" : outcome.phase)
        }.sorted { $0.number < $1.number }
    }

    /// What a row's phase adds when double diffraction explains the spot.
    package static let doubleDiffractionPhase = " · double diffraction"

    /// A spot double diffraction adds at an orientation (#786): its hkl and (qx, qy) at |g|, Å⁻¹.
    package struct AddedSpot: Sendable, Equatable {
        package let hkl: MillerIndex
        package let q: SIMD2<Double>
        package init(hkl: MillerIndex, q: SIMD2<Double>) { self.hkl = hkl; self.q = q }
    }

    /// The spots double diffraction adds within one crystal at `orientation` (DiffractoKit's `DoubleDiffraction.spots`), to Index's
    /// reach, with the excitation error σ the Simulation section sets.
    package static func addedSpots(structure: CrystalStructure, orientation: CrystalOrientation, volts: Double,
                                   sigma: Double) throws -> [AddedSpot] {
        let simulator = try SpotPatternSimulator(structure: structure, kMax: reach)
        return try DoubleDiffraction.spots(simulator: simulator, orientation: orientation, volts: volts,
                                           settings: SpotPatternSimulator.Settings(sigmaExcitationError: sigma))
            .added.compactMap { s in s.hkl.map { AddedSpot(hkl: $0, q: s.position) } }
    }

    /// The rows of a Simulation document's spots (#907): every kinematic spot drawn, strongest first, then the forbidden beams of
    /// a dynamical pattern (#1157; kinematical double diffraction's added spots have no intensity and are left out), R from the
    /// pattern's centre, q = R Δq, d = 1 / q, and R in mm = λ L |g| on a detector at camera length L. A simulated spot is its own
    /// reflection, so it has no misfit, and in the zero-order zone no expected d either. A reflection of an outer zone has a part of its g
    /// along the beam, which its place does not show: its row, and every row where the zone is not known, gives the d of its hkl in `cell` as
    /// the expected one.
    package static func simulatedRows(_ spots: [ZoneAxisOverlay.Spot], centreRow: Double, centreColumn: Double, deltaQ: Double,
                                      volts: Double, cameraLengthMM: Double, phase: String, cell: UnitCell) -> [SpotRow] {
        let lambda = RingCalibration.wavelengthAngstroms(volts: volts)
        func strongestFirst(_ a: ZoneAxisOverlay.Spot, _ b: ZoneAxisOverlay.Spot) -> Bool {
            a.intensity != b.intensity ? a.intensity > b.intensity : (a.hkl.h, a.hkl.k, a.hkl.l) < (b.hkl.h, b.hkl.k, b.hkl.l)
        }
        // The kinematical spots, then the forbidden beams a dynamical pattern gives (#1157, the hollow dots with an intensity),
        // named "<phase> · double diffraction" as Index names them. Kinematical double diffraction's rings have no intensity and
        // stay out (#907). A reflection of an outer zone says so, "<phase> · first-order Laue zone", and, well off
        // the sphere, "…, off the Ewald sphere".
        let kinematic = spots.filter { !$0.isDoubleDiffraction }.sorted(by: strongestFirst)
        let added = spots.filter { $0.isDoubleDiffraction && $0.intensity > 0 }.sorted(by: strongestFirst)
        return (kinematic + added).enumerated().map { i, spot in
            let r = hypot(spot.row - centreRow, spot.column - centreColumn)
            let q = r * deltaQ
            return SpotRow(id: simulatedID(spot.hkl), number: i + 1, hkl: spot.hkl, radiusPx: r,
                           radiusMM: lambda.isFinite && cameraLengthMM > 0 ? lambda * cameraLengthMM * q : nil,
                           q: q, d: q > 0 ? 1 / q : .infinity, dExpected: spot.laueZone == 0 ? nil : cell.d(spot.hkl), deltaPercent: nil,
                           phase: phase + (spot.laueZone.flatMap(LaueZones.name(ofOrder:)).map { " · \($0)" } ?? "")
                               + (spot.isOffSphere ? ", off the Ewald sphere" : "")
                               + (spot.isDoubleDiffraction ? doubleDiffractionPhase : ""), laueZone: spot.laueZone)
        }
    }

    /// A simulated spot's row id: the same hkl keeps its row (and its selection) as the orientation moves.
    private static func simulatedID(_ hkl: MillerIndex) -> UUID {
        func bytes(_ v: Int) -> (UInt8, UInt8, UInt8, UInt8) {
            let u = UInt32(bitPattern: Int32(truncatingIfNeeded: v))
            return (UInt8(u >> 24), UInt8((u >> 16) & 0xff), UInt8((u >> 8) & 0xff), UInt8(u & 0xff))
        }
        let h = bytes(hkl.h), k = bytes(hkl.k), l = bytes(hkl.l)
        return UUID(uuid: (0x53, 0x49, 0x4d, 0x00, h.0, h.1, h.2, h.3, k.0, k.1, k.2, k.3, l.0, l.1, l.2, l.3))
    }

    /// The Spots CSV's columns, the table's in its order.
    package static let csvColumns = "spot,hkl,R_px,R_mm,q_per_A,d_A,d_expected_A,delta_percent,phase"

    /// The Spots CSV: the file, the crystal and Index's line as `#` lines, then one line per row in the order given.
    /// `lineName` names the line: "index" for Index's answer, "simulation" for a Simulation document's settings.
    /// `centre` is the centre the rows were measured about (Index's, #1205), written as its own line when given.
    package static func csv(rows: [SpotRow], fileName: String, line: String, lineName: String = "index",
                            centre: (row: Double, column: Double)? = nil) -> String {
        func g(_ v: Double?) -> String { v.map { String(format: "%.9g", $0) } ?? "" }
        var lines = [
            "# \(AppName.writer) diffraction spots",
            "# file: \(CSVText.headerValue(fileName))",
            "# \(lineName): \(CSVText.headerValue(line))",
        ]
        if let centre { lines.append("# centre: row \(g(centre.row)), column \(g(centre.column)) px (the centre these spots were measured about)") }
        lines.append(csvColumns)
        for r in rows {
            // The hkl as plain signed integers ("1 -1 1"): a reader parses it without the overbar.
            let hkl = r.hkl.map { "\($0.h) \($0.k) \($0.l)" } ?? ""
            lines.append(["\(r.number)", hkl, g(r.radiusPx), g(r.radiusMM), g(r.q), g(r.d), g(r.dExpected), g(r.deltaPercent),
                          CSVText.quoted(r.phase)].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: More room

    /// An agreement from which the strict match stands as it is: the few spots left are not worth a looser one.
    package static let wellExplained = 0.95
    /// The largest stretch of the detector looked for (long axis over short, less 1). Projector distortions are a few percent; the public
    /// MgO and zirconium patterns of Zenodo 11284654 have 4 to 5 %.
    package static let stretchLimit = 0.08
    /// Two orientations this near are the same answer, radians: 2°, py4DSTEM's template step.
    package static let sameOrientation = 2 * Double.pi / 180

    /// The wider window's floor, px: one pixel, or 15 % of a disc's radius, as a disc's centre is found no better than its uneven filling lets it.
    /// Rounded to a quarter pixel: patterns of one camera length then share an indexer (`PatternIndexerCache`).
    package static func roomyFloor(discRadius: Double?) -> Double { max(1, (0.15 * (discRadius ?? 0) * 4).rounded() / 4) }

    /// The radius of the pattern's discs, px; nil for a pattern of sharp spots (`DiscSpots`).
    package static func discRadius(pattern: DiffractionPattern, centre: DiffractionCentre, marks: [Mark]) -> Double? {
        let at = SIMD2(centre.row, centre.column)
        guard at.x.isFinite, at.y.isFinite, at.x >= 0, at.x <= Double(pattern.height - 1), at.y >= 0, at.y <= Double(pattern.width - 1),
              let radius = DiscSpots.beamRadius(pattern: pattern, centre: at), radius >= DiscSpots.discRadiusThreshold else { return nil }
        let brightest = marks.sorted { ($0.intensity ?? 0) > ($1.intensity ?? 0) }.prefix(5).map { SIMD2($0.row, $0.column) }
        return DiscSpots.reflectionsAreDiscs(pattern: pattern, brightest: brightest, beamRadius: radius) ? radius : nil
    }

    // MARK: Settings and solutions (#787)

    /// Fit scale's window: Index fits the measured |q| over |g| within ±3 % (the kit's default), or holds it at 1 when Fit scale is off.
    package static let scaleWindow = 0.03

    /// The kit's floor on how far a spot may sit from its reflection, Å⁻¹ (`ZoneAxisSolver.Settings.floor`'s default).
    package static let kitFloor = 0.004
    /// A found spot's centre is good to about this many pixels on a small frame (the nanowire demo's scatter is 0.35 px): the floor
    /// of Index's window is half a pixel of the pattern's scale, never below the kit's.
    package static let floorPixels = 0.5

    /// The solver's settings for Index: the room's Tolerance (% of |q|) and a floor of half a pixel at `deltaQ` (Å⁻¹ per pixel), so a
    /// small detector frame whose spots are good to a fraction of a pixel, not to 1 % of |q|, is matched as pyxem's vector matching
    /// matches it (a magnitude tolerance in pixels); the scale window open (Fit scale on) or shut. `floorPixels`: `roomyFloor` for the
    /// match with more room.
    package static func solverSettings(fitScale: Bool, tolerancePercent: Double = 1, deltaQ: Double? = nil,
                                       floorPixels: Double = floorPixels) -> ZoneAxisSolver.Settings {
        let floor = max(kitFloor, floorPixels * (deltaQ.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0))
        return ZoneAxisSolver.Settings(tolerance: max(tolerancePercent, 0.01) / 100, floor: floor, scaleWindow: fitScale ? scaleWindow : 0)
    }

    /// The most solutions the Index section steps through.
    package static let solutionLimit = 5

    /// The orientations a person can step through: the best, then the others Index lists, at most five.
    package static func solutions(_ o: Outcome) -> [Solution] {
        guard let best = o.orientation else { return [] }
        return Array(([Solution(orientation: best, scale: o.scale ?? 1, stretch: o.stretch)] + o.alternatives).prefix(solutionLimit))
    }

    // MARK: Words

    /// "[001]", "[1̄10]", "[10 0 1]": the zone axis as the header writes it (the hkl label's digits and bars).
    package static func zoneText(_ uvw: SIMD3<Int>) -> String { "[" + ZoneAxisText.label(MillerIndex(uvw.x, uvw.y, uvw.z)) + "]" }

    /// "Al · 2.1° from [001]", or "Al [001]" within 0.5° of the zone axis (`angle` in radians). `locale`: the reader's for the
    /// header row ("2,1°" in de_DE), the point for the CSV and the door (#1039).
    package static func place(phase: String, zoneAxis uvw: SIMD3<Int>, angle: Double, locale: Locale = UnitDisplay.point) -> String {
        let degrees = angle * 180 / .pi
        return degrees < 0.5 ? "\(phase) \(zoneText(uvw))"
            : "\(phase) · \(UnitDisplay.fixed(degrees, places: 1, locale: locale))° from \(zoneText(uvw))"
    }

    /// What the header adds when clicked spots gave the answer.
    package static let zoneAxisOnlyNote = "zone axis only: clicked spots carry no intensities, so the tilt needs Index on found spots"

    /// "tilt uncertain by at least 1.5°": the angle off the zone axis is known no better than this.
    package static func tiltText(_ spread: Double, locale: Locale = UnitDisplay.point) -> String {
        spread.isFinite ? "tilt uncertain by at least \(UnitDisplay.fixed(spread * 180 / .pi, places: 1, locale: locale))°" : "tilt uncertain"
    }

    /// "the spots are centred 1.2 px off the centre: check the centre".
    package static func centreText(_ offset: Double, locale: Locale = UnitDisplay.point) -> String {
        "the spots are centred \(UnitDisplay.fixed(offset, places: 1, locale: locale)) px off the centre: check the centre"
    }

    /// "stretched 5.0 %, so d is off by up to 2.5 %"; without a stretch, that an answer worth reading rests on spots farther off.
    package static func roomText(_ o: Outcome, locale: Locale = UnitDisplay.point) -> String? {
        if let stretch = o.stretch {
            // Along the long axis q reads √ratio too large, along the short one as much too small.
            let off = 100 * (stretch.ratio.squareRoot() - 1)
            return "stretched \(UnitDisplay.fixed(100 * (stretch.ratio - 1), places: 1, locale: locale)) %, so d is off by up to "
                + "\(UnitDisplay.fixed(off, places: 1, locale: locale)) %"
        }
        switch o.verdict {
        case .possible, .tied, .unsure: return o.needsRoom ? "the spots fit only loosely" : nil
        default: return nil
        }
    }

    /// "at twice the scale 20 of 20 spots are explained: check the calibration".
    package static func hintText(_ hint: ScaleHint) -> String {
        "at \(hint.factor > 1 ? "twice" : "half") the scale \(hint.explained) of \(hint.indexed) spots are explained: check the calibration"
    }

    /// What the outcome says to check before it is used: the centre, then the scale; empty for neither.
    package static func checks(_ o: Outcome, locale: Locale = UnitDisplay.point) -> [String] {
        [o.centreOffset.map { centreText($0, locale: locale) }, o.scaleHint.map(hintText)].compactMap { $0 }
    }

    /// The header's line: "Al · 2.1° from [001] · 22 of 24 spots explained · misfit 0.07 %", "Al [001] · …" within 0.5° of
    /// the zone axis, the verdict's words before it when it is not a plain find. `locale`: the reader's on screen, the point (the
    /// default) in the CSV and the door's answer (#1039).
    package static func header(_ o: Outcome, locale: Locale = UnitDisplay.point) -> String {
        var place: String?
        if let uvw = o.zoneAxis, let angle = o.zoneAxisAngle { place = Self.place(phase: o.phase, zoneAxis: uvw, angle: angle, locale: locale) }
        var facts: [String] = []
        if o.orientation != nil {
            facts.append("\(o.explained) of \(o.indexed) spots explained")
            if let m = o.misfitPercent { facts.append("misfit \(UnitDisplay.fixed(m, places: 2, locale: locale)) %") }
        }
        if let room = roomText(o, locale: locale) { facts.append(room) }
        if let wide = o.wideTilt { facts.append(tiltText(wide, locale: locale)) }
        if o.zoneAxisOnly, o.orientation != nil { facts.append(zoneAxisOnlyNote) }
        // What to check, the same with an orientation or without one.
        let advice = checks(o, locale: locale).map { " · " + $0 }.joined()
        let tail = facts.map { " · " + $0 }.joined() + advice
        switch o.verdict {
        case .found:
            return (place ?? o.phase) + tail
        case .possible:
            return "\(place ?? o.phase) · possible" + tail
        case .poor:
            return "\(place ?? o.phase) · found but poor" + tail
        case .tied(let n):
            return "\(place ?? o.phase) · tied: \(countText(n)) explain the pattern equally" + tail
        case .unsure(let n):
            return "\(place ?? o.phase) · \(unsureText(n))" + tail
        case .scaleAtLimit:
            return "\(place ?? o.phase) · \(scaleLimitText(o, locale: locale))" + tail
        case .oneRow:
            return "\(o.phase) · one row: \(oneRowText)" + advice
        case .notFound(let why):
            return "\(o.phase) · not found: \(why)" + advice
        }
    }

    /// What to check before the answer is used, in a word or two: the scale before the centre; nil for neither.
    package static func checkWord(_ o: Outcome) -> String? {
        o.scaleHint != nil ? "check the scale" : o.centreOffset != nil ? "check the centre" : nil
    }

    /// How well a plain find knows its tilt, in a word or two; nil when it does. "tilt uncertain" (`wideTilt`), or "zone axis only" for clicked spots.
    package static func tiltWord(_ o: Outcome) -> String? {
        if o.wideTilt != nil { return "tilt uncertain" }
        return o.zoneAxisOnly && o.orientation != nil ? "zone axis only" : nil
    }

    /// Why the answer is no plain find, as a sentence; nil for one.
    package static func verdictSentence(_ o: Outcome, locale: Locale = UnitDisplay.point) -> String? {
        switch o.verdict {
        case .found: nil
        case .poor: "found but poor: the orientation explains too little of the pattern, or rests on few spots"
        case .possible: "possible: a wrong crystal can fit this well too; confirm it with a second pattern"
        case .tied(let n): "tied: \(countText(n)) explain the pattern equally"
        case .unsure(let n): unsureText(n)
        case .scaleAtLimit: scaleLimitText(o, locale: locale)
        case .oneRow: oneRowText
        case .notFound(let why): why
        }
    }

    /// "3 orientations"; "7 orientations (5 listed)" with more than a person can step through.
    private static func countText(_ count: Int) -> String {
        "\(count) orientations" + (count > solutionLimit ? " (\(solutionLimit) listed)" : "")
    }

    private static func unsureText(_ count: Int) -> String {
        "unsure between \(countText(count)): a looser match explains more spots with another one than the strict match"
    }

    private static let oneRowText = "the spots lie on one row through the beam, which fixes no zone axis"

    /// "scale at its limit (+3.0 %): check the calibration".
    private static func scaleLimitText(_ o: Outcome, locale: Locale) -> String {
        let percent = o.scale.map { s -> String in
            let text = UnitDisplay.fixed(100 * (s - 1), places: 1, locale: locale)
            return text.hasPrefix("-") ? text : "+" + text
        } ?? "?"
        return "scale at its limit (\(percent) %): check the calibration"
    }
}

/// The indexers built so far (`PatternOrientation`: its template library is the costly part, about a second), by crystal, beam energy and
/// spot window, so a second Index on any open pattern of the same crystal starts at once. A crystal has up to two, the strict one and the
/// one with more room; the six used last are kept.
package nonisolated final class PatternIndexerCache: @unchecked Sendable {
    package static let shared = PatternIndexerCache()
    private let lock = NSLock()
    private var entries: [(key: String, indexer: PatternOrientation)] = []
    private let capacity = 6

    package init() {}

    /// The indexer under `key`, built by `build` (outside the lock) when there is none.
    package func indexer(key: String, build: () throws -> PatternOrientation) throws -> PatternOrientation {
        lock.lock()
        if let i = entries.firstIndex(where: { $0.key == key }) {
            let hit = entries.remove(at: i)
            entries.append(hit)
            lock.unlock()
            return hit.indexer
        }
        lock.unlock()
        let built = try build()
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll { $0.key == key }
        entries.append((key, built))
        if entries.count > capacity { entries.removeFirst(entries.count - capacity) }
        return built
    }
}
