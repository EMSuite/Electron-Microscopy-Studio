//
//  DiffractionLabels.swift
//  Role: what the pattern's words are once Index has run (#1045, Paul's design review of 25 Nov 2026). After Index on silicon [110]
//        every found spot carried "d 1,045 Å · (511)+(333)" and every simulated spot its hkl: 52 spots of labels collided across the
//        picture, and nothing on it said what its marks were. Now the found spots' d labels are drawn for the selected row and the
//        spot under the pointer only (the table under the pattern lists them all; the rings keep theirs, there are few), the hkl
//        labels follow the `hkl labels` pop-up (`HKLLabelPlacement`), and the key of the marks stands in the pattern's header while the
//        predicted spots are drawn, in the picture's corner where the header is too narrow (`DiffractionHeaderPlan`). Pure, so the tests
//        read the policy as data.
//

import Foundation
import ImagoCore
import ShellControls
import SwiftUI
import TEMCore

/// Which measured marks carry their d label.
nonisolated enum DiffractionMarkLabels {
    /// How near the pointer a found spot's centre must be for its label, points: the ring and a little.
    static let hoverReach = 10.0
    /// From a fitted ring's line, and from a found spot's own ring, to the word beside it, points.
    static let ringOffset: CGFloat = 6
    static let spotOffset: CGFloat = SpotMark.ringRadius + 4

    /// The marks whose label is drawn: every ring, the selected spot, and the spot nearest the pointer within `hoverReach`.
    static func labelled(rings: [UUID], spots: [(id: UUID, point: SIMD2<Double>)], selection: UUID?,
                         pointer: SIMD2<Double>?) -> Set<UUID> {
        var out = Set(rings)
        if let selection, spots.contains(where: { $0.id == selection }) { out.insert(selection) }
        if let pointer {
            let near = spots.map { spot -> (id: UUID, distance: Double) in
                let d = spot.point - pointer
                return (spot.id, (d * d).sum().squareRoot())
            }
            .filter { $0.distance <= hoverReach }
            .min { $0.distance < $1.distance }
            if let near { out.insert(near.id) }
        }
        return out
    }

    /// The d beside a ring or a found spot: "d 2.355 Å · {111}"; empty without a scale.
    static func word(for row: DiffractionReadoutRow) -> String {
        guard let d = row.d else { return "" }
        return "d \(Num.fixed(d, 3)) Å" + (row.family.map { " · \($0)" } ?? "")
    }

    /// How wide a word of the pattern's is taken to be, on the wide side: which side of its mark it stands on and what keeps clear of it go
    /// by the same number.
    static func width(of word: String) -> CGFloat { CGFloat(word.count) * PicturePlates.labelCharacter }

    /// The plate of `word` beside a mark at `at`, where `beside` puts it; empty for no word.
    static func plate(of word: String, beside at: CGPoint, offset: CGFloat, within limit: CGFloat) -> CGRect {
        guard !word.isEmpty else { return .zero }
        let width = width(of: word), place = beside(at, width: width, within: limit, offset: offset)
        return CGRect(x: place.anchor == .leading ? place.point.x : place.point.x - width, y: place.point.y - PicturePlates.labelHeight / 2,
                      width: width, height: PicturePlates.labelHeight)
    }

    /// Where a word of `width` sits beside a mark at `at` (#1090): `offset` to its right, or as far to its left, ending there, where it
    /// would run past the pattern's right edge (`limit`), so "d 2.355 Å · {111}" is never cut by the edge.
    static func beside(_ at: CGPoint, width: CGFloat, within limit: CGFloat, offset: CGFloat = ringOffset) -> (point: CGPoint, anchor: UnitPoint) {
        if at.x + offset + width <= limit { return (CGPoint(x: at.x + offset, y: at.y - 8), .leading) }
        return (CGPoint(x: at.x - offset, y: at.y - 8), .trailing)
    }
}

/// The key of the marks on the pattern: which entries there are, and its shorter forms for a narrow header.
nonisolated enum DiffractionLegend {
    nonisolated struct Entry: Equatable, Sendable {
        let mark: SpotMark
        /// The hollow mark of a predicted spot that double diffraction adds.
        var isHollow = false
        let text: String
        /// The entry in full, for the tooltip and VoiceOver: "ring: a found spot".
        let spoken: String
    }

    static let foundWord = "found"
    static let unexplainedWord = "unexplained"
    static let predictedWord = "predicted"
    static let precipitateWord = "precipitate"
    static let addedWords = (full: "double diffraction", short: "double")

    /// The marks Index left unexplained: the found spots whose row in Index's table has no hkl.
    static func unexplained(in rows: [PatternIndexing.SpotRow]) -> Set<UUID> {
        Set(rows.filter { $0.hkl == nil }.map(\.id))
    }

    /// The key's entries: none while no predicted spot is drawn; the found ring when spots were found, the unexplained one when Index left
    /// any, then the predicted dot with the phase's name, and the hollow one when double diffraction adds spots. `variants` is the precipitate
    /// whose variants are drawn: its diamond, and the hollow one for what double diffraction adds between the two crystals.
    static func entries(overlayShown: Bool, phase: String, hasFound: Bool, hasUnexplained: Bool, hasDoubleDiffraction: Bool = false,
                        variants: (name: String, hasAdded: Bool)? = nil) -> [Entry] {
        guard overlayShown || variants != nil else { return [] }
        var entries: [Entry] = []
        if hasFound { entries.append(Entry(mark: .found, text: foundWord, spoken: "ring: a found spot")) }
        if hasFound, hasUnexplained {
            entries.append(Entry(mark: .unexplained, text: unexplainedWord, spoken: "dashed orange ring: a found spot that Index did not explain"))
        }
        if overlayShown {
            entries.append(Entry(mark: .predicted, text: phase, spoken: "dot: a spot predicted for \(phase), hidden where a found ring stands on it"))
        }
        if overlayShown, hasDoubleDiffraction {
            entries.append(Entry(mark: .predicted, isHollow: true, text: addedWords.full, spoken: "hollow dot: a spot that only double diffraction gives"))
        }
        if let variants {
            entries.append(Entry(mark: .secondPhase, text: variants.name, spoken: "diamond: a spot predicted for the variants of \(variants.name)"))
        }
        if let variants, variants.hasAdded {
            entries.append(Entry(mark: .secondPhase, isHollow: true, text: addedWords.full,
                                 spoken: "hollow diamond: a spot that only double diffraction between the two crystals gives"))
        }
        return entries
    }

    /// The key's forms for the header, the fullest first: a phase's name gives way to a shorter word, then "found" goes (a plain ring
    /// about a spot says it). An entry goes whole, never a cut word, and the marks a reader cannot guess are named in every form.
    static func forms(_ entries: [Entry]) -> [[Entry]] {
        let short = entries.map { entry in
            if entry.isHollow { return Entry(mark: entry.mark, isHollow: true, text: addedWords.short, spoken: entry.spoken) }
            let word = entry.mark == .predicted ? predictedWord : entry.mark == .secondPhase ? precipitateWord : entry.text
            return entry.text.count > word.count ? Entry(mark: entry.mark, text: word, spoken: entry.spoken) : entry
        }
        return [entries, short, short.filter { $0.mark != .found }].reduce(into: []) { forms, form in if forms.last != form { forms.append(form) } }
    }

    /// The whole key in words, one line an entry.
    static func spoken(_ entries: [Entry]) -> String { entries.map(\.spoken).joined(separator: "\n") }
}

/// What the pattern's header shows in a panel of a given width. The order in which the parts are kept: the panel's name, whole; the key of the
/// marks, for nothing else says what they are; the orientation set by hand; Δq; the tool in hand, with its hint. Each is there whole or not
/// at all. A key without room in the header stands on the picture, so it is never missing. Index's answer is not here: the line above the
/// panes and the step list have it, and it cut the name to "F" and pushed the key out. The widths are estimates on the wide side, so what
/// the plan shows always fits.
nonisolated struct DiffractionHeaderPlan: Equatable, Sendable {
    nonisolated enum Tool: Equatable, Sendable { case withHint, nameOnly, hidden }

    /// The key's entries in the header.
    let key: [DiffractionLegend.Entry]
    /// The key's entries on the picture, when no form of it fits in the header.
    let keyOnPicture: [DiffractionLegend.Entry]
    let showsPlace: Bool
    let showsScale: Bool
    let tool: Tool

    /// - Parameters:
    ///   - width: The panel's width, points.
    ///   - place: The orientation set by hand, or nil.
    ///   - scale: Δq in words.
    ///   - tool: The name of the tool in hand and what to do with it; nil without tools.
    init(width: CGFloat, entries: [DiffractionLegend.Entry], place: String?, scale: String, tool: (name: String, hint: String)?) {
        var room = width - Self.fixedWidth
        func takes(_ part: CGFloat) -> Bool {
            guard part <= room else { return false }
            room -= part
            return true
        }
        let form = DiffractionLegend.forms(entries).first { takes(Self.keyWidth($0)) }
        key = form ?? []
        keyOnPicture = form == nil ? entries : []
        // From here on a part that is left out leaves out those after it, so a wider panel never swaps one for another.
        showsPlace = place.map { takes(Self.gap + CGFloat($0.count) * Self.calloutCharacter) } ?? false
        showsScale = (place == nil || showsPlace) && takes(Self.gap + CGFloat(scale.count) * Self.captionCharacter)
        let name = tool.map { Self.spacing + CGFloat($0.name.count) * Self.boldCharacter } ?? 0
        let hint = tool.map { CGFloat($0.hint.count + 2) * Self.calloutCharacter } ?? 0
        self.tool = tool == nil || !showsScale || name > room ? .hidden : name + hint <= room ? .withHint : .nameOnly
    }

    /// The panel's padding, its name in the headline, the figure handle and the spaces between them.
    private static let fixedWidth: CGFloat = 124
    private static let spacing: CGFloat = 8
    /// Between the key, the orientation and Δq.
    static let gap: CGFloat = 12
    /// Between two entries of the key, and between an entry's mark and its word.
    static let entrySpacing: CGFloat = 10
    static let markSpacing: CGFloat = 4
    /// The widest a character of the system font is on average in a word or a number: caption, callout, callout semibold.
    private static let captionCharacter: CGFloat = 6.2
    private static let calloutCharacter: CGFloat = 6.6
    private static let boldCharacter: CGFloat = 7.2

    private static func keyWidth(_ entries: [DiffractionLegend.Entry]) -> CGFloat {
        entries.reduce(0) { $0 + keyMark + markSpacing + CGFloat($1.text.count) * captionCharacter } + CGFloat(max(entries.count - 1, 0)) * entrySpacing
    }

    /// The side of a mark's sample (`SpotMarkSample`).
    static let keyMark: CGFloat = 16

    /// From the picture's corner to the key's plate.
    static let keyMargin: CGFloat = 6

    /// Where the key's plate stands on the picture, points from its top leading corner: the names of the spots keep clear of it.
    static func keyPlate(_ entries: [DiffractionLegend.Entry]) -> CGRect {
        let longest = entries.map(\.text.count).max() ?? 0, rows = CGFloat(entries.count)
        return CGRect(x: keyMargin, y: keyMargin,
                      width: 2 * PictureLook.horizontalPadding + 18 + CGFloat(longest) * PicturePlates.labelCharacter,
                      height: 2 * PictureLook.verticalPadding + rows * 14 + max(rows - 1, 0) * 4)
    }
}

/// Where the words that stand on a picture whatever is marked on it have their plates, points from its top leading corner. Estimates on the
/// wide side: a name or a number that keeps clear of the plate keeps clear of the words.
nonisolated enum PicturePlates {
    /// The widest a character of a picture's label is on average, and of the scale bar's number; the height of a line of each.
    static let labelCharacter: CGFloat = 6.8, labelHeight: CGFloat = 15
    private static let barCharacter: CGFloat = 7.8, barLine: CGFloat = 16
    /// From the picture's edge to the scale bar's plate (`PaneFooter`), and to the zoom badge in the top corner.
    static let footerMargin: CGFloat = 8, badgeMargin: CGFloat = 6

    /// The corners a scale bar can stand in, first the one it stands in where no mark is in its way. The fourth is the zoom's.
    enum Corner: CaseIterable, Sendable {
        case bottomLeading, topLeading, topTrailing

        var alignment: Alignment {
            switch self {
            case .bottomLeading: .bottomLeading
            case .topLeading: .topLeading
            case .topTrailing: .topTrailing
            }
        }
    }

    /// The scale bar's plate in a corner of a picture of `size`.
    @MainActor static func scaleBar(unitsPerPoint: Double, unit: String, in size: CGSize, at corner: Corner = .bottomLeading) -> CGRect {
        guard unitsPerPoint > 0, unitsPerPoint.isFinite else { return .zero }
        let length = ScaleBarMath.nice125(unitsPerPoint * ScaleBar.targetPoints), shown = ScaleBarMath.ladder(length, unit: unit)
        let words = CGFloat(ScaleBar.format(shown.value).count + 1 + shown.unit.count) * barCharacter
        // The number over the bar, 3 points apart, the bar 3 points thick.
        let height = barLine + 6 + 2 * PictureLook.verticalPadding
        let width = max(CGFloat(length / unitsPerPoint), words) + 2 * PictureLook.horizontalPadding
        return CGRect(x: corner == .topTrailing ? size.width - footerMargin - width : footerMargin,
                      y: corner == .bottomLeading ? size.height - footerMargin - height : footerMargin, width: width, height: height)
    }

    /// What the zoom buttons in the corner of a pane (`pictureZoomControl`) take of its picture, which hangs from the pane's top in the middle
    /// of its width (`LayoutPolicy.pictureAlignment`); empty where they stand beside it or under it.
    static func zoomButtons(over picture: CGSize, in pane: CGSize) -> CGRect {
        let corner = PictureControlMetrics.zoomCorner
        let buttons = CGRect(origin: CGPoint(x: (pane.width + picture.width) / 2 - corner.width, y: pane.height - corner.height), size: corner)
        let covered = buttons.intersection(CGRect(origin: .zero, size: picture))
        return covered.isEmpty ? .zero : covered
    }

    /// The zoom badge's plate in the top trailing corner.
    static func zoomBadge(_ text: String, in size: CGSize) -> CGRect {
        let width = CGFloat(text.count) * labelCharacter + 2 * PictureLook.horizontalPadding
        return CGRect(x: size.width - badgeMargin - width, y: badgeMargin, width: width, height: labelHeight + 2 * PictureLook.verticalPadding)
    }
}

/// The `hkl labels` pop-up's words.
nonisolated enum DiffractionLabelWords {
    static let modeHelp = "Which simulated spots carry their hkl: Strongest labels up to \(HKLLabelPlacement.strongestCap) of the "
        + "\(HKLLabelPlacement.strongestTried) brightest, All every spot with room for it, None none. A label never covers another, a mark or the centre's"
}
