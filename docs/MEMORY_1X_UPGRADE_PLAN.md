# Memory upgrade from 1.x (#3693), plan

Picked by Renée on 2026-12-14. Upstream commit: `788899c3d` (#3693, Osaurus 1.0.20). Also hunk 5 of `b244000c5` (#3752): "Delete Data" reported success when a delete had failed.

**This is a hand port.** Intel does not compile upstream's `MemoryService`, `MemoryPlanner`, `MemoryContextAssembler`, `MemorySearchService` or `MemoryConsolidator` (see the `exclude:` list in `Package.swift`). They sit in the repo close to upstream's text, so a diff against them says nothing about the app. The live code is `Models/Chat/IntelConformers/IntelMemoryService.swift` (writing), `IntelMemoryConformers.swift` (recall), `IntelMemoryConsolidator.swift` and `IntelMemoryConsole.swift`. Compiled on both: `MemoryDatabase.swift`, `MemoryRelevanceGate.swift`, `MemoryConfiguration.swift`, `SearchMemoryTool.swift`.

## What users get

- A newer fact replaces the older one about the same thing (`user.gym`: Ironwood, then Basalt). The old one stays in the database as history and is never recalled.
- Recall brings back a relevant fact even without a phrase like "do you remember", and nothing when nothing is relevant. Lines carry dates.
- A `remember` tool for agents, behind the existing **Memory Recall** switch (off by default) and the agent's Memory switch.
- "Delete Data" says so when something could not be deleted.

## Stages

| Stage | Owner | Files |
|---|---|---|
| 0. `pinned_fact_keys` side table, `PinnedFactKey` | lead, done | `MemoryDatabase.swift`, `PinnedFactKey.swift`, `PinnedFactKeyStoreTests` |
| 1. Write path: keys in distillation, `storePinnedFact`, supersession, `remember`, Delete Data | helper 1 | `IntelMemoryService.swift`, `RememberTool.swift`, tool gating in `IntelDataConformers.swift`, `AgentsView.swift`, `AgentDataWiper.swift` |
| 2. Read path: signals, lexical relevance, floors, rank fusion, dated lines | helper 2 | `IntelMemoryConformers.swift`, `MemoryRelevanceGate.swift`, `MemoryConfiguration.swift`, new recall file |
| 3. Calibrate the vector floors, merge, full gate, guide, Rosy list | lead, done 2026-12-16 (local floors; cloud still uncalibrated) | `IntelMemoryFusedRecall.swift` |

## Rules for this port

- `pinned_fact_keys` is an additive side table, created on every open. **Do not bump `schemaVersion`:** an older build would refuse the database.
- **The vector floors must not be copied from upstream.** Upstream's 0.19 / 0.25 are for a hybrid score (0.5 cosine + 0.5 BM25) on `potion-base-4M`. Intel scores pure cosine on `potion-base-8M`, or on a cloud embedder if one is chosen.
- **Known trap:** until 2026-11-01 Intel recalled on every turn, and a model on Rosy answered the old excerpts instead of the user. Recall without a signal must therefore stay strict: facts and episodes only above the floor, raw transcript never, and a greeting gets nothing but the identity overrides.
- Project memory (`project-<uuid>` lane) stays additive and deduplicated.
- **Deferred:** the External Memory Provider (`Services/Memory/Provider/*`, its settings section, `externalProvider`). It is a seam for outside memory servers that nobody asked for; take it when someone does. Also left out: the LongMemEval benchmark scripts and eval cases.

## Status (2026-12-14): stages 0-2 merged, stage 3 open

Merged on `intel-fork` up to `4e3f6b211`. Combined gate: 313 tests in 49 suites passed; mdat unchanged; the only live hit was `~/.osaurus/diagnostics/last-main-thread-stall.json`, written by the installed Osaurus app that was open, not by the tests.

**What landed**
- **Read path.** In `IntelMemoryConformers.swift` and the pure `IntelMemoryFusedRecall.swift`:
  - Gate `Signals` drive lane boosts: double weight, lexical floor cut by a third.
  - Upstream's lexical relevance, reciprocal-rank fusion (k = 10) and dated lines, packed under one budget.
  - The query is embedded once per recall. It is not embedded at all on a no-signal turn with a cloud embedder, so there is no network call.
  - **Candidates are the union of the cosine top-k and the FTS5 text hits.** Without it, a fact that matches the words but ranks low in cosine, or has no vector yet, could never be recalled.
  - Within a lane, candidates are ranked by max(lexical, cosine).
  - The project lane stays additive and deduplicated, with its quarter-budget floor.
  - Recall takes an optional `diagnostics` closure that lists every candidate and its outcome.
- **Gate.** Upstream's strict literal-recall regex replaces Intel's loose phrase list. Without it, "give me exactly three bullets" would pull raw transcript in: the 2026-11-01 trap.
- **Config.** The `llm` gate mode is removed. An old saved `llm`, or any unknown value, decodes as `heuristic`.
- **`search_memory`.** Fact results are dated.
- **Write path.** In `IntelMemoryService.swift`:
  - `storePinnedFact` / `screenAndInsertPinned` with `PinnedStoreOutcome`.
  - Distilled facts carry an optional `key` and the session date, in both the agent lane and the project mirror.
  - A same-key fact with a newer date supersedes the older one, and an older one ingested later is stored as history.
  - Superseded rows have `status = 'superseded'`. Every Intel recall query reads only `active`, and there is no vector index to clean.
  - `evictPinnedFacts` also drops orphan `pinned_fact_keys` rows.
- **`remember` tool** (`Tools/RememberTool.swift`):
  - Offered only when Memory Recall, global Memory and the agent's Memory switch are all on, and it re-checks all three when it runs.
  - The agent id comes from the execution context, never from arguments.
  - It is on the external deny list, so MCP and HTTP callers cannot use it.
  - The live gates are in `IntelStubConformers.swift` (`ToolRegistry`) and `IntelDataConformers.swift`; upstream's `ToolRegistry.swift` is excluded.
- **Delete Data.** `Services/Memory/AgentDataWiper.swift`: a failed delete shows an error toast that names the category.

**Facts learned**
- **Distillation test text.** The Intel distiller skips short sessions (`low_novelty`), so a test that drives distillation needs messages of a couple of hundred characters.
- **`HostAPIBridgeServer.swift` is excluded on Intel.** No Intel code inserts pinned facts directly. The sandbox helper in `SandboxManager.swift` posts to `agent/memory/store`, but no Intel handler serves it.
- **i18n script junk.** `scripts/i18n/merge-upstream-keys.py` once added a junk `"list" : {}` key; check the diff after running it.
- **Budget preview.** The context-budget preview (`assembleContext` in `IntelDataConformers.swift`) has no query. It shows identity and facts whatever the signals, so it does not match what recall really sends. Fixing that needs the query; it is left as it is.

**Stage 3, still open**
- **Calibrated 2026-12-16 (local only).** Renée approved the 30 MB download; the files came from `huggingface.co/minishlab/potion-base-8M` (`model.safetensors` SHA-256 `f65d0f32…223de2`, matching Hugging Face's `X-Linked-ETag`), converted in the session scratchpad with the same layout as `StaticEmbeddingModel.parseEmbeddings` (29,528 x 256). Probe results (pure cosine): related facts 0.179-0.683, mean 0.399; unrelated facts at most 0.168 ("Hello, dearie!" vs a coffee fact), mean 0.047; episode related 0.349 vs unrelated 0.027; transcript related 0.480 vs unrelated at most 0.074. The old 0.45 / 0.55 let only 3 of 8 related facts and neither the episode nor the transcript hit through on cosine alone. New `staticLocal` floors: 0.25 facts and episodes, 0.30 transcript (base = signalled). 6 of 8 related facts now pass; misses: "What car do I drive?" vs "green Volvo estate" (0.179, too close to noise) and "Suggest the next upgrade for the home lab" (0.272, passes; found lexically anyway). Memory suites 209 passed; full suite 7932 passed (2 known issues). Cloud floors unchanged (no data): a vector-only hit needs a signal, then 0.50 / 0.60.
- **A curl lesson.** The first download stopped at about 100 KB yet curl exited 0. Always check the size (`x-linked-size`) and the SHA-256 against `X-Linked-ETag` before converting; the converter also asserts `rows x dim x 4` bytes.
- Rosy check: items A and B in `ROSY_BUILD_88_SHORT_LIST.md` cover recall; build 88 had the OLD floors; build 89 (2026-12-16) is the first with the calibrated ones (Rosy item BA).
- To calibrate, run `scripts/memory/cosine_probe.sh <dir with potion.f32, vocab.txt, meta.json>`. It runs the opt-in `IntelMemoryCosineProbeTests` through the safe gate and prints the cosine for 20 labelled pairs.
- The model files must be a converted potion-base-8M. Never take them from the live `~/.osaurus/embeddings`. Downloading them needs Renée's OK: 30 MB from Hugging Face.

Rosy: `ROSY_BUILD_88_SHORT_LIST.md`.
