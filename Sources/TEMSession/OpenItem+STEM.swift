//
//  OpenItem+STEM.swift
//  Role: a Simulation document's STEM run and picture (`STEMDocument`), from the item both apps open.
//

import Foundation

extension OpenItem {
    package var stemDocument: STEMDocument { STEMDocument(analysis: diffraction, multislice: multislice, stem: stem) }
}
