> Delete this file once every section below is done (or moved elsewhere). Remove a section as soon as it's completed.

# Refactor plan: module structure

Written 2026-12-24 after a review of the whole codebase. Work the sections in order: later ones build on earlier ones where stated. Function names are the anchors; line numbers are left out because they drift.

Rules for every section:

- No behavior change unless the section says so. Saved-variable names and shapes stay as they are.
- Keep `docs/spec.md` in step: the file list ("Files (TOC order)"), the feature section headings and any rule that changes.
- A new Lua file needs a line in `EspiUtils.toc`, and the spec loaders (`loadfile` calls in `spec/`) must load it. CI's syntax check covers `*.lua` in the root.
- Files start as `local _, EspiUtils = ...` and share helpers through that table. `Util.lua` and `Core.lua` load first.
- Verify with (neither tool is installed locally; both run in Docker):

```bash
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/luacheck:v1.2.0 .
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec
```

At the time of writing: 0 lint warnings, 880 passing tests.

## 7. Cheaper Raw Materials refreshes

- **Why**: two repeated costs, estimated from reading the code and not measured in game. (a) `IndexRecipes` re-reads every recipe it could not index (unlearned, no output item, no basic reagents) on every list update, up to twice a second while the window is open. (b) `ComputeList` walks every reagent of every recipe ever indexed on the character on each panel refresh, to collect quality ranks.
- **Where**: `IndexRecipes`, `Register` and `ItemName` in `Materials.lua`; `NoteRanks` and `ComputeList` in `MaterialsCore.lua`.
- **Proposed approach**:
  - (a) Stop reading a learned recipe with no output item after about 3 tries per session. Remember unlearned recipes and check them again on `TRADE_SKILL_SHOW` and `NEW_RECIPE_LEARNED` only.
  - (b) Build the rank map of the index once in `Materials.lua`, drop it where `IndexRecipes` sets `changed`, and pass it as `src.ranks`. Listed recipes' ranks go into a per-call overlay, not the cached map.
  - (c) Request each unloaded item name once per session. If the client keeps reporting an item that never loads, the open panel refreshes about 10 times a second today.
  - (d) Register `BAG_UPDATE_DELAYED`, `GET_ITEM_INFO_RECEIVED` and `PLAYER_REGEN_ENABLED` in the panel's `OnShow` and drop them in `OnHide`. The two `TRADE_SKILL` events stay on.
- **Door**: two-way.
- **Risks / open questions**: measure first with `debugprofilestop` around `IndexRecipes` and `RenderPanel` on a character with several professions, and drop this section if both stay under about 1 ms. (a) changes a documented rule ("tried again on the next list update" in `docs/spec.md`) and the specs "indexes a recipe learned later" and "reads a recipe again when its … wasn't loaded".
- **Suggested scope**: in: (a) to (d). Out: persisting anything new.

## 8. One "unsupported client" state (approved)

- **Why**: `ready` only means that init did not raise an error, so each module handles missing client APIs its own way. `/espiutils mats on` prints "on." where the module can never work, and Food's status says enabled.
- **Where**: `InitModule`, `ModuleOffText` and `Run` in `EspiUtils.lua`; `NewModulePage`/`BuildIfReady` in `Options.lua`; the support checks in `QuestSort.lua` (`SUPPORTED`), `Materials.lua` (`supported`), `Food.lua` (`supported`), `ClassBuffs.lua` and `MouseoverMacros.lua`.
- **Proposed approach**: an init may return `"unsupported"`. `InitModule` stores it in `offReason`, and `ModuleOffText` gets a line for it. The existing checks in `Run` and the settings pages then cover commands and pages, and the per-call checks go away.
- **Door**: two-way. **Changes what players see** on those clients: a module's commands and page show one "off on this client" message. The user approved this on 2026-12-24.
- **Risks / open questions**: Bag Rules stays exempt, since `/espiutils bags probe` has to run there. A class with no tracked buffs is not "unsupported". The "Client support" part of `docs/spec.md` describes today's messages and has to change.
- **Suggested scope**: in: the state, the messages, the docs. Also guard the calls that can still raise an error on a client without them: `C_Spell.GetSpellInfo` and `C_Spell.GetSpellName` in `MouseoverMacros.lua`.

## 9. Move blocked-action recording out of Keep Bags Open (approved)

- **Why**: `KeepBagsOpen.lua` records every action the game blocks for this addon, whichever module caused it, prints it under "Keep bags open:", and stops when that module is off.
- **Where**: `OnBlocked`, `PrintBlocked`, `IsKnownReopenBlock`, `HidePopup` and the event handler in `KeepBagsOpen.lua`; the blocked-action controls on the Keep Bags Open settings page.
- **Proposed approach**: new `BlockedActions.lua` with `Init(store)`, `Print()`, `Clear()` and `SetKnownCase(fn)`. Keep Bags Open supplies the RunBinding case and the "last reopened bags" details. `/espiutils keep blocked` keeps working.
- **Door**: one-way, because it stores data in a new place.
  - **Hits**: each character's list of at most 10 blocked actions, used only for bug reports.
  - **Worst case**: the list looks empty after the update. Nothing else reads it.
  - **Way back**: full, if `EspiUtilsDB.keep.blocked` is copied and left in place; an older version still reads it.
  - **Make it two-way**: write to a new `EspiUtilsDB.blocked`, append a character migration that copies `keep.blocked`, and do not delete the old key.
- **Risks / open questions**: legacy KeepBagsOpen data is copied after the migrations run, so its `blocked` list arrives later. Decided 2026-12-24: ignore it. The user also approved the two-way route above (copy the list, keep the old key). Chat lines change their label.
- **Suggested scope**: in: the move, the migration, the docs. Out: a new command word.

## 10. Suspected bugs that need a check in game first

Each depends on client behavior that could not be confirmed from the code. Check first, then fix or drop.

- **Why**: found in review, not reproduced.
- **Where, check and proposed approach**:
  - `MouseoverMacros.lua`, `sync`: with the game's macro window open and unsaved text in it, a sync that creates or deletes a macro shifts the macro numbers. Check whether the window then saves over a different macro. If so, wait until `MacroFrame` hides.
  - `BagRules.lua`, `FinishDeposit`: with "Deposit reagents" on and many reagent stacks, the sort starts at the first bag update, perhaps before every deposit has landed. Look for "locked items not moved" or gaps. If so, wait until none of the deposited slots is locked, keeping the 2 second limit.
  - `Options.lua`, `BuildMouseover`: the page says to shift-click spells in the spellbook, but nothing puts the link in that box. If nothing appears, insert the spell name with a post-hook while the box has focus, or drop the sentence.
  - `Core.lua`, `BagTooltipMatches`: a tooltip that has its name but not yet its "Use:" text still counts as loaded, and the answer is kept for the session. After a fresh login with only Well Fed food in the bags, check that the reminder appears. If not, wait for `C_Item.IsItemDataCachedByID` and `C_Spell.IsSpellDataCached`.
- **Door**: two-way.
- **Suggested scope**: one fix and one spec per confirmed item.

## 11. Craft list rows act on a recipe, not a row number

- **Why**: a craft list row acts on whatever entry is at its index when clicked. Redraws are debounced by 0.1 s, so a second quick click on "x" removes the next recipe, not the one shown. To limit this, `Materials.lua` has to know about the panel's text-box focus (`CommitTyping`, `OnListChanged`).
- **Where**: `RenderList`, `CommitBox`, `StepButtonClick`, `CommitFocusedBox`, `ListChanged` and the row pool in `MaterialsPanel.lua`; `SetEntryCount`, `RemoveEntry`, `AddToList`, `ClearList` and `model` in `Materials.lua`.
- **Proposed approach**: store `row.recipeID` in `RenderList` and pass it to `model.SetCount` and `model.Remove`, which look the entry up and do nothing when it is gone. Recipe IDs are already unique in the list. The commit before remove and clear can then go; keep it before add and before - / +, which change a count that may be mid-edit. Keep the redraw in combat, so the list doesn't look stale.
- **Door**: two-way.
- **Risks / open questions**: none known. A count typed in a row that has since been reused must go to the recipe it was typed for.
- **Suggested scope**: in: the panel, the model, their specs, the model description at the top of `MaterialsPanel.lua`. Out: the saved list's shape.
