//
//  Exports.swift
//  Role: TEMCore re-exports the three targets below it, so TEMSession, the app and the tests keep one `import TEMCore`: TEMBase (the app
//        name, the calibrated image and its pixels, unit display, text lines, checked conversions, a scan row's parallel work, the
//        words for an error), TEMImages (the image readers the iPad app shares, #1302) and TEMSEM (the SEM program's ports, #849).
//        Inside TEMCore each file imports them itself.
//

@_exported import TEMBase
@_exported import TEMImages
@_exported import TEMSEM
// The orientation maths TEMSEM's own `Orientation/` held until #850 (DiffractoKit 0.25.0): re-exported as TEMSEM's were, so a file that
// reads a rotation's or a colour key's members through TEMCore keeps compiling.
@_exported import DiffractoGeometry
@_exported import DiffractoOrientation
// The EBSD readers and writers TEMSEM held until #852 (FormatoKit 0.23.0): re-exported as TEMSEM's were, so a file that reads a dataset's,
// a reader's or a refusal's members through TEMCore keeps compiling.
@_exported import FormatoEBSD
// The SEM-EDS readers TEMSEM held until #853 (FormatoKit 0.25.0): re-exported for the same reason.
@_exported import FormatoEDS
