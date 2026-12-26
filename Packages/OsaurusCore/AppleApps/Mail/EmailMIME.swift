//
//  EmailMIME.swift
//  osaurus
//
//  Intel: the address and encoded-word half of upstream's
//  `Services/Event/Email/EmailMIME.swift` (verbatim), which `mail_reply`
//  needs to read a message's sender and recipients (#3831). The rest builds
//  and parses whole messages for upstream's email channel, which Intel lacks.
//

import Foundation

enum EmailMIME {
    // MARK: - Encoded words (RFC 2047)

    static func decodeWords(_ value: String) -> String {
        guard value.contains("=?") else { return value }
        // swiftlint:disable:next force_try
        let pattern = try! NSRegularExpression(pattern: #"=\?([^?]+)\?([BbQq])\?([^?]*)\?="#)
        let ns = value as NSString
        var out = ""
        var cursor = 0
        var lastWasWord = false
        for match in pattern.matches(in: value, range: NSRange(location: 0, length: ns.length)) {
            let gap = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            // Whitespace between two encoded words is dropped.
            if !(lastWasWord && gap.trimmingCharacters(in: .whitespaces).isEmpty) { out += gap }
            let charset = ns.substring(with: match.range(at: 1))
            let encoding = ns.substring(with: match.range(at: 2)).uppercased()
            let text = ns.substring(with: match.range(at: 3))
            let bytes: Data? =
                encoding == "B"
                ? base64(Data(text.utf8))
                : quotedPrintable(Data(text.replacingOccurrences(of: "_", with: " ").utf8))
            if let bytes, let decoded = string(bytes, charset: charset) {
                out += decoded
            } else {
                out += ns.substring(with: match.range)
            }
            cursor = match.range.location + match.range.length
            lastWasWord = true
        }
        out += ns.substring(from: cursor)
        return out
    }

    // MARK: - Addresses

    struct Address: Equatable {
        var name: String?
        var address: String
    }

    static func addresses(_ value: String) -> [Address] {
        var items: [String] = []
        var current = ""
        var quoted = false
        var angle = 0
        for ch in value {
            switch ch {
            case "\"": quoted.toggle()
            case "<" where !quoted: angle += 1
            case ">" where !quoted: angle = max(0, angle - 1)
            default: break
            }
            if ch == "," && !quoted && angle == 0 {
                items.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        items.append(current)
        return items.compactMap { item in
            let trimmed = item.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { return nil }
            if let open = trimmed.lastIndex(of: "<"), let close = trimmed.lastIndex(of: ">"), open < close {
                let address = trimmed[trimmed.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
                var name = decodeWords(String(trimmed[..<open])).trimmingCharacters(in: .whitespaces)
                if name.hasPrefix("\""), name.hasSuffix("\""), name.count >= 2 { name = String(name.dropFirst().dropLast()) }
                return Address(name: name.isEmpty ? nil : name, address: address.lowercased())
            }
            // `addr (Name)`
            if let open = trimmed.firstIndex(of: "("), let close = trimmed.lastIndex(of: ")"), open < close {
                let name = trimmed[trimmed.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
                let address = trimmed[..<open].trimmingCharacters(in: .whitespaces)
                return Address(name: name.isEmpty ? nil : decodeWords(name), address: address.lowercased())
            }
            return Address(name: nil, address: trimmed.lowercased())
        }
    }

    // MARK: - Transfer decoding

    /// Base64 that tolerates line breaks and a cut-off tail.
    static func base64(_ data: Data) -> Data? {
        var cleaned = String(decoding: data, as: UTF8.self).filter { !$0.isWhitespace }
        cleaned = String(cleaned.prefix(cleaned.count - cleaned.count % 4))
        return Data(base64Encoded: cleaned)
    }

    static func quotedPrintable(_ data: Data) -> Data? {
        let bytes = [UInt8](data)
        var out = Data(capacity: bytes.count)
        var i = 0
        func hex(_ b: UInt8) -> UInt8? {
            switch b {
            case 0x30...0x39: b - 0x30
            case 0x41...0x46: b - 0x41 + 10
            case 0x61...0x66: b - 0x61 + 10
            default: nil
            }
        }
        while i < bytes.count {
            let b = bytes[i]
            guard b == 0x3D else {
                out.append(b)
                i += 1
                continue
            }
            // Soft line break.
            if i + 1 < bytes.count, bytes[i + 1] == 0x0A {
                i += 2
                continue
            }
            if i + 2 < bytes.count, bytes[i + 1] == 0x0D, bytes[i + 2] == 0x0A {
                i += 3
                continue
            }
            if i + 2 < bytes.count, let high = hex(bytes[i + 1]), let low = hex(bytes[i + 2]) {
                out.append(high << 4 | low)
                i += 3
                continue
            }
            out.append(b)
            i += 1
        }
        return out
    }

    static func string(_ data: Data, charset: String?) -> String? {
        let name = (charset ?? "utf-8").trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).lowercased()
        if name == "utf-8" || name == "utf8" || name == "us-ascii" {
            return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        }
        let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
        guard cf != kCFStringEncodingInvalidId else { return String(data: data, encoding: .utf8) }
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        return String(data: data, encoding: encoding)
    }
}
