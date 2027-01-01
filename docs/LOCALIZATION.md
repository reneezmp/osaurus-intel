# Localization

Osaurus uses **String Catalogs** (`.xcstrings`) for translations. There are no legacy `.strings` files or `.lproj` folders.

## Where strings live

| Catalog | Path | Contents |
| ------- | ---- | -------- |
| **UI (all app screens)** | `Packages/OsaurusCore/Resources/Localizable.xcstrings` | Menus, settings, chat, agents, plugins, etc. |
| **Info.plist** | `App/osaurus/InfoPlist.xcstrings` | Privacy usage descriptions, bundle display name |

All SwiftUI and `String` UI text in **OsaurusCore** must resolve against the **package bundle**, not the main app bundle.

## Supported locales

| Locale | Code | Status |
| ------ | ---- | ------ |
| English | `en` | Source language |
| German | `de` | Required |
| Simplified Chinese | `zh-Hans` | Required |
| Korean | `ko` | Required |
| Russian | `ru` | Required |
| Traditional Chinese | `zh-Hant` | Maintained (not yet CI-required) |
| Spanish | `es` | Help wanted |
| Japanese | `ja` | Beta on Intel since 1.0.68: AI-translated, not reviewed by a person, not CI-required |

All of the above are listed in the Xcode project's `knownRegions`, so the
"help wanted" locales already have empty columns ready in the String Catalog
editor. We're actively seeking contributors for them -- see
**[TRANSLATORS.md](https://github.com/osaurus-ai/osaurus/blob/main/docs/TRANSLATORS.md)** (upstream's page; the Intel fork takes its translations from upstream) for the call to action and the contributor
leaderboard. Add any further locales to `knownRegions` when expanding support.

## Swift API

Helpers live in `Packages/OsaurusCore/Utils/`:

| API | Use for |
| --- | ------- |
| `L("…")` | `String` — menus, alerts, `String(format:)`, labels passed to AppKit |
| `Text(localized: "…")` | SwiftUI labels (uses package bundle) |
| `.localizedHelp("…")` | Tooltips |
| `ToastManager.shared.*Localized("…")` | Toasts with static title/message copy |

**Dynamic keys** (stored in a `String` variable):

```swift
Text(LocalizedStringKey(title), bundle: .module)
```

After adding a key in code, add **de**, **zh-Hans**, **ko**, and **ru** in `Localizable.xcstrings` (Xcode String Catalog editor). Add **zh-Hant** too when you can — it is community-maintained and nearly complete, but not yet enforced by CI.

Avoid raw `Text("…")`, `.help("…")`, `Button("…")`, `panel.title = "…"`, and `UNMutableNotificationContent.title = "…"` in `Packages/OsaurusCore`. CI flags these because they usually resolve against the wrong bundle.

## Adding a new language

1. Add the locale to `knownRegions` in `App/osaurus.xcodeproj/project.pbxproj`.
2. Add translations in `Packages/OsaurusCore/Resources/Localizable.xcstrings`.
3. Translate Info.plist strings in `App/osaurus/InfoPlist.xcstrings` when needed.
4. Run `bash scripts/i18n/check.sh`.
5. Smoke-test with the system language set to the new locale.

Import from another catalog:

```bash
python3 scripts/i18n/merge-locale.py \
  --target Packages/OsaurusCore/Resources/Localizable.xcstrings \
  --source path/to/other/Localizable.xcstrings \
  --locale <locale-code>
```

## Validation

```bash
bash scripts/i18n/check.sh
```

CI runs this on every pull request. It validates catalog coverage, checks that Swift localization literals exist in the catalog, and runs a Swift literal lint. Keys with **no** `de`/`zh-Hans` yet (including Xcode `en`-only auto-extractions and empty stubs the catalog editor injects for raw `Text("…")` literals) are ignored — the catalog is allowed to grow without breaking CI. Run the pruner manually when you want to clean it up (see `scripts/i18n/prune-catalog.py` below).

Because those keys are ignored, a string that is referenced from Swift but only has an `en` stub silently ships in English. CI therefore also runs a **non-blocking** report that lists such strings per UI surface in the job summary:

```bash
python3 scripts/i18n/report-untranslated-referenced.py \
  --catalog Packages/OsaurusCore/Resources/Localizable.xcstrings \
  --swift-root Packages/OsaurusCore
```

It always exits 0, so it never blocks a PR; it only makes the translation backlog visible. Add `--annotations 10` to also surface the first ten as inline warnings, or `--json out.json` for tooling.

## Export for external translators

In Xcode: **Product → Export Localizations…** / **Import Localizations…** (XLIFF).

## Out of scope

- **OsaurusCLI** is English-only.
- **User-generated content** (chat, model output) is not localized.

## Maintainer scripts

| Script | Purpose |
| ------ | ------- |
| `scripts/i18n/check.sh` | Validate core + InfoPlist catalogs, lint risky Swift literals, and dry-run pruning |
| `scripts/i18n/check-swift-catalog-keys.py` | Ensure Swift localization references exist in the core catalog |
| `scripts/i18n/report-untranslated-referenced.py` | Non-blocking report of referenced keys that still fall back to English per required locale, grouped by UI surface (CI job summary) |
| `scripts/i18n/lint-swift-literals.py` | Flag Swift literals that bypass package-bundle localization |
| `scripts/i18n/merge-locale.py` | Copy one locale from another catalog (existing keys only) |
| `scripts/i18n/fill-zh-hans.py` | Optional machine-translation backfill (`pip install deep-translator`) |
| `scripts/i18n/export-untranslated.py` | Export keys missing a locale into batched JSON for (LLM/human) translators |
| `scripts/i18n/apply-ko.py` | Apply translated JSON maps back into a catalog with placeholder/coverage validation and Xcode-exact formatting (`--locale` is configurable) |
| `scripts/i18n/prune-catalog.py` | Remove en-only / empty Xcode auto-extraction stubs and stale keys |
| `scripts/i18n/leaderboard.py` | Upstream only: generates upstream's translator leaderboard from upstream's merged PRs (not on the Intel fork) |

Shared logic: `scripts/i18n/xcstrings_util.py`.

Xcode's indexer will occasionally inject empty stubs into the catalog for raw `Text("…")` literals (emoji, single-char UI elements, interpolations the indexer canonicalizes). This is harmless — empty stubs resolve to English fallback at runtime exactly as if they weren't in the catalog — and CI no longer fails on them. Run the pruner manually when you want to drop them:

```bash
python3 scripts/i18n/prune-catalog.py \
  Packages/OsaurusCore/Resources/Localizable.xcstrings \
  --remove-stale
```

## Intel fork

The Intel fork (`intel-fork`) takes upstream's translations rather than
writing its own, and translates by hand only strings upstream doesn't have.
Added 2026-11-11 (`W-cov-reaudit` stage 4); see `docs/COV_REAUDIT.md`.

| Script | Purpose |
| ------ | ------- |
| `scripts/i18n/merge-upstream-keys.py <path filters>` | Copy upstream's catalog entries (all locales) for keys the named Swift files use and the Intel catalog lacks. Run after porting upstream code. |
| `scripts/i18n/fill-upstream-translations.py [--dry-run]` | For keys both catalogs share, add the locales Intel lacks from `upstream/main` and take upstream's newer text where it is better (rules below). Run after each upstream sync. |
| `scripts/i18n/add-translations.py file.json` | Hand translations for Intel-only strings: `{"key": {"de": …, "zh-Hans": …, "ko": …, "ru": …}}`. New keys are inserted in order; for existing keys only missing locales are added, never overwritten. |

`fill-upstream-translations.py` takes upstream's text for a locale Intel
already has only when upstream's is fully `translated`, keeps the same
format specifiers, and doesn't replace Intel's plural variations with a
plain string. `de` and `en` keep Intel's own translated text (Intel's German
is hand-written to Intel's glossary; upstream's recent German regressed
"Memory" to "Speicher" in places). `zh-Hans` takes upstream's glossary pass
(智能体, 你) except where upstream's text would bring back 代理 or 您.

House style for hand translations: German uses informal "du"; Chinese uses
聊天, 智能体 and 你; Korean uses polite 합니다/하세요; Russian uses "вы"
(lower case) and puts counts after a colon (`Событий: %d`) instead of plural
forms. When word order swaps two arguments, use positional specifiers
(`%2$d … %1$d`). Brand names keep their English text, marked
`needs_review` in `de` / `zh-Hans` so the "equals English" check passes.

`zh-Hant` is filled from upstream only; Intel-only strings don't get it
(upstream doesn't require it either). `es` and `ja` are in `knownRegions`
with no strings, as upstream.

`check.sh` passes in full since 2026-11-11 (its literal lint failed on 56
raw `Text("…")` / `Button("…")` / `Label("…")` / `.help("…")` / toast /
alert strings in Intel-own views until they were wrapped). Brand names in
SwiftUI use `Text(verbatim:)` so the lint and the catalog skip them.

The key checker can't match two shapes, which upstream's code avoids too:
a literal `%` next to an interpolation (`L("Database \(percent)% full")`;
use `String(format: L("Database %lld%% full"), percent)`), and `\n` inside
an interpolated key (split it into two `L(…)` joined with `"\n"`). Use
`%lld` for `Int` in `String(format:)` keys.

`lint-zh-style.py --check` is not part of `check.sh` (upstream's own
catalog has 41 flags); Intel's prose was fixed, and the 7 remaining flags
are count suffixes such as `%1$lld 个技能%2$@` where the suffix is attached
on purpose.

### Text that stays English although it is translated (2026-12-31)

`check.sh` only sees literals inside `Text(…)`, `L(…)` and similar. A shared
view that takes a plain `String` and shows it with `Text(title)` shows the
English key in every language, and nothing complains. The agent page's tabs,
the empty pages' cards and the project dialog did. So:

- Pass `L("…")` when the caller has a literal.
- Inside a shared view that receives a plain `String` from a fixed set of
  labels, use `LCached(title)`. Not for names or text a person typed: every
  new text would be looked up and kept.
- To find leftovers, start the test copy in another language
  (`defaults write com.dinoki.osaurus.intel-dev AppleLanguages -array de`,
  then `scripts/test/run_dev_app.sh`) and look for English.

**Done 2027-01-01:** about a thousand texts the app uses still showed in English in at least one of de, ko, ru, zh-Hans or ja, and about 250 had no
entry at all. They are translated now, and the old German that used "Sie" or "ue/ae" was rewritten. Entries no Swift code uses were left alone.

`scripts/i18n/check.sh` passes even when a text stays English, because it only sees single-line `L("...")`. Texts hide from it like this:

- Marked as translated, with the English text as the value: `list-english-leftovers.py`.
- `Text("...")`, `Button("...")`, `.help("...")` or `.alert("...")` without `bundle: .module` look in the app, not in our catalogue. Wrap in `L(...)`.
- A choice (`busy ? "Syncing..." : "Sync"`) or a function that returns plain text. Wrap each text in `L(...)`, unless the receiver takes a
  `LocalizedStringKey`: `list-unwrapped-choices.py` lists them with the receiver; what it lists today looks its text up itself or is not shown.
- A label passed to one of our own views: `list-plain-labels.py`.
- A `\n` inside an `L(...)` text never matches its entry in the checker. Keep line breaks outside.

After adding texts, open the app in German and click through Settings; that is the only check that sees everything.

**No English plural endings.** `L("\(n) model\(n == 1 ? "" : "s")")` puts an English "s" into every language ("3 Modells"). Write two texts:
`n == 1 ? L("1 model") : L("\(n) models")`. About 40 places were changed. In Russian put the number after a colon.