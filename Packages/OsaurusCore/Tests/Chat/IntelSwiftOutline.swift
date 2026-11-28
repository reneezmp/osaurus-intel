import Foundation

/// Just enough of a Swift outline for the Ventura source guards: comments and
/// string contents are blanked, so brackets and modifier chains can be matched.
struct SwiftOutline {
    private let source: [Character]
    private var code: [Character]
    /// Opening bracket offset to closing offset, and the reverse.
    private var partner: [Int: Int] = [:]

    var count: Int { code.count }

    init(_ text: String) {
        source = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        code = source
        blankCommentsAndStrings()
        blankCodeIntelSkips()
        // Regex offsets are UTF-16; keep one unit per element.
        code = code.map { $0.utf16.count == 1 ? $0 : " " }
        var open: [Int] = []
        for (i, c) in code.enumerated() {
            if "([{".contains(c) {
                open.append(i)
            } else if ")]}".contains(c), let o = open.popLast() {
                partner[o] = i
                partner[i] = o
            }
        }
    }

    // MARK: - Queries

    func matches(_ pattern: String) -> [Int] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let text = String(code)
        return regex.matches(in: text, range: NSRange(location: 0, length: code.count))
            .map(\.range.location)
    }

    func original(_ range: Range<Int>) -> String { String(source[range]) }

    func line(of offset: Int) -> Int { source[..<offset].filter { $0 == "\n" }.count + 1 }

    /// The `{ … }` block whose opening brace ends the match starting at `start`.
    func block(openedAfter start: Int) -> Range<Int>? {
        guard let open = code[start...].firstIndex(of: "{"), let close = partner[open] else { return nil }
        return open..<(close + 1)
    }

    /// End of a call's arguments and trailing closures, from just after its name.
    func endOfCall(after name: Int) -> Int {
        var end = name
        var next = skipSpace(end)
        if next < count, code[next] == "(", let close = partner[next] {
            end = close + 1
            next = skipSpace(end)
        }
        guard next < count, code[next] == "{", let close = partner[next] else { return end }
        end = close + 1
        // Further labelled closures: `} label: {`.
        while true {
            var i = skipSpace(end)
            let labelStart = i
            while i < count, isWord(code[i]) { i += 1 }
            guard i > labelStart, i < count, code[i] == ":" else { return end }
            i = skipSpace(i + 1)
            guard i < count, code[i] == "{", let close = partner[i] else { return end }
            end = close + 1
        }
    }

    /// True when the view at `start` sits in a menu, context menu or alert,
    /// which AppKit draws itself.
    func isInMenu(at start: Int) -> Bool {
        let menuOwners: Set<String> = [
            "Menu", "contextMenu", "alert", "confirmationDialog", "actions", "message",
        ]
        var i = start - 1
        while i >= 0 {
            if ")]}".contains(code[i]), let open = partner[i] {
                i = open - 1
                continue
            }
            if code[i] == "{", partner[i] != nil, menuOwners.contains(owner(ofBlockAt: i)) { return true }
            i -= 1
        }
        return false
    }

    /// True when the button at `start`, or a view around it, sets a button
    /// style, or it sits in a menu, context menu or alert.
    func buttonIsStyledOrInMenu(at start: Int) -> Bool {
        if isInMenu(at: start) { return true }
        if chainSetsButtonStyle(from: endOfCall(after: start + "Button".count)) { return true }
        var i = start - 1
        while i >= 0 {
            let c = code[i]
            if ")]}".contains(c), let open = partner[i] {
                i = open - 1
                continue
            }
            if "([{".contains(c), let close = partner[i], chainSetsButtonStyle(from: close + 1) {
                return true
            }
            i -= 1
        }
        return false
    }

    /// True when the field at `start`, or a view around it, sets the plain
    /// text field style.
    func isPlainField(at start: Int) -> Bool {
        let name = code[start] == "S" ? "SecureField" : "TextField"
        var ends = [endOfCall(after: start + name.count)]
        var i = start - 1
        while i >= 0 {
            if ")]}".contains(code[i]), let open = partner[i] {
                i = open - 1
                continue
            }
            if code[i] == "{", let close = partner[i] { ends.append(close + 1) }
            i -= 1
        }
        // The nearest style wins.
        for end in ends {
            if let style = modifier("textFieldStyle", inChainFrom: end) {
                return style.contains("plain") || style.contains("PlainTextFieldStyle")
            }
        }
        return false
    }

    /// True when the field passes AppKit a title or a prompt to draw.
    func fieldHasNativePlaceholder(at start: Int) -> Bool {
        let name = code[start] == "S" ? "SecureField" : "TextField"
        let open = skipSpace(start + name.count)
        guard open < count, code[open] == "(", let close = partner[open] else { return false }
        let arguments = original((open + 1)..<close).trimmingCharacters(in: .whitespacesAndNewlines)
        return !arguments.hasPrefix("\"\",") || arguments.contains("prompt:")
    }

    // MARK: - Pieces

    /// The call or label a closure belongs to: `Menu("x") {` gives `Menu`.
    private func owner(ofBlockAt brace: Int) -> String {
        var i = brace - 1
        while i >= 0, code[i].isWhitespace || code[i] == ":" { i -= 1 }
        if i >= 0, code[i] == ")", let open = partner[i] { i = open - 1 }
        let end = i + 1
        while i >= 0, isWord(code[i]) { i -= 1 }
        return String(code[(i + 1)..<end])
    }

    private func chainSetsButtonStyle(from offset: Int) -> Bool {
        modifier("buttonStyle", inChainFrom: offset) != nil
    }

    /// The source of the first `.name(…)` in the modifier chain at `offset`.
    private func modifier(_ name: String, inChainFrom offset: Int) -> String? {
        var end = offset
        while true {
            var i = skipSpace(end)
            guard i < count, code[i] == "." else { return nil }
            i += 1
            let nameStart = i
            while i < count, isWord(code[i]) { i += 1 }
            guard i > nameStart else { return nil }
            end = endOfCall(after: i)
            if String(code[nameStart..<i]) == name { return original(nameStart..<end) }
        }
    }

    private func isWord(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "_" }

    private func skipSpace(_ offset: Int) -> Int {
        var i = offset
        while i < count, code[i].isWhitespace { i += 1 }
        return i
    }

    private mutating func blankCommentsAndStrings() {
        var i = 0
        while i < source.count {
            if starts("//", at: i) {
                while i < source.count, source[i] != "\n" { blank(i); i += 1 }
            } else if starts("/*", at: i) {
                var depth = 0
                repeat {
                    if starts("/*", at: i) {
                        depth += 1
                        blank(i); blank(i + 1); i += 2
                    } else if starts("*/", at: i) {
                        depth -= 1
                        blank(i); blank(i + 1); i += 2
                    } else {
                        blank(i); i += 1
                    }
                } while depth > 0 && i < source.count
            } else if source[i] == "\"" || (source[i] == "#" && opensRawString(at: i)) {
                i = blankString(from: i)
            } else {
                i += 1
            }
        }
    }

    /// Blanks the branches of `#if` that an Intel build never compiles. Only
    /// `OSAURUS_INTEL` is evaluated; every other condition counts as compiled.
    private mutating func blankCodeIntelSkips() {
        // One entry per open `#if`: is this branch compiled, and the value of
        // an `OSAURUS_INTEL` condition (nil for any other condition).
        var stack: [(active: Bool, intel: Bool?)] = []
        var start = 0
        while start < code.count {
            let end = code[start...].firstIndex(of: "\n") ?? code.count
            let line = String(code[start..<end]).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#if ") {
                let condition = line.dropFirst(4).trimmingCharacters(in: .whitespaces)
                var intel: Bool?
                if condition == "OSAURUS_INTEL" { intel = true }
                if condition.hasPrefix("!OSAURUS_INTEL"), !condition.contains("||") { intel = false }
                stack.append((intel ?? true, intel))
            } else if line.hasPrefix("#else"), let top = stack.last {
                stack[stack.count - 1].active = top.intel.map { !$0 } ?? true
            } else if line.hasPrefix("#endif") {
                _ = stack.popLast()
            } else if stack.contains(where: { !$0.active }) {
                for i in start..<end { blank(i) }
            }
            start = end + 1
        }
    }

    private func opensRawString(at offset: Int) -> Bool {
        var i = offset
        while i < source.count, source[i] == "#" { i += 1 }
        return i < source.count && source[i] == "\""
    }

    /// Blanks one string literal, interpolations included; returns its end.
    private mutating func blankString(from offset: Int) -> Int {
        var i = offset
        var hashes = 0
        while i < source.count, source[i] == "#" { hashes += 1; i += 1 }
        let multiline = starts("\"\"\"", at: i)
        let quote = multiline ? "\"\"\"" : "\""
        i += quote.count
        let terminator = quote + String(repeating: "#", count: hashes)
        let escape = "\\" + String(repeating: "#", count: hashes)
        while i < source.count {
            if starts(escape, at: i) {
                var next = i + escape.count
                for k in i..<min(next, source.count) { blank(k) }
                if next < source.count, source[next] == "(" {
                    var depth = 0
                    repeat {
                        if source[next] == "\"" {
                            next = blankString(from: next)
                            continue
                        }
                        if source[next] == "(" { depth += 1 }
                        if source[next] == ")" { depth -= 1 }
                        blank(next)
                        next += 1
                    } while depth > 0 && next < source.count
                } else if next < source.count {
                    blank(next)
                    next += 1
                }
                i = next
                continue
            }
            if starts(terminator, at: i) { return i + terminator.count }
            if !multiline, source[i] == "\n" { return i }
            blank(i)
            i += 1
        }
        return i
    }

    private func starts(_ prefix: String, at offset: Int) -> Bool {
        var i = offset
        for c in prefix {
            guard i < source.count, source[i] == c else { return false }
            i += 1
        }
        return true
    }

    private mutating func blank(_ i: Int) {
        if i < code.count, code[i] != "\n" { code[i] = " " }
    }
}
