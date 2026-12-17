//
//  StableHue.swift
//  osaurus
//
//  A colour hue that is the same on every launch. Swift's `hashValue` is
//  seeded randomly per process, so an avatar tinted from it changed colour
//  each time the app started (Rosy build 92). FNV-1a over the UTF-8 bytes
//  is fixed forever and cheap.
//

import Foundation

enum StableHue {
    /// FNV-1a, 64 bit.
    static func hash(_ text: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01b3
        }
        return h
    }

    /// Hue in 0..<1 for `text`.
    static func hue(for text: String) -> Double {
        Double(hash(text) % 360) / 360.0
    }
}
