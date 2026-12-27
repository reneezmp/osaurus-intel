import Foundation
import Testing

@testable import OsaurusCore

/// Source-level guards for Ventura rendering failures that the compiler cannot
/// see: native segmented pickers and bordered buttons render blank or
/// white-on-white on Rosy, and SF Symbols newer than macOS 13 render nothing.
/// See docs/UPSTREAM_SYNC.md → "Ventura themed-control sweep".
@Suite("Intel Ventura control guards")
struct IntelVenturaControlGuardTests {
    private static let packageRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // Chat
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // OsaurusCore

    /// Swift files that the OsaurusCore target actually compiles: everything
    /// outside `Tests`/`.build` minus `Package.swift`'s `exclude:` list.
    private static func compiledSources() throws -> [(path: String, text: String)] {
        let manifest = try String(
            contentsOf: packageRoot.appendingPathComponent("Package.swift"), encoding: .utf8)
        guard let start = manifest.range(of: "exclude:"),
            let end = manifest.range(of: "]", range: start.upperBound..<manifest.endIndex)
        else { return [] }
        let excludeBlock = manifest[start.upperBound..<end.lowerBound]
        let regex = try NSRegularExpression(pattern: "\"([^\"]+)\"")
        let block = String(excludeBlock)
        let excludes = regex.matches(in: block, range: NSRange(block.startIndex..., in: block))
            .compactMap { Range($0.range(at: 1), in: block).map { String(block[$0]) } }

        func isExcluded(_ path: String) -> Bool {
            excludes.contains { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
        }

        var result: [(String, String)] = []
        let rootPath = packageRoot.path + "/"
        let enumerator = FileManager.default.enumerator(
            at: packageRoot, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            let relative = url.path.replacingOccurrences(of: rootPath, with: "")
            if relative.hasPrefix(".build") || relative.hasPrefix("Tests") {
                enumerator?.skipDescendants()
                continue
            }
            guard url.pathExtension == "swift", relative != "Package.swift", !isExcluded(relative)
            else { continue }
            result.append((relative, try String(contentsOf: url, encoding: .utf8)))
        }
        return result
    }

    @Test("Compiled views use themed segmented pickers and bordered buttons")
    func noNativeSegmentedOrBorderedStyles() throws {
        let sources = try Self.compiledSources()
        #expect(sources.count > 500, "source enumeration looks broken")
        // The lookbehind keeps `ThemedBorderedButtonStyle(` from matching.
        let banned = try NSRegularExpression(
            pattern:
                "\\.pickerStyle\\(\\.segmented\\)|(?<![A-Za-z])SegmentedPickerStyle\\(|\\.buttonStyle\\(\\.bordered(Prominent)?\\)|(?<![A-Za-z])Bordered(Prominent)?ButtonStyle\\("
        )
        var offenders: [String] = []
        for (path, text) in sources where !path.hasSuffix("IntelThemedControls.swift") {
            let range = NSRange(text.startIndex..., in: text)
            for match in banned.matches(in: text, range: range) {
                if let r = Range(match.range, in: text) { offenders.append("\(path): \(text[r])") }
            }
        }
        #expect(offenders.isEmpty, "use ThemedSegmentedPicker / ThemedBorderedButtonStyle: \(offenders)")
    }

    @Test("Compiled views don't use the button menu style")
    func noButtonMenuStyle() throws {
        // Ventura ignores a custom button style under `.menuStyle(.button)` and
        // draws white text on a white button (Rosy, build 72).
        let offenders = try Self.compiledSources()
            .filter { source in
                source.text.split(separator: "\n").contains {
                    $0.trimmingCharacters(in: .whitespaces).hasPrefix(".menuStyle(.button)")
                }
            }
            .map(\.path)
        #expect(offenders.isEmpty, "use a `.plain` Menu with the chrome in its label: \(offenders)")
    }

    @Test("Compiled views don't use native menu, pop-up or text-only button styles")
    func noNativeMenuPickerOrBorderlessStyles() throws {
        // Ventura paints this native chrome white on the light theme (Rosy,
        // build 72: the Insights "Copy" and "…" menus). `.menu` Pickers are
        // `ThemedMenuPicker`, menus are `.themedMenu()`, text buttons `.plain`.
        let banned = try NSRegularExpression(
            pattern: "\\.menuStyle\\(\\.borderlessButton\\)|BorderlessButtonMenuStyle\\("
                + "|\\.pickerStyle\\(\\.menu\\)|(?<![A-Za-z])MenuPickerStyle\\("
                + "|\\.buttonStyle\\(\\.(borderless|link)\\)"
        )
        var offenders: [String] = []
        for (path, text) in try Self.compiledSources() {
            let range = NSRange(text.startIndex..., in: text)
            guard banned.firstMatch(in: text, range: range) != nil else { continue }
            // The outline drops comments and `#if !OSAURUS_INTEL` code.
            let source = SwiftOutline(text)
            offenders += source.matches(banned.pattern).map { "\(path):\(source.line(of: $0))" }
        }
        #expect(offenders.isEmpty, "use .themedMenu() / ThemedMenuPicker / .plain: \(offenders)")
    }

    @Test("Compiled switches use the themed style")
    func noNativeSwitches() throws {
        // Ventura's switch is hard to read, and fades out in inactive windows.
        var offenders: [String] = []
        for (path, text) in try Self.compiledSources() where text.contains("oggle") {
            let source = SwiftOutline(text)
            offenders += source.matches(
                "\\.toggleStyle\\(\\s*\\.switch\\b|(?<![A-Za-z])SwitchToggleStyle\\("
            ).map { "\(path):\(source.line(of: $0))" }
        }
        #expect(offenders.isEmpty, "use ThemedSwitchToggleStyle: \(offenders)")
    }

    @Test("Compiled pickers outside menus are themed")
    func noNativePopUpPickers() throws {
        // Ventura draws a native pop-up picker blank (only the chevron box),
        // with or without `.pickerStyle(.menu)`. Inside a menu it is fine.
        var offenders: [String] = []
        for (path, text) in try Self.compiledSources() where text.contains("Picker") {
            let source = SwiftOutline(text)
            offenders += source.matches("(?<![A-Za-z0-9_])Picker(?=\\s*[({])")
                .filter { !source.isInMenu(at: $0) }
                .map { "\(path):\(source.line(of: $0))" }
        }
        #expect(offenders.isEmpty, "use ThemedMenuPicker / ThemedSegmentedPicker: \(offenders)")
    }

    @Test("Compiled views use the themed disclosure group")
    func noNativeDisclosureGroup() throws {
        // Ventura draws no arrow, so nothing shows the section can open.
        var offenders: [String] = []
        for (path, text) in try Self.compiledSources() where text.contains("DisclosureGroup") {
            let source = SwiftOutline(text)
            offenders += source.matches("(?<![A-Za-z0-9_])DisclosureGroup\\b")
                .map { "\(path):\(source.line(of: $0))" }
        }
        #expect(offenders.isEmpty, "use ThemedDisclosureGroup: \(offenders)")
    }

    @Test("Plain text fields draw their own placeholder")
    func plainFieldsHaveNoNativePlaceholder() throws {
        // Ventura shows nothing for the native placeholder of a plain field.
        // `TextField("", text:)` plus `.themedPlaceholder` (or an overlay).
        var checked = 0
        var offenders: [String] = []
        for (path, text) in try Self.compiledSources() where text.contains("Field") {
            let source = SwiftOutline(text)
            for start in source.matches("(?<![A-Za-z0-9_.])(TextField|SecureField)(?=\\s*\\()")
            where source.isPlainField(at: start) {
                checked += 1
                if source.fieldHasNativePlaceholder(at: start) {
                    offenders.append("\(path):\(source.line(of: start))")
                }
            }
        }
        #expect(checked > 40, "text field enumeration looks broken")
        #expect(offenders.isEmpty, "use an empty title and .themedPlaceholder: \(offenders)")
    }

    @Test("The field outline spots native placeholders on plain fields")
    func fieldOutlineSelfCheck() {
        let source = SwiftOutline(
            """
            TextField(hint, text: $a).textFieldStyle(.plain)
            TextField("", text: $a, prompt: Text(hint)).textFieldStyle(.plain)
            Group { SecureField(hint, text: $a) }.textFieldStyle(PlainTextFieldStyle())
            TextField("", text: $a).themedPlaceholder(Text(hint), isShown: true).textFieldStyle(.plain)
            TextField(hint, text: $a).textFieldStyle(.roundedBorder)
            """)
        let fields = source.matches("(?<![A-Za-z0-9_.])(TextField|SecureField)(?=\\s*\\()")
        #expect(fields.map { source.isPlainField(at: $0) } == [true, true, true, true, false])
        #expect(
            fields.prefix(4).map { source.fieldHasNativePlaceholder(at: $0) }
                == [true, true, true, false])
    }

    @Test("Every sheet gets the theme and the Ventura control repair")
    func sheetsApplyIntelChrome() throws {
        // Content that applies `.intelControlRendering` inside its own view.
        let selfApplying = [
            "bundleExportPassphraseSheet": "func bundleSheetChrome",
            "bundleImportPassphraseSheet": "func bundleSheetChrome",
            "bundleImportReviewSheet": "func bundleSheetChrome",
            "ThemeEditorView(": ".intelControlRendering(",
            "KnowledgeCollectionEditorSheet(": ".intelControlRendering(",
            "KnowledgeCollectionDetailSheet(": ".intelControlRendering(",
        ]
        let sources = try Self.compiledSources()
        for (content, proof) in selfApplying {
            let name = content.replacingOccurrences(of: "(", with: "")
            #expect(
                sources.contains { $0.text.contains(name) && $0.text.contains(proof) },
                "\(name) no longer applies its own sheet chrome")
        }
        var checked = 0
        var offenders: [String] = []
        for (path, text) in sources where text.contains(".sheet") {
            let source = SwiftOutline(text)
            for start in source.matches("\\.sheet(?=\\s*\\()") {
                checked += 1
                let call = source.original(start..<source.endOfCall(after: start + ".sheet".count))
                let accepted = ["intelSheetChrome(", "intelControlRendering("] + selfApplying.keys
                if !accepted.contains(where: call.contains) {
                    offenders.append("\(path):\(source.line(of: start))")
                }
            }
        }
        #expect(checked > 50, "sheet enumeration looks broken")
        #expect(offenders.isEmpty, "add .intelSheetChrome() to the sheet content: \(offenders)")
    }

    @Test("Buttons in sheets, templates and the setup wizard declare a style")
    func sheetButtonsAreStyled() throws {
        // An unstyled Button is a native push button: white on white on
        // Ventura. Scope: every `…Sheet` struct plus the template and setup
        // wizard screens. Menu, context menu and alert buttons are exempt.
        var checked = 0
        var offenders: [String] = []
        for (path, text) in try Self.compiledSources() {
            let wholeFile =
                path.hasPrefix("Views/Agent/Templates/") || path.hasPrefix("Views/Agent/Setup/")
            guard wholeFile || text.contains("Sheet") else { continue }
            let source = SwiftOutline(text)
            let scopes =
                wholeFile
                ? [0..<source.count]
                : source.matches("\\bstruct\\s+[A-Za-z0-9_]*Sheet\\b[^{]*\\{").compactMap {
                    source.block(openedAfter: $0)
                }
            for scope in scopes {
                for button in source.matches("(?<![A-Za-z0-9_.])Button(?=\\s*[({])")
                where scope.contains(button) {
                    checked += 1
                    if !source.buttonIsStyledOrInMenu(at: button) {
                        offenders.append("\(path):\(source.line(of: button))")
                    }
                }
            }
        }
        #expect(checked > 50, "button enumeration looks broken")
        #expect(offenders.isEmpty, "add .buttonStyle(…), e.g. ThemedBorderedButtonStyle: \(offenders)")
    }

    @Test("The sheet outline tells styled, unstyled and menu buttons apart")
    func sheetOutlineSelfCheck() {
        let source = SwiftOutline(
            """
            #if !OSAURUS_INTEL
                Button(notCompiled) {}
            #endif
            // Button(commented) {}
            Button(title("bare \\(name) {")) { go() }
                .disabled(true)
            Button { go() } label: { Text(styled) }
                .buttonStyle(.plain)
            HStack { Button(inherited) {} }
                .buttonStyle(.plain)
            Menu(more) { Button(item) {} }
            Text(x).contextMenu { if a { Button(context) {} } }
            Text(y).alert(t, isPresented: $b) { Button(ok) {} }
            """)
        let buttons = source.matches("(?<![A-Za-z0-9_.])Button(?=\\s*[({])")
        #expect(
            buttons.map { source.buttonIsStyledOrInMenu(at: $0) }
                == [false, true, true, true, true, true])
    }

    @Test("Compiled SF Symbol names exist on macOS 13")
    func symbolsExistOnVentura() throws {
        let tablePath =
            "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources/name_availability.plist"
        guard let data = FileManager.default.contents(atPath: tablePath),
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any],
            let symbols = plist["symbols"] as? [String: String],
            let releases = plist["year_to_release"] as? [String: [String: String]]
        else {
            // The table ships with macOS; without it there is nothing to check against.
            return
        }
        func needsNewerThanVentura(_ name: String) -> Bool {
            guard let year = symbols[name], let macOS = releases[year]?["macOS"] else { return false }
            let parts = macOS.split(separator: ".").compactMap { Int($0) }
            return (parts.first ?? 0, parts.dropFirst().first ?? 0) > (13, 0)
        }

        // Dotted literals anywhere (symbol-shaped, rarely ordinary strings),
        // plus single words passed straight to a symbol API.
        let dotted = try NSRegularExpression(pattern: "\"([a-z][a-z0-9]*(?:\\.[a-z0-9]+)+)\"")
        let direct = try NSRegularExpression(
            pattern: "(?:systemName|systemImage|systemSymbolName|icon):\\s*\"([a-z][a-z0-9.]*)\"")
        var offenders: [String] = []
        for (path, text) in try Self.compiledSources() {
            for (lineNumber, line) in text.components(separatedBy: "\n").enumerated() {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { continue }
                let range = NSRange(line.startIndex..., in: line)
                for regex in [dotted, direct] {
                    for match in regex.matches(in: line, range: range) {
                        guard let r = Range(match.range(at: 1), in: line) else { continue }
                        let name = String(line[r])
                        // A name no macOS has draws nothing, silently (the
                        // watcher editor's empty circle, 2026-12-27).
                        let isMissing = line.contains("Image(systemName:") && symbols[name] == nil
                        if isMissing || needsNewerThanVentura(name) {
                            offenders.append("\(path):\(lineNumber + 1) \(name)")
                        }
                    }
                }
            }
        }
        #expect(offenders.isEmpty, "SF Symbols unavailable on macOS 13 render blank on Rosy: \(offenders)")
    }

    @Test("Document chips use a Ventura symbol for text and Markdown files")
    func documentChipSymbols() {
        let markdown = Attachment.document(filename: "notes.md", content: "# Hi", fileSize: 4)
        #expect(markdown.fileIcon == "doc.text")
        #expect(BusinessDocumentKind.plainText.systemImageName == "doc.text")
    }

    @Test("Codex sends the picker's default effort when none is chosen")
    func codexReasoningEffortDefaults() {
        #expect(ChatEngine.codexReasoningEffort(modelId: "gpt-6-astra", options: nil) == "medium")
        #expect(ChatEngine.codexReasoningEffort(modelId: "gpt-5.6-terra", options: [:]) == "medium")
        #expect(
            ChatEngine.codexReasoningEffort(
                modelId: "gpt-6-astra", options: ["reasoningEffort": .string("XHigh")]) == "xhigh")
        #expect(
            ChatEngine.codexReasoningEffort(
                modelId: "gpt-6-astra", options: ["reasoningEffort": .string("off")]) == nil)
        #expect(ChatEngine.codexReasoningEffort(modelId: "gpt-4.1", options: nil) == nil)
    }

    @Test("Hex field applies only full values while typing")
    func hexTypingCommitRules() {
        #expect(!ThemeHexTextField.isFullHex("#FF0"))
        #expect(!ThemeHexTextField.isFullHex("#FF00"))
        #expect(ThemeHexTextField.isFullHex("#FF0000"))
        #expect(ThemeHexTextField.isFullHex("#FF000080"))
        // Shorthand still commits on Enter / leaving the field.
        #expect(ThemeHexTextField.isCompleteHex("#FF0"))
        #expect(!ThemeHexTextField.isCompleteHex("#FF00"))
    }
}
