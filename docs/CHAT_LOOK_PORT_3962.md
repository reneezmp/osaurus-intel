# New chat look: upstream #3962 on Intel

Upstream commit `5b3bc0149` (2026-12-31). Renée chose it on 2026-12-31. Scoped by a Sonnet helper, reviewed by the lead.
Paths are under `Packages/OsaurusCore/`. Progress is in "Status" at the end.

**Earlier decision that overlaps:** #3411's motion work was gated on the owner (Batch H). Asking for #3962 covers the parts it needs, nothing more.

**Main finding:** `Models/Chat/ContentBlock.swift`, `ChatTurn.swift` and `Managers/BlockMemoizer.swift` are excluded in `Package.swift`. The live code is `Models/Chat/IntelConformers/IntelDataConformers.swift` (ChatTurn :17, ContentBlock :583, BlockMemoizer :2239).

## 1. Visible changes
1. Streamed text lands on a 50 ms beat with a word fade, replacing paced typing.
2. Reading at the bottom glides.
3. Thinking, tool, file and pending rows share one borderless grid with hover fill.
4. File changes join the "Worked" group, and a successful write is one row. View/Copy/Revert show on hover or when open.
5. The collapsed row shows duration, file +/- counts and failures, and the current step while running.
6. The folder moves beside the model in the composer, with Change, recents, Refresh and Remove.
7. Follow-ups lose their card, and message actions become bare glyphs.
8. Long replies are split into rows without visible seams.
9. Finished replies keep their indentation.
10. Sidebar and tab rings move to Core Animation.

Owner rule: 1.x structure, cozy colours, current theme stays default (`docs/INTERFACE_REVAMP_INTEL.md:7-11`).

## 2. Files (our lines +/− against `5b3bc0149^`; compiled unless noted)
| Files | Action |
|---|---|
| `Utils/StreamingDeltaProcessor` (+36/−18) | Copy, re-apply plain `deinit` and `finalize(immediately:)` |
| TrailingTextFader (+8/−9), SymbolImageCache (+0/−9), StreamingMarkdownBalancer (+2/−50) | Near-copy |
| StringCleaning, ChatCrossSelection, MarkdownMessageView, FileDiff | Small hand-merge |
| NativeMarkdownView (+60/−140), SelectableTextView (+217/−166), ScrollAnchorManager (+295/−272), MessageTableRepresentable (+495/−716) | Hand-merge, only upstream's changes |
| NativeActivityGroupView (+104/−199), FileDiffView (+91/−149, keep our Revert), ThinkingView (+134/−236), BlockViews (+690/−577) | Hand-merge |
| NativeToolCallGroupView (+375/−1370), NativeMessageCellView (+792/−1753), FloatingInputCard (+3487/−7701) | Heavy hand-merge |
| FollowUpSuggestionsBar; SessionSidebar and TabStrip (ring only) | Hand-merge |
| PromptWorkingFolderTool, DefaultAgentSystemPromptBuilder, SettingsSearchIndex, ChatSettingsView, four guides | Wording only |
| Localizable.xcstrings (not diffed) | Add only keys we use, in our languages |
| ContentBlock, ChatTurn, BlockMemoizer (excluded) | Port logic into IntelDataConformers |
| New: ReplySegmenter, ReplySeamSpacing, SettledInlineText, MessageRowView, ChatFrameAnimator, TurningRing; missing: ActivityNodeView, StreamingMarkdownParser | Add |
| BuiltinSandboxTools (excluded); Inspector*, DesignLibrary, DevelopmentDesign, SettingsThemeKit, ThemeEditorSheet, RecentFoldersPanel, OrchestratorModeChip, AgentToolLoop, BuiltInWorkerRunner, BuiltInSkills, Evals, guide-how-osaurus-helps (absent) | Skip |
| Tests | Port ReplySegmenter, StreamingTextReveal, TurningRing, ComposerFolderControl where they compile |

New-file dependencies: ReplySegmenter needs `parseBlocksWithResumePoint`, `ChartSpec` and `CodeFence`. SeamSpacing needs `ContentSegment` and `BlockSpacing` (private, `SelectableTextView.swift:22`). Replace inspection and surface-assignment calls with plain theme colours.

## 3. Prerequisites missing
- `parseBlocksWithResumePoint` and StreamingMarkdownParser (from 1.0, `15d4089fe`). `CodeFence` exists.
- #3535 (ActivityNodeView), deferred (`docs/UPSTREAM_AUDIT_1X_2026-12-02.md:149`).
- #3411 (frame animator, follow and disclosure), owner-gated Batch H (same file :29; `UPSTREAM_SYNC.md:7953`). Take only what is needed and tell the owner about the overlap.
- #3843 activity-hover theme fields: skip, use the hover colour.
- `unobservedResult`, `repeatCount`, `ChatRunOutcome`: absent, drop those branches.
- #3955 and #3971 are newer than the last audit. Whether they're needed is unverified.
- macOS 13: `NSView.displayLink` is 14+, so use a `.common` Timer (as `TrailingTextFader.swift:113` does). Keep `deinit` plain. MessageRowView's clipping on Ventura is unverified.

## 4. Stages
1. Streaming and motion: processor, fader, animator, scroll, table follow lines, text reveal in markdown and thinking views.
2. Composer folder: input card, wording, guides.
3. Long replies: parser, balancer, segmenter, seams, IntelDataConformers, selection, cell view.
4. Activity grid: ActivityNodeView, activity/tool/thinking/diff views, file-write folding and summaries, cell view.
5. Polish: follow-ups, actions, row view, rings.

Stage 2 and the rings can run in parallel with the others (give `Localizable.xcstrings` one owner). Stages 1, 3 and 4 share files, so run them in order.

## 5. Risks and tests
- **Streaming cost:** Intel rebuilds every turn per sync (:2252) and recounts `content.count` per append (:41-44). Fix both, or splitting won't help much. `StreamingDeltaProcessorTests`.
- **Row cap:** I saw no 400-row window in the Intel memoizer (checked only its entry points), so skip `windowStart`.
- **Row heights:** update the estimator (cell view :3579-3700). `MessageTableHeightNoteCascadeTests`, `MessageTableSnapshotApplyTests`, `UserMessageRowLayoutTests`.
- **Equality and ids:** add seams to `==` (`ContentBlockEqualityCostTests`). Keep the first part's `assistant-<turn>` id and `filediff-<callId>`.
- **Selection and find:** `ChatCrossSelectionCopyTests`, `IntelCrossSelectionTests`, `ChatFindMatcherTests`. I saw no find-scroll test across split rows.
- **Minimap:** I found no test, so check by hand.
- **File history:** `IntelFileDiffCardTests`, `FileDiffStreamingPreviewTests`, `IntelFileHistoryTests`.
- **Privacy highlights:** incremental cursor (`NativeMarkdownView.swift:461-513`). `RedactionHighlightTests`.
- **Grouping and Ventura:** `IntelChatUXTests`, `IntelTranscriptSyncTests`, `IntelResultCardTests`, `IntelVentura*Tests`. `ContentBlockDisplayTests` is excluded.

Record the port in `docs/UPSTREAM_SYNC.md`, as `AGENTS.md` requires.

## Status

2026-12-31: all stages built and joined on `chat-look`, together with #3843 and #3846.

- Stages 1 and 3: see "Chat look #3962, stages 1 and 3" in [`UPSTREAM_SYNC.md`](UPSTREAM_SYNC.md).
- Stage 2: the folder is a native menu beside the model (not upstream's menu component);
  icon only in a narrow bar. Until one is set, + has Add folder and the recents. The chip's
  x is gone (Remove Folder). Rings: `TurningRing` in the sidebar, tabs and
  `ChatNavigatorRows`; the navigator keeps a solid quarter arc.
- Stage 4: `ActivityNodeView` is the shared row; `ContentBlock+Activity.swift` folds a
  successful write into its file row, for display only. Failed writes and dry runs keep both
  rows. Intel keeps the argument preview on collapsed tool rows, shows "N failed" while
  running, and puts a write's warnings under the open diff.
  **Given up:** the raw JSON arguments and the one-line result of a successful write are no
  longer readable in the thread.
- Stage 5: follow-ups without a card, bare message actions. No `MessageRowView`: the 16 pt
  row inset leaves room for the hover fill.

Found while checking the app:

- **Bold and italic never showed in replies.** `NSAttributedString(markdown:)` attaches only
  an intent, no font, and the styling pass skipped runs without one. Upstream has the same
  code. Test: `InlineEmphasisRenderTests`.
- `BIG REPLY` (60 sections) streams with no seams. CPU per 5 s stays level while it grows
  (4.3, 5.1, 4.8, 4.3 s, Debug, on a busy M4). Not yet compared with the old thread.

Still to check by eye: scrolling up mid-reply, Stop, copying and Cmd+A on a long reply,
find, minimap, hover actions on file rows, open tool rows, light theme, narrow window,
Reduce Motion, Ventura.
