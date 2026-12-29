//
//  OpenableTypes.swift
//  Role: file extensions as the types an Open panel offers. HyperSpy's .zspy is a folder or a file, and Info.plist declares a type for
//        each: the panel is given both, so that the folder can be picked as one item.
//

import UniformTypeIdentifiers

extension UTType {
    /// The types of `extensions`, and for a .zspy among them the folder's too.
    static func openable(_ extensions: [String]) -> [UTType] {
        extensions.flatMap { name in
            [UTType(filenameExtension: name), name == "zspy" ? UTType(filenameExtension: name, conformingTo: .package) : nil].compactMap { $0 }
        }
    }
}
