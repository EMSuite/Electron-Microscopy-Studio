//
//  RipplePlant.swift
//  A small Ripple map (`.rpl` and `.raw`) and a spectrum (`.msa`) of the same measurement, written for the tests (#1403).
//

import Foundation

nonisolated enum RipplePlant {
    /// A map of 3 x 2 pixels and `depth` channels as AZtec writes one: size and number type, nothing else. Pixel p, channel c holds 10 p + c.
    @discardableResult
    static func write(_ name: String, in folder: URL, recordBy: String = "vector", type: String = "unsigned", length: Int = 1, depth: Int = 4,
                      extra: String = "", raw: Data? = nil, count: (Int, Int) -> Int = { 10 * $0 + $1 }) throws -> URL {
        let header = "key\tvalue\nwidth\t3\nheight\t2\ndepth\t\(depth)\noffset\t0\ndata-length\t\(length)\ndata-type\t\(type)\n"
            + "byte-order\t\(length == 1 ? "dont-care" : "little-endian")\nrecord-by\t\(recordBy)\n" + extra
        var bytes = Data()
        let bySpectrum = (0..<6).flatMap { p in (0..<depth).map { c in (p, c) } }, byImage = (0..<depth).flatMap { c in (0..<6).map { p in (p, c) } }
        for (p, c) in recordBy == "vector" ? bySpectrum : byImage {
            withUnsafeBytes(of: Int64(count(p, c)).littleEndian) { bytes.append(contentsOf: $0.prefix(length)) }
        }
        let url = folder.appendingPathComponent(name + ".rpl")
        try Data(header.utf8).write(to: url)
        try (raw ?? bytes).write(to: folder.appendingPathComponent(name + ".raw"))
        return url
    }

    /// 10 eV a channel from -100 eV, at 15 kV.
    @discardableResult
    static func writeSpectrum(_ name: String, in folder: URL, channels: Int = 4, units: String = "keV") throws -> URL {
        let url = folder.appendingPathComponent(name + ".msa")
        let head = ["#FORMAT      : EMSA/MAS Spectral Data File", "#VERSION     : 1.0", "#TITLE       : one pixel", "#NPOINTS     : \(channels)",
                    "#NCOLUMNS    : 1", "#XUNITS      : \(units)", "#YUNITS      : counts", "#DATATYPE    : XY", "#XPERCHAN    : 0.01",
                    "#OFFSET      : -0.1", "#SIGNALTYPE  : EDS", "#BEAMKV      : 15.0", "#SPECTRUM    : "]
        let rows = (0..<channels).map { "\(Double($0) * 0.01 - 0.1), 1.0" }
        try Data((head + rows + ["#ENDOFDATA   : "]).joined(separator: "\r\n").utf8).write(to: url)
        return url
    }
}
