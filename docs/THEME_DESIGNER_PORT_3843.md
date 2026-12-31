# Theme Designer polish (#3843, `3d83571ad`) on Intel: scoping

Scoped 2026-12-31 by reading code; nothing built. Paths are under
`Packages/OsaurusCore/`. Line numbers are for `chat-look-b` at `8b861f66e`.

## Verdict

Port the **tabbed editor and a sheet that fits the screen**. Little else applies:
upstream works on its 1.x `ThemeDocument` (accent, tone, preferences) through its
design library; our editor edits `CustomTheme` colour by colour
(`Views/Theme/ThemeEditorView.swift`), and custom themes stay.

## What the owner would see

| Upstream item | Ours today | Verdict |
|---|---|---|
| Tabbed editor | One scroll of 10 foldable sections (l.278-826), preview already beside it | **Worth it** |
| Larger sheet fitted to the screen | `HSplitView`, minimum 900x650 (l.82-88) | **Worth it** |
| Preview stays still, Light/Dark switch | Preview already stays (l.936). A theme is one mode (`isDark`) | Switch: N/A |
| Live accent preview fix | Cause (design snapshot) does not exist here; preview reads `editingTheme` | Nothing to fix (unverified by eye) |
| Outlines: thickness, colour, opacity | Already have Border Color, Width 0-4, Opacity (l.570-577) | Have it. These reach only some views (12 `lineWidth` uses); not widening that |
| Activity Hover colour | Our activity, tool and thought rows have **no hover fill** | Skip (`CHAT_LOOK_PORT_3962.md` also skips it) |
| Preview hover rows, badge and dot samples | Preview has buttons and a toast | Little worth without the library |
| Menu rules only between items | Fix is in `AssignedMenuPresentation`, absent here | Skip; doubled rules in our menus not checked |
| No Topics when publishing themes | Our share sheet is not the store publish flow | N/A |

## Missing upstream pieces

`ThemeEditorSheet`, `SettingsThemeKit` (preview), `DesignLibrary`,
`ThemeGenerator`, `ThemeTokenPolicy`, `ThemeDocument`, `Template` format 9,
`SettingsSheet*`, `SettingsSwatchPicker`, `SettingsSlider`. Replacements: our
editor and `ThemeChatPreview`, `AnimatedTabSelector`
(`Views/Common/AnimatedTabSelector.swift`), `fittedSheetFrame`
(`Views/Common/FittedSheetFrame.swift:69`).

## Must not change

Would change if ported; all left out:

- New theme keys `preferences.outlines`, `preferences.activityHover`; token
  `color.surface.activityHover`; `stroke.knockout`.
- Store template format 9 and the registry changes in upstream `THEMES.md`.
- `strongerOutlines` rewriting (we have no such key).

Saved theme JSON, `ThemeJSONEditorCodec`, sharing, built-ins and the default
theme stay byte-for-byte. No API, network or key change.

## Stages

**1. Tabs** (`ThemeEditorView.swift`, `SettingsSearchIndex.swift`,
`Localizable.xcstrings`). Name and author stay above the tabs.

- Colors: Appearance (without background), Colors, Advanced Colors
- Text & Code: Text & Fonts, Code
- Window: Background, Glass, Borders & Effects
- Chat: Messages
- Advanced: Animation and shadows, Raw JSON

Traps:

- The "image background turns glass off" rule is an `onChange` on the Glass
  section (l.364). Keep Background and Glass in one tab, or move the handler to
  `body`; otherwise it silently stops.
- Search landing (l.171-196) must select the tab first
  (`themes.borders.*`, `themes.typography.smallBody`).
- Footer and Raw JSON staleness state stay on the parent view.

**2. Fitted two-column sheet** (same file). Replace `HSplitView` and the fixed
minimums with a fixed-width preview, flexible controls and `fittedSheetFrame`.
`minWidth: 900` can still exceed a small main window (560x480 minimum); test it.

Optional **3**: dot, badge and status-chip samples in `ThemeChatPreview`.

Stages share one file, so run them in order. Size: small, about 250-400 lines,
mostly moved.

## Tests

Existing: `ThemeEditorSourceTests` (keeps its source strings),
`ThemeJSONEditorCodecTests`, `ThemeSystemAccentTests`,
`SettingsSearchIndexTests`, `IntelVenturaControlGuardTests` (l.189 expects
`.intelControlRendering` with the editor).

Add: every search anchor `themes.*` maps to a tab; every former section appears
in exactly one tab; opening and saving a theme without edits encodes the same
JSON.

Parallel: independent of #3846 except `SettingsSearchIndex.swift` and the string
catalog (give each one owner).

## Ventura and window risks

- No `.segmented` or `.bordered`; keep `ThemedSegmentedPicker`. One-argument
  `onChange` only.
- A sheet, so no main-window button overlap; check the sheet's placement under
  the toolbar and `IntelSheetPlacement` in a small window and full screen.
- Rosy (1280x800 scaled): check the footer is reachable and colour pickers open
  from each tab. Unverified.

## Status (2026-12-31): stages 1-3 built

- **Tabs** (`Views/Theme/ThemeEditorTab.swift`): Colors, Text & Code, Window,
  Chat, Advanced. Name and author stay above them; search results open the tab
  that holds their control. The image-background glass rule moved to `body`.
- Two controls moved with their subject: Solid colour and Gradient now sit in
  the Background section (they were under Advanced), and the Shadow colour sits
  in "Animation and Shadows" (it was under Code). The background row is now
  labelled "Type". "Advanced Colors" is the only section folded by default; its
  count badge says 10 (it said 7).
- **Sheet:** 440 pt preview beside flexible controls, `fittedSheetFrame(1040,
  760)`, footer across both. No `HSplitView`, so the divider no longer drags.
- **Stage 3:** status dots, a count badge and a warning chip in the preview.
- Left out, as scoped above: Light/Dark preview switch, outlines, Activity
  Hover, menu rules, store topics.
- Tests: `ThemeEditorTabTests` (new), plus the existing suites listed above
  (38 tests, passed). Not checked by eye.

Checked in the running app 2026-12-31 (M4, dark theme): every tab, search landing,
small window. Two older bugs fixed: the Raw JSON box was white on white
(`TextEditor` needs `.scrollContentBackground(.hidden)`), and sheets that call
`intelControlRendering` themselves got light-mode controls. A sheet must pass
`followsThemeAppearance: true`; without it the window is forced to Aqua, which is
only meant for Settings pages. A sheet wider than its window is not cut off:
`IntelSheetPlacement` shifts the window. Judge it by the screen, not by a
picture of the window.
