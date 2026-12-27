> Delete this file once every section below is done (or moved elsewhere) and reviewed. Mark finished sections [done]; don't remove them.

# Refactor plan: bag sort engine

## Context

Written 2026-12-27 after a review of the bank sort and cross-bag merge change. Shared pair picking, partial-stack grouping and the start checks were already cleaned up in that review. No behavior change in either section. Verify with:

```bash
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/luacheck:v1.2.0 .
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec
```

## 1. Separate "sort these" from "only merge with these"

- **Why**: both kinds of region share one list, told apart by a `mergeOnly` flag that each pass has to check. A new pass that forgets the check would rearrange a container the player didn't ask to sort. `AddMergeOnly` also overwrites `region.general` just to skip classification work, so the field is untrue for its other readers. The generic engine knows about the bank through `BankClosed` and `region.bank`.
- **Where**: `Step`, `Start` and `BankClosed` in `BagSort.lua`; `CanCross`, `PlanCrossMerges` and `PlanFills` in `BagPlan.lua`; `AddMergeOnly`, `StartSort` and the `BANKFRAME_CLOSED` handler in `BagRules.lua`.
- **Proposed approach**:
  - `Start` takes `regions` (sorted) and `mergeWith` (merged with only). Only the scan and `PlanCrossMerges` see both.
  - Keep the scanned records on the region (`region.recs`, next to `region.des`) and drop the parallel `snaps` array.
  - Leave `region.general` as a fact about the container. The list a region is in says whether it needs full classification.
  - Pass `PlanFills` its source region instead of relying on `regions[1]`.
  - Replace `BankClosed` with `DropRegions(isGone, reason)`; `BagRules.lua` supplies the test and the text.
- **Door**: two-way.
- **Risks / open questions**: the planner signatures change, so `spec/bagplan_spec.lua` needs updating.
- **Suggested scope**: in: the above. Out: merging `PlanMerges` and `PlanCrossMerges` into one pass, which changes which stacks merge first.

## 2. Less scanning of merge-only regions

- **Why**: a bag sort at an open bank reads every bank slot on every step, also after the merging is finished, and classifies each item although merging needs only its link, count, stack size, lock and key. Up to about 600 extra slots per step, estimated from the code and not measured in game.
- **Where**: `Step` in `BagSort.lua`, `Scan` and `Classify` in `BagRulesCore.lua`.
- **Proposed approach**: do section 1 first. Build a minimal record for merge-only slots. Stop scanning those regions once `PlanCrossMerges` plans nothing, unless a stack was skipped because it is locked or its data hasn't loaded.
- **Door**: two-way.
- **Risks / open questions**: measure first with `/espiutils bags debug` ("slowest step") on a full bank, and drop this section if it stays under about 5 ms. The first scan of a full bank also reads a tooltip per distinct item; if that step exceeds about 16 ms, scan one region per tick on the first pass. Items that arrive in the bags late in a sort would no longer merge into the bank.
- **Suggested scope**: in: the above. Out: caching anything between sorts.
