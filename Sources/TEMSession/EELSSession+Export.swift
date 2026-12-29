//
//  EELSSession+Export.swift
//  Role: the EELS room's CSV, MSA and method JSON exports (the Maps… figure is the app's `EELSSession.figureContent`), made from
//        what the room shows: the t/λ map's diagnostics CSV, the results table as a CSV (the selected region's rows, else the whole
//        map's, with the thickness line, the fit's method footer, its deconvolution and its fit quality), the shown spectrum as a CSV
//        and as an EMSA/MAS file, the kept regions' rows, and the method JSON (the t/λ map, or why there is none, with the Deconvolve
//        stage's record and the edge fit's parameters). The state they read is `EELSSession`'s (EELSSession.swift).
//
//  Nothing here makes a number: the texts are `EELSExports`', `EELSCompute`'s, `EELSRoomFormat`'s and `EELSDeconvolveCompute`'s
//  (TEMCore/EELS), written from the numbers the stages put on screen and, in the MSA file, the microscope values the file states
//  or the user typed (the stage tilt is the file's, which nothing computes with).
//

import Foundation
import SpectroEELS
import TEMCore

extension EELSSession {
    // MARK: Export

    private static let posix = Locale(identifier: "en_US_POSIX")

    /// The thickness map pixel by pixel; nil for a file with only a core loss, whose t/λ and I₀ would be numbers without a meaning (#1385).
    package var diagnosticsCSV: String? { onlyCoreLoss ? nil : map.map { EELSCompute.diagnosticsCSV($0, fileName: fileName, caveat: mapWarning(locale: Self.posix)) } }
    /// The results table as the room shows it (the plot's region): nil before a fit.
    package var resultsCSV: String? {
        let rows = resultRows
        guard !rows.isEmpty, let plot else { return nil }
        let thickness = EELSRoomFormat.thicknessLine(plot.thickness, lambdaNM: map?.meanFreePathNM, lambdaSource: EELSRoomFormat.lambdaSource(meanFreePath),
                                                     onlyCoreLoss: onlyCoreLoss, locale: Self.posix)
            + (plot.thicknessWarning == nil ? "" : mapWarning(locale: Self.posix).map { " · " + $0 } ?? "")
        return EELSExports.resultsCSV(rows, fileName: fileName, regionName: plot.regionName, thickness: thickness, method: recordedFitFooter,
                                      deconvolution: modelDeconvolution.map(Self.deconvolutionRecord),
                                      quality: resultQuality.map { EELSRoomFormat.fitQuality($0, locale: Self.posix) })
    }

    /// The deconvolution as the results CSV records it: the line (its FWHM in en_US_POSIX, as `parameters` writes `fwhm_eV`), then its
    /// parameters as key=value.
    private static func deconvolutionRecord(_ d: EELSDeconvolutionResult) -> String {
        EELSDeconvolveCompute.recordLine(d) + "; " + EELSDeconvolveCompute.parameters(d).sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }
    /// The shown spectrum (the selected region's, else the whole map's), with the model where the fit holds one.
    package var spectrumCSV: String? { plot.map { EELSExports.spectrumCSV($0, fileName: fileName) } }
    /// The kept regions' rows; nil without a region.
    package var regionsCSV: String? { pinRows.isEmpty ? nil : EELSExports.regionsCSV(pinRows, fileName: fileName, caveat: pinRowsWarning) }
    /// Whether there is a method to record: an alignment, a thickness map, an edge fit, or a file with only a core loss (whose record says it has
    /// no thickness).
    package var hasMethodRecord: Bool { hasImage && (onlyCoreLoss || alignment != nil || map != nil || model != nil) }
    /// The method JSON (`EELSCompute.methodJSON`), with its SHA-256. A file with only a core loss records no thickness map, in the Maps control's words.
    package var methodJSON: String? {
        guard hasMethodRecord, let image = source?.image else { return nil }
        let thickness = onlyCoreLoss ? nil : map
        let why = thickness == nil ? (onlyCoreLoss ? nil : failure) ?? mapsAvailability.disabledReason(.tOverLambda) : nil
        return EELSCompute.methodJSON(thickness, darkLevel: darkLevel, fileName: fileName, origin: source?.origin ?? "", width: image.nx, height: image.ny, thicknessUnavailable: why,
                                      alignment: alignmentRecord, deconvolution: stageRecord, fit: fitParameters)
    }

    /// The Align stage as the method JSON records it (#1276): the thickness, the deconvolution and the fit were made on the aligned cubes,
    /// which a file of the stored counts does not hold. nil before Align.
    private var alignmentRecord: [String: Any]? {
        guard let alignment, let with = alignedWith else { return nil }
        let searched = alignmentNotes.takenForPeakEV.map { EELSAlignChoice.around($0) } ?? with.signalRangeEV
        return ["method": "zero-loss peak alignment (exSpy align_zero_loss_peak)",
                "signal_range_low_eV": searched.lowerBound, "signal_range_high_eV": searched.upperBound,
                "crop": with.crop, "subpixel": alignment.shiftEV.count > 1 && alignmentNotes.coarseOnly == nil, "masked_pixels_without_counts": alignmentNotes.emptyPixels,
                "crop_cuts_the_zero_loss_peak": alignmentNotes.cropCutsThePeak, "peak_outside_signal_range": alignmentNotes.peakOutsideEV != nil,
                "taken_for_zero_loss_peak_eV": alignmentNotes.takenForPeakEV.map { $0 as Any } ?? NSNull(),
                "channels_kept": alignment.aligned.channels,
                "offset_after_eV": alignment.aligned.energyOffsetEV, "state": alignState.word]
    }
    /// The shown spectrum as an EMSA/MAS file (`EELSExports.spectrumMSA`): the core loss when the file has one, else the low loss, with the beam energy and
    /// the angles the room uses and the stage tilt the file states. Nil before there is a spectrum.
    package func spectrumMSA() throws -> Data? {
        guard let plot else { return nil }
        let microscope = EELSExports.MSAMicroscope(beamEnergyKeV: beamEnergyKeV, convergenceMrad: convergenceMrad,
                                                   collectionMrad: collectionMrad, alphaTiltDegrees: source?.alphaTiltDegrees)
        return try EELSExports.spectrumMSA(plot, fileName: fileName, microscope: microscope)
    }

    /// The Deconvolve stage as the method JSON records it: the chosen method's result with its parameters and whether it is current; nil when Off or not run.
    private var stageRecord: [String: Any]? {
        guard deconvolutionChoice != .off, let d = deconvolution, d.choice.kind == deconvolutionChoice.kind else { return nil }
        var record = EELSDeconvolveCompute.parameters(d)
        record["state"] = deconvolveState.word
        return record
    }
}
