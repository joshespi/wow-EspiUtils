> Delete this file once every section below is done (or moved elsewhere). Remove a section as soon as it's completed.

# Refactor plan: QuestSort.lua

Specs: `spec/questsort_spec.lua` covers SortOnce, KeepEasy, Apply rollback and AutoSort on a modern and a Classic stub. Run with `docker run --rm -v "$PWD:/data" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec`. Keep it green after each section.

## One client-API adapter

**Why:** Client detection is split. `ReadQuest`, `ReadWatches`, `ReadLog` and `EffectiveLevel` branch on `MODERN`, but `Add`/`Remove`, `WatchCount` and `IsDungeonQuest` each check for their own `C_QuestLog.*` functions. On a client where `C_QuestLog.AddQuestWatch` exists but `MODERN` is false, a log index (the Classic key) would go to a quest-ID API. Every new path adds another place to keep in sync.

**Where:** `QuestSort.lua`: `MODERN`, `ReadQuest`, `ReadWatches`, `ReadLog` (count), `Add`, `Remove`, `EffectiveLevel`, `IsDungeonQuest`, `WatchCount`.

**Proposed approach:** At load, build one `API` table from either the modern or the Classic functions: `count()`, `read(i)`, `watches()` (keys in watch order), `add(key)`, `remove(key)`, `watchCount()`, `tagID(questID)`, `difficulty(q)`. The rest of the file calls only `API.*`. Keys stay quest IDs on modern and log indexes on Classic, chosen in one place.

**Risks / open questions:** Which Classic flavours (Era, Cata/MoP Classic) have a partial `C_QuestLog`? Check each `.toc` interface target before choosing per-function fallbacks or all-or-nothing. The spec stubs must match whichever mix is real. Also: on a client with neither `C_QuestLog.GetQuestTagInfo` nor global `GetQuestTagInfo`, `IsDungeonQuest` returns false, so Sort tracks dungeon and raid quests without a word; `tagID(questID)` should say when tags are unknown so SortOnce can tell the user.

**Suggested scope:** In: the adapter and switching callers over. Out: any behaviour change.

## Expand Classic quest headers instead of backfilling from watches

**Why:** On Classic, `GetNumQuestLogEntries` doesn't see quests under collapsed headers. `ReadLog` makes up for it by adding tracked quests from `ReadWatches`, so untracked quests under a collapsed header are skipped. The README has to explain this ("skipped unless they're already tracked").

**Where:** `QuestSort.lua`: `ReadLog`, and `Apply` (keys are log indexes on Classic, so they shift when headers expand or collapse). `README.md`, Quest Tracker section.

**Proposed approach:** Record which headers are collapsed, call `ExpandQuestHeader(0)`, read the log and apply the watches, then collapse the recorded headers again. Do the read and the apply inside one expanded window, because the indexes change on collapse. Drop the watch backfill and the README caveat.

**Risks / open questions:** Expanding fires `QUEST_LOG_UPDATE` and may flicker an open quest log. Indexes shift between expand and collapse, so the original state has to be recorded by header title. Does `AddQuestWatch` by index stay correct after re-collapsing? Test in game on Era.

**Suggested scope:** In: the Classic path of SortOnce and KeepEasy. Out: retail and AutoSort, which only reads watches.

## Verify Apply by order, not by count

**Why:** `Apply` checks the swap with `WatchCount() < others + #sorted`, where `others = WatchCount() - #list`. That only holds while `ReadQuest`'s filter (hidden, task, bounty) matches what `WatchCount` counts, and it can't tell when the game kept the quests but in the wrong order.

**Where:** `QuestSort.lua`: `Apply`.

**Proposed approach:** After the adds, compare `SameOrder(ReadWatches(), sorted)`. If they differ, roll back as today.

**Risks / open questions:** Does `ReadWatches` ever return a different order right after the adds, before events settle? If it does, every Apply would roll back. AutoSort's MAX_PASSES already covers a game that reorders later. Check the tracker's watch-order behaviour on retail and Classic before switching.

**Suggested scope:** In: Apply's success check and its spec cases. Out: the rollback itself.

## Store the difficulty level once

**Why:** `IsEasy` judges by scaled level (`GetQuestDifficultyLevel`), but `Arrange`, `Unsorted` and `ComesBefore` sort by raw `q.level`. Only the KeepEasy fallback rewrites `q.level` to the scaled one. Sorting and colour can disagree on retail with level scaling.

**Where:** `QuestSort.lua`: `ReadQuest`, `EffectiveLevel`, `IsEasy`, `KeepEasy` fallback, `ComesBefore`.

**Proposed approach:** Have `ReadQuest` store `difficulty` (scaled level where the client has it, otherwise `level`). Decide which one sorts: probably the scaled level everywhere, so the order matches the colours. Then drop the fallback's in-place rewrite.

**Risks / open questions:** This is a behaviour change: on retail, the automatic sort order can shift for scaled quests. Confirm with the user which level the tracker order should follow. Update the spec cases that use `diff`.

**Suggested scope:** In: one level source per quest. Out: changing what counts as green.
