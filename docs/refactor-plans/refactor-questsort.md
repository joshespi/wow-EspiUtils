> Delete this file once every section below is done (or moved elsewhere). Remove a section as soon as it's completed.

# Refactor plan: QuestSort.lua and Materials.lua follow-ups

Specs: `spec/` covers QuestSort (SortOnce, KeepEasy, Apply rollback, AutoSort on modern and Classic stubs) and the Materials breakdown. Run with `docker run --rm -v "$PWD:/data" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec`. Keep it green after each section.

## Stable keys for Classic quests

**Why:** Classic keys are log indexes, and they shift when headers expand or collapse. `API.withFullLog` works around this, but the rule that `ReadLog`, `ReadAll`, `Swap` and `TrackOnly` must run inside the window is only a comment, and nothing enforces it. A missed caller silently brings back the skipped-quest bug. Collapsed headers are also remembered by title, so two headers with the same title get collapsed wrong.

**Where:** `QuestSort.lua`, in the Classic branch of the `API` adapter (`read`, `watches`, `add`, `remove`, `withFullLog`), plus `SortOnce` and `KeepEasy`, which wrap their whole bodies in `withFullLog`.

**Proposed approach:** Pick one of these:
- (a) Key Classic quests by questID, and map questID to the current log index at the moment of add or remove, by scanning `GetQuestLogTitle`. Expansion is then only needed for reading.
- (b) Make the window the unit of work. `API.session(fn)` passes `fn` a handle that has `read`, `watches` and `apply` on it, and `ReadAll` and `TrackOnly` take that handle. Out-of-window use then has nothing to call.

To fix duplicate header titles, remember headers by their order among headers rather than by title.

**Related:** AutoSort runs outside the expanded window, so on Classic a tracked quest under a collapsed header has no log index. AutoSort can't place it, and it stays wherever it was in the tracker. Stable keys would fix this as well.

**Risks / open questions:**
- Some old Classic clients may not return questID from `GetQuestLogTitle`. Check this per flavour before choosing (a).
- `AddQuestWatch` on a quest under a collapsed header: does it work without expanding the header?

**Suggested scope:** In scope: the Classic adapter, the callers of `withFullLog`, and specs for duplicate header titles. Out of scope: the retail branch.

## One success check for Swap

**Why:** `Apply` checks a swap by reading the watches back and comparing their order (`SameOrder`). `TrackOnly` still checks by watch count (`API.watchCount() - others < #wanted`). The count check can't see a reorder, and it breaks when the `read` filter and the watch count disagree. The retail `read` drops hidden, task and bounty quests, while Classic `watches()` is unfiltered, so they disagree in a different way on each client.

**Where:** `QuestSort.lua`: `Swap`, `Apply`, `TrackOnly`, and `API.watches` / `API.read` / `API.watchCount`.

**Proposed approach:**
- Have `API.watches()` be the single definition of "tracked quests this module owns". Have it also return the count of the others, so the `others` math lives in one place.
- Add `Verify(wanted)`, which compares watch keys only, with no `GetInfo` and no difficulty lookup. Use it in both `Apply` and `TrackOnly`. This also cuts `Apply`'s full `ReadWatches` re-read on the AutoSort path.
- `TrackOnly` still needs a "taken" count for its message. Derive it from how many keys matched.

**Risks / open questions:** `TrackOnly` deliberately keeps a partial result rather than rolling back. Keep that behaviour, and only change how success is measured.

**Suggested scope:** In scope: QuestSort's verify path and the adapter's watch functions. Out of scope: the sort order and the messages, except where "taken" changes.

## Pure Materials core instead of the test seam

**Why:** The specs reach `Compute` through `EspiUtils.Materials._test`, which only exists when `EspiUtils.__materialsTest` is set before load. That puts a test-only branch in shipped code, and every new local the specs need adds another export to it.

**Where:** `Materials.lua`: `Lookup`, `AddRaw`, `Expand`, `Compute`, `MAX_DEPTH`, and the `_test` block near the `EspiUtils.Materials` table. Also `spec/materials_spec.lua`.

**Proposed approach:**
- Move the pure breakdown logic into `MaterialsCore.lua`. It takes its data sources (recipe index, item counts, names, settings) as arguments and exports on `EspiUtils.MaterialsCore`.
- `Materials.lua` calls it with the real WoW sources.
- Specs load only the core file, with plain tables and no WoW stubs.
- Add the new file to the `.toc` before `Materials.lua`.

**Risks / open questions:** `Compute` may read upvalues such as `db` and the item cache. List them before splitting.

**Suggested scope:** In scope: the split, the `.toc` change, and pointing the specs at the core. Out of scope: any behaviour change to the breakdown.

## Shared spec helpers

**Why:** `spec/questsort_spec.lua` and `spec/materials_spec.lua` each hand-roll the same save and restore of a GLOBALS list. They also each have their own fake `addon.Printer`, `SubTable` and `ApplyDefaults`. When those helpers change, both stubs have to be edited.

**Where:** The `GLOBALS` / `saved` handling and the `addon` table in both spec files.

**Proposed approach:** Add `spec/helpers.lua` with:
- `SaveGlobals(names)`, which returns a restore function
- `FakeAddon(extra)`, which provides the common stubs

`require` it from both specs. Busted runs from the repo root, so set `package.path` or use `.busted` config.

**Risks / open questions:** None beyond the load path.

**Suggested scope:** Specs only. No production code changes.
