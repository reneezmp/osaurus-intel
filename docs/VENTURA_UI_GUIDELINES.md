# Ventura (macOS 13) UI guidelines

SwiftUI on Ventura lays out and draws some things differently from the macOS the build Mac runs, and most of these bugs **do not reproduce on the build Mac**. Only Rosy shows them. Read this before porting or writing any SwiftUI view, and add each new lesson here.

## Layout

- **Wrapped text in a min-height row collapses.** Ventura can propose a tiny height to a row. A `.frame(minHeight:)` with no `maxHeight` then *accepts* that height, so the row comes out at its minimum whatever its text, and the text spills over its neighbours and dividers. Fix: put `.fixedSize(horizontal: false, vertical: true)` **outside** (after) the min-height frame. Putting it inside the frame does nothing: the frame still takes the small proposal. Found in Settings › Conversation › Advanced, fixed in `SettingsRowChrome` (`SettingsKit.swift`). Rosy builds 84 and 85 failed, and 86 passed (2026-12-04).
- **Don't put `fixedSize(vertical:)` on a container that may hold a scroll view, list or text editor.** These report a tiny ideal height and would collapse. Apply it to the row type whose content is known: text plus a control.
- **Vertically greedy fillers.** A `Color.clear.frame(width:)` used as a horizontal spacer also grows vertically on Ventura and leaves big uneven gaps. Give it a height too (Folder Tool Permissions, build 72).
- **An empty `Text("")` still takes a line.** Leave it out instead (`SettingsRow.omitsDescription`).
- **`Group(subviews:)` is macOS 15.** Split children with `_VariadicView` (`SettingsGroupRows`).

## Controls that draw wrong

- Native segmented pickers render blank. Use `ThemedSegmentedPicker` (`IntelVenturaControlGuardTests` checks this).
- Native switches fade to near-invisible when the window is inactive. Use `ThemedSwitchToggleStyle`.
- Native checkbox labels draw white. Use `ThemedCheckboxToggleStyle`.
- For menus, buttons, pickers, disclosures, field hints and sheets, use the themed replacements from `af0c2068c` ("Rosy 72: readable controls on Ventura").
- Read colours from `ThemeManager.shared`, not `@Environment(\.theme)`. The environment default is the light theme wherever a sheet or panel doesn't inject it.

## APIs

- `onChange(of:)` must use the single-value closure form; the two-value form is macOS 14.
- 14+ or 15+ APIs go behind `#available` with a Ventura fallback (see the memory rule and `UPSTREAM_SYNC.md`, "Intel stays on macOS 13").

## Windows

- Don't leave `.moveToActiveSpace` on a window. It is fine for one summon (the global hotkey over a full-screen app), but clear it right after: a window that keeps it makes Mission Control bounce focus to another app when the window is picked. Fixed in `ChatWindowManager.bringToFront`. Rosy build 84 failed and 85 passed.

## How to find a Ventura layout bug without reproducing it

Measure Rosy's screenshot. Compare the height of each row with the amount of text in it. Rows of equal height with different text mean a fixed or minimum height is winning. Rows that are short by a constant amount mean padding is being dropped. Rows that grow but overlap mean the proposal is too small. Then find the frame or modifier that produces that number (here, 20 pt `rowMinHeight` + 2 × 12 pt inset ≈ 45 pt).
