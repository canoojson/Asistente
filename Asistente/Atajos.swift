//
//  Atajos.swift
//  Asistente
//
//

import AppKit
import KeyboardShortcuts

extension KeyboardShortcuts.Name {
    static let hablar = Self("hablar", initial:
            .init(.f13))
    static let escribir = Self("escribir", initial: .init(.space, modifiers: [.control, .option]))
}
