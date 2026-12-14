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
| 3. Calibrate the vector floors, merge, full gate, guide, Rosy list | lead | |

## Rules for this port

- `pinned_fact_keys` is an additive side table, created on every open. **Do not bump `schemaVersion`:** an older build would refuse the database.
- **The vector floors must not be copied from upstream.** Upstream's 0.19 / 0.25 are for a hybrid score (0.5 cosine + 0.5 BM25) on `potion-base-4M`. Intel scores pure cosine on `potion-base-8M`, or on a cloud embedder if one is chosen.
- **Known trap:** until 2026-11-01 Intel recalled on every turn, and a model on Rosy answered the old excerpts instead of the user. Recall without a signal must therefore stay strict: facts and episodes only above the floor, raw transcript never, and a greeting gets nothing but the identity overrides.
- Project memory (`project-<uuid>` lane) stays additive and deduplicated.
- **Deferred:** the External Memory Provider (`Services/Memory/Provider/*`, its settings section, `externalProvider`). It is a seam for outside memory servers that nobody asked for; take it when someone does. Also left out: the LongMemEval benchmark scripts and eval cases.
