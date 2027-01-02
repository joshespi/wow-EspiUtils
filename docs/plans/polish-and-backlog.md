> Delete this file once every section below is done (or moved elsewhere) and reviewed. Mark finished sections [done]; don't remove them.

# Polish and backlog

## Context

Written 2027-01-01 for the EspiUtils repo (public), after reading every Lua file. Paths are relative to its root. Function names are the anchors; line numbers drift.

- **Goal**: fix the gaps found in the review, finish the useful part of the old backlog, and release it together with the finished Battle Shout fix.
- **Done when**: sections 1 to 6 are done, lint and specs pass on Lua 5.4 and 5.1, and 1.24.0 is released. Sections 7 to 11 are finished, dropped after a check, or left here for a later version.
- **Out of scope**: splitting files for size, one shared settings API for all modules, new features other than section 11, merging the `item-purpose` branch, translations.

**Today**

- Version 1.23.1 is released. `main` has uncommitted, finished fixes (Battle Shout at every rank, hidden buff data) in `ClassBuffs.lua`, `spec/classbuffs_spec.lua`, `CHANGELOG.md` and `docs/spec.md`. Keep them.
- Lint: 0 warnings. Specs: 1018 pass on Lua 5.4. Line coverage is 93% or more per file. A coverage run shows `TimedReminders.lua` at 66%, but that number is wrong: its spec calls `debug.sethook`, which switches the coverage tool off.
- The code is in good shape: no unused exports, no TODOs, and the TOC matches the files.

**Decisions** (settled with the user on 2027-01-01)

| Choice | Decision | Rejected |
|---|---|---|
| Scope | Lua 5.1 testing, damaged saves, release and setup checks, old backlog | A subset of these |
| Old plan files | Their open work is merged into this file | Linking to them; leaving them out |
| Game checks | One session with one checklist (section 7) | None; spread through the plan |
| Battle Shout fix | Ships with this work | Its own 1.23.2 release |
| New rebuff classes | Only classes the user can test | All four; none |
| Unplanned extras | 1.24.0 also ships two changes without a section: food above your level is ignored, and spell names with commas are kept whole among others | Taking them out |
| Old plan files, after review | Deleted with the user's yes; git history has them | Keeping them |
| Bag engine cleanup | Only if sorting at an open bank is slow | Doing it anyway; dropping it |

**Assumptions**

- The release is 1.24.0, because section 5 changes what some players see.
- No deadline.

**Risks**

- *The release never ships, and warriors keep waiting for the fix.* Guard: every section leaves `main` ready to release, with its docs and changelog done. Section 12 depends only on sections 1 to 6. If one of those stalls, release without it.
- *Cleaning saved data deletes something good.* Guard: section 4 removes only entries that cannot work, and its specs include realistic good saves that must come out unchanged.
- *The game session never happens.* Accepted by the user. It blocks only sections 8 to 11 and 13.

**Rules for every code section**

- Support retail and WoW Forever. A missing API makes a feature go quiet, never raise an error.
- No behavior change unless the section says so. Saved keys may be added, never renamed or repurposed.
- Update `docs/spec.md` in the same section, and `README.md` and `CHANGELOG.md` ("Unreleased") when players can notice the change.
- A new Lua file in the root needs a line in `EspiUtils.toc` and in the spec loaders.
- Claude must not commit, tag, push or upload. The user does that.
- Verify with these two commands. They don't depend on each other, so run them at the same time:

```bash
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/luacheck:v1.2.0 .
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec
```

## [done] 1. Close the old plan files

- **Who**: Claude.
- **Why**: the same work must not be open in two places.
- **Where**: `docs/plans/refactor-bag-engine.md`, `docs/plans/refactor-module-structure.md`, `docs/plans/reminder-and-craft-upgrades.md`.
- **Proposed approach**: check that each open section is covered here, then put `[done]` at the start of its heading and add the line "Moved to polish-and-backlog.md, section N." Keep the rest of the text. In `refactor-module-structure.md`, also replace its first line with the header line this file uses.

  | Old file | Old section | Section here |
  |---|---|---|
  | refactor-bag-engine | 1, 2 | 10 |
  | refactor-module-structure | 7 | 9 |
  | refactor-module-structure | 8 | 5 |
  | refactor-module-structure | 10 | 7 and 8 |
  | refactor-module-structure | 11 | 6 |
  | reminder-and-craft-upgrades | 1 | 7 |
  | reminder-and-craft-upgrades | 4 | 7 and 11 |
  | reminder-and-craft-upgrades | 9 | 7 and 12 |

- **Door**: two-way.
- **Verify**: `grep -nE '^## ' docs/plans/*.md` shows open numbered sections only in this file.
- **Undo**: `git restore` the three files.
- **Risks / open questions**: none known.
- **Suggested scope**: in: headings, one line each, the header line. Out: deleting the files, which needs the user's yes during review.

## [done] 2. Run the specs on Lua 5.1 too

- **Who**: Claude.
- **Why**: the game runs Lua 5.1, but the specs run on 5.4. CI checks only the syntax on 5.1, so a 5.1-only runtime error could reach players.
- **Where**: `.busted`, new `spec/lua51.lua`, `.github/workflows/lint.yml`.
- **Proposed approach**:
  - Stock Lua 5.1 `xpcall` drops extra arguments; the game's version passes them, and `EspiUtils.SafeCall` relies on that. This is the only difference the specs hit: 1017 of 1018 pass without a stand-in, and all 1018 pass with this one (tried on Ubuntu 24.04 on 2027-01-01):

    ```lua
    local ok, n = xpcall(function(...) return select("#", ...) end, print, 1)
    if ok and n == 0 then
        local raw = xpcall
        function _G.xpcall(fn, handler, ...)
            local args, count = { ... }, select("#", ...)
            return raw(function() return fn(unpack(args, 1, count)) end, handler)
        end
    end
    ```

  - Save it as `spec/lua51.lua` with a comment saying why, and load it through `helper = "spec/lua51.lua"` in `.busted`. It does nothing on 5.4.
  - Add a CI job beside `test`. Install with `sudo apt-get install -y lua5.1 liblua5.1-0-dev luarocks gcc make git unzip`, then `sudo luarocks --lua-version=5.1 install busted 2.2.0-1`, then run `busted spec`. Keep the 5.4 job.
- **Door**: two-way.
- **Verify**: 1018 or more specs pass on both versions. Run the CI job's commands in an `ubuntu:24.04` container with the repo mounted read-only, at the same time as the 5.4 run. After the user pushes, both CI jobs are green.
- **Undo**: `git revert`.
- **Risks / open questions**: the helper was tried with `--helper`, not yet through `.busted`.
- **Suggested scope**: in: the above. Out: a coverage report in CI.

## [done] 3. Release and setup checks

- **Who**: Claude. The user confirms the release check at the next tag.
- **Why**: a release can go out without an entry for its version in `CHANGELOG.md`. The commit hook only lints. The test commands exist only in plan files, which get deleted.
- **Where**: `.github/workflows/release.yml`, `.githooks/pre-commit`, the "Development" part of `README.md`.
- **Proposed approach**:
  - Release: after the "Check tag matches TOC version" step, fail when `CHANGELOG.md` has no line that is exactly `## <version>`, or still has `## Unreleased`.
  - Hook: run the specs as well as lint when Lua files, `.luacheckrc` or `.busted` are staged. Start both at once and fail if either fails. Use the same local-tool-else-Docker choice as today, and keep skipping with a message when neither is available.
  - README: list the lint and spec commands and `git config core.hooksPath .githooks`.
- **Door**: two-way. The release check can only stop a release, never publish one.
- **Verify**: run the changelog check by hand against three temporary copies: a good one, one without the heading, one with "Unreleased". In a temporary clone, confirm the hook refuses a commit with a failing spec and accepts a good one.
- **Undo**: `git revert`.
- **Risks / open questions**: the hook checks the working tree, not the staged version, as it does today.
- **Suggested scope**: in: the above. Out: automatic version bumps.

## [done] 4. Survive damaged saved data

- **Who**: Claude.
- **Why**: confirmed by running `MouseoverMacros.lua` with bad saves. A list entry that is plain text makes `InitMouseover` fail, so the module stays off at every login. An entry without a name raises an error in the sync at login. `docs/spec.md` ("Fallback to defaults") says the loose checks in Mouseover and Bag Rules are not intended.
- **Where**: `InitMouseover` in `MouseoverMacros.lua`; `InitBagRules` in `BagRules.lua`; `InitializeQuestSort` in `QuestSort.lua`; `api.Load` in `Reminder.lua`; `InitializeTimedReminders` in `TimedReminders.lua`; their specs.
- **Proposed approach**:
  - Mouseover: clean this class's list in place, in index order, also past holes. Keep every table entry with a non-blank text name. Turn a plain text entry into `{ name = text, kind = "help" }`. An unknown `kind` becomes `help`, as today. Drop only what has no usable name. `SanitizeCustom` in `TimedReminders.lua` shows the pattern.
  - The other modules: pass `typed = true` to `ApplyDefaults`, so an on/off setting holding something else goes back to its default.
  - Bag Rules log: drop lines that aren't text.
- **Door**: **one-way** for the entries it drops, since WoW writes the cleaned list back.
  - **Hits**: players with a damaged save, in one module.
  - **Worst case**: a listed spell disappears, and the next sync then deletes its macro.
  - **Way back**: add the spell again.
  - **Make it two-way?**: not needed, because only entries without a usable name are dropped.
- **Verify**: specs for a plain text entry, no name, a blank name, a hole in the list and an unknown kind. Specs that a good list, and good Bag Rules, food, rebuff, timed and quest settings, come out unchanged. The list must stay the same saved table.
- **Undo**: `git revert` restores the code, not dropped entries.
- **Risks / open questions**: first check `git log -p -- BagRules.lua` for settings that an older version, or the old EspiBagRules addon, saved as something other than true or false. Convert those instead of resetting them.
- **Suggested scope**: in: the above, and the table in `docs/spec.md`. Out: the saved recipe index, and lists of other classes.

## [done] 5. One "unsupported client" state

- **Who**: Claude.
- **Why**: `EspiUtils.ready` only means that init raised no error, so each module handles missing client functions its own way. `/espiutils mats on` prints "on." where the module can never work, and Food's status says enabled.
- **Where**: `InitModule`, `ModuleOffText` and `Run` in `EspiUtils.lua`; `NewModulePage` and `BuildIfReady` in `Options.lua`; the support checks in `QuestSort.lua` (`SUPPORTED`), `Materials.lua` (`supported`), `Food.lua` (`supported`), `ClassBuffs.lua` and `MouseoverMacros.lua`.
- **Proposed approach**: an init may return `"unsupported"`. `InitModule` stores it in `offReason`, and `ModuleOffText` gets a line for it. The existing checks in `Run` and the settings pages then cover commands and pages, and the per-call checks go away. `EspiUtils.SafeCall` already returns init's results after `true`.
- **Door**: two-way. **Changes what players see** on those clients: a module's commands and page show one "off on this client" message. The user approved this on 2026-12-24.
- **Verify**: a spec per module with its functions missing: the command and the page give the one message, and nothing raises an error. Specs for supported clients still pass.
- **Undo**: `git revert`.
- **Risks / open questions**: Bag Rules stays exempt, since `/espiutils bags probe` has to run there. A class without tracked buffs is not "unsupported".
- **Suggested scope**: in: the state, the messages, "Client support" in `docs/spec.md`, and guards for `C_Spell.GetSpellInfo` and `C_Spell.GetSpellName` in `MouseoverMacros.lua`. Out: supporting more clients.

## [done] 6. Craft list rows act on a recipe, not a row number

- **Who**: Claude.
- **Why**: a craft list row acts on whatever entry is at its index when clicked. Redraws wait 0.1 s, so a quick second click on "x" removes the next recipe, not the one shown.
- **Where**: `RenderList`, `CommitBox`, `StepButtonClick`, `CommitFocusedBox`, `ListChanged` and the row pool in `MaterialsPanel.lua`; `SetEntryCount`, `RemoveEntry`, `AddToList`, `ClearList` and `model` in `Materials.lua`.
- **Proposed approach**: remember in `RenderList` which recipe each row shows, and pass that recipe ID to `model.SetCount` and `model.Remove`. They look the entry up and do nothing when it is gone. Recipe IDs are already unique in the list. The commit before remove and clear can then go; keep it before add and before - / +, which change a count that may be mid-edit. Keep the redraw in combat.
  - `SetRowShown` loops over every field of a row and expects a widget, so keep the recipe ID outside the row table or change that helper.
- **Door**: two-way.
- **Verify**: specs that two clicks on "x" before a redraw remove one recipe, and that a typed count goes to the recipe it was typed for, also after the row is reused.
- **Undo**: `git revert`.
- **Risks / open questions**: none known.
- **Suggested scope**: in: the panel, the model, their specs, and the model description at the top of `MaterialsPanel.lua`. Out: the saved list's shape.

## 7. One game session

- **Who**: user. Claude must not attempt this: it happens inside the game.
- **Depends on**: nothing. Doing it after 1 to 6 also tests those.
- **Why**: sections 8 to 11 rest on client behavior that the code cannot show.
- **Where**: retail and WoW Forever, with the addon folder from this repo. Start with `/console scriptErrors 1`. Steps marked R or F are for that game only.
- **Proposed approach**: write the result next to each line.
  Results reported by the user on 2027-01-01 (not split by game): steps 1 to 6 passed, and step 7 was fast. Steps 8 and 9 have no result yet, and step 10 is open.

  1. Click a Well Fed alert twice quickly. Food is eaten once.
  2. Click a rebuff alert for yourself, then for a party member. Each casts once. Enter combat with an alert up: it hides with no "action blocked" message.
  3. Log in fresh with only Well Fed food in your bags and no buff. The reminder appears.
  4. Open the macro window, type into a macro without saving, and remove a spell with `/espiutils mouseover del <spell>`. Close the window. No other macro was overwritten.
  5. On the Mouseover Macros page, click into the text box and shift-click a spell in the spellbook. Does its name appear in the box?
  6. Turn on "Deposit reagents when the bank is open", carry many reagent stacks, and click the bags' Clean Up at the bank. Look for "locked items not moved", gaps, or a short freeze of the screen.
  7. Turn on `/espiutils bags debug` and sort your bags at a nearly full bank. Note "slowest step" from the last line, for the first sort after login and for a second one. Turn debug off.
  8. On a character with several professions, open a profession with a craft list of a few recipes. Claude supplies a temporary timing patch for `IndexRecipes` and `RenderPanel` before this step. Note the times. The patch is `~/espiutils-timing.patch`: run `git apply ~/espiutils-timing.patch` in the repo, and `git apply -R ~/espiutils-timing.patch` afterwards. Never commit it. It prints each time in chat.
  9. For each class below that you can log in on, run `/dump C_Spell.GetSpellName(ID)`, cast the spell, and check that the buff has the same name.

     | Class | Game | Spell | IDs | Target |
     |---|---|---|---|---|
     | Shaman | R | Skyfury | 462854 | group |
     | Evoker | R | Blessing of the Bronze | 364342 (cast), 381748 (buff) | group |
     | Warlock | F | Demon Skin or Demon Armor | 687, 706 | self |
     | Hunter | F | Trueshot Aura | 19506 | self |

  10. Take screenshots: a clickable alert, sorted bags with the Bag Rules page, the sorted quest tracker, the Raw Materials panel with a craft list, a craft list tooltip, and the main settings page. Hide character and guild names. Save them in `screenshots/`.
- **Door**: two-way. Step 4 can overwrite a macro, so use a throwaway one and copy any macro you care about first.
- **Verify**: every line has a result for each game it applies to, or "not tested".
- **Undo**: not needed. The timing patch is removed afterwards.
- **Risks / open questions**: the spell IDs come from memory. A class nobody can test is left out.
- **Suggested scope**: this checklist only.

## [done] 8. Fix the suspected bugs that were confirmed

- **Status**: on 2027-01-01 the user chose to add the fixes for steps 3 to 6 without the game checks, as safeguards. Code, specs and docs are done and go out with 1.24.0. The user then reported that steps 1 to 6 passed in game, so steps 1 and 2 need no fix.
- **Who**: Claude.
- **Depends on**: 7, steps 1 to 6.
- **Why**: found in review, not reproduced. Anything that passed its check is dropped.
- **Where** and **Proposed approach**:
  - Steps 1 and 2, `Banner.lua` (`PreClick`, `PostClick`, `SetClick`): diagnose from the result. No fix is planned in advance.
  - Step 3, `BagTooltipMatches` in `Core.lua`: a tooltip that has its name but not yet its "Use:" text counts as loaded, and that answer is kept for the session. Wait for `C_Item.IsItemDataCachedByID` and `C_Spell.IsSpellDataCached` where they exist.
  - Step 4, `sync` in `MouseoverMacros.lua`: wait until `MacroFrame` hides.
  - Step 5, `BuildMouseoverPage` in `OptionsMouseover.lua`: insert the spell name with a post-hook while the box has focus, or drop the sentence from the page.
  - Step 6, `FinishDeposit` in `BagRules.lua`: wait until none of the deposited slots is locked, keeping the 2 second limit.
- **Door**: two-way.
- **Verify**: one spec per fix that fails without it, then repeat that step in game.
- **Undo**: `git revert`.
- **Risks / open questions**: none beyond the checks.
- **Suggested scope**: confirmed items only.

## 9. Cheaper Raw Materials refreshes

- **Who**: Claude.
- **Depends on**: 7, step 8. **Drop this section if both times stay under about 1 ms.**
- **Why**: `IndexRecipes` re-reads every recipe it could not index on every list update. `ComputeList` walks every known recipe on each refresh to collect quality ranks.
- **Where**: `IndexRecipes`, `Register` and `ItemName` in `Materials.lua`; `NoteRanks` and `ComputeList` in `MaterialsCore.lua`.
- **Proposed approach**:
  - Stop reading a learned recipe with no output item after about 3 tries per session. Check unlearned recipes again only on `TRADE_SKILL_SHOW` and `NEW_RECIPE_LEARNED`.
  - Build the rank map of the index once in `Materials.lua`, drop it where `IndexRecipes` sets `changed`, and pass it as `src.ranks`. Ranks of listed recipes go into a per-call overlay, not the cached map.
  - Request each unloaded item name once per session.
  - Register `BAG_UPDATE_DELAYED`, `GET_ITEM_INFO_RECEIVED` and `PLAYER_REGEN_ENABLED` only while something needs them. The item tooltips (`Tooltip.Forget`) still need bag changes with the panel closed.
- **Door**: two-way.
- **Verify**: specs for each point, and the same timing in game afterwards.
- **Undo**: `git revert`.
- **Risks / open questions**: this changes a documented rule ("tried again on the next list update" in `docs/spec.md`) and the specs "indexes a recipe learned later" and "reads a recipe again when its … wasn't loaded".
- **Suggested scope**: in: the above. Out: saving anything new.

## [done] 10. Faster bag sorting at an open bank

- **Status**: dropped on 2027-01-01. The user reported sort times under the limits below. No code was changed.
- **Who**: Claude.
- **Depends on**: 7, step 7. **Drop this section if the slowest step stays under about 5 ms**, and under about 16 ms for the first sort after login.
- **Why**: a bag sort at an open bank reads every bank slot on every step, also after the merging is finished, and fully classifies each item. Both kinds of region share one list, told apart by a `mergeOnly` flag that each pass must check.
- **Where**: `Step`, `Start` and `BankClosed` in `BagSort.lua`; `CanCross`, `PlanCrossMerges` and `PlanFills` in `BagPlan.lua`; `Scan` and `Classify` in `BagRulesCore.lua`; `AddMergeOnly`, `StartSort` and the event handler in `BagRules.lua`.
- **Proposed approach**:
  1. Cleanup, no behavior change. `Start` takes `regions` (sorted) and `mergeWith` (merged with only); only the scan and `PlanCrossMerges` see both. Keep scanned records on the region (`region.recs`) and drop `snaps`. Leave `region.general` as a fact about the container. Pass `PlanFills` its source region. Replace `BankClosed` with `DropRegions(isGone, reason)`, where `BagRules.lua` supplies the test and the text.
  2. Speed. Build a minimal record for merge-only slots: link, count, stack size, lock and key. Stop scanning those regions once `PlanCrossMerges` plans nothing, unless a stack was skipped because it is locked or not loaded. If only the first scan is slow, scan one region per tick on the first pass.
- **Door**: two-way in code. A mistake could rearrange a player's bank, so finish and test part 1 before part 2.
- **Verify**: all bag specs pass after each part, plus a spec that a merge-only region is never reordered. In game, repeat step 7 of section 7 and compare bag and bank order before and after.
- **Undo**: `git revert`.
- **Risks / open questions**: the planner signatures change, so `spec/bagplan_spec.lua` needs updating. Items that arrive in the bags late in a sort would no longer merge into the bank.
- **Suggested scope**: in: the above. Out: caching between sorts, and merging `PlanMerges` with `PlanCrossMerges`.

## 11. Rebuff for more classes

- **Who**: Claude.
- **Depends on**: 7, step 9. Only the classes that passed.
- **Why**: only Priest, Mage, Druid, Warrior and Paladin have entries.
- **Where**: `CLASS_BUFFS` in `ClassBuffs.lua`, `BuildRebuff` in `Options.lua`, `spec/classbuffs_spec.lua`.
- **Proposed approach**: add one entry per confirmed class. An entry does nothing when the player doesn't know its spells, so one table serves both games. Use `ranks` for a spell whose higher ranks replace the first, as for Battle Shout.
- **Door**: two-way. **Changes what players see**: these classes start getting reminders, since rebuff is on by default.
- **Verify**: a spec per entry. In game, the alert appears when the buff is missing and goes away once cast.
- **Undo**: remove the entry.
- **Risks / open questions**: a wrong entry nags players, so an unconfirmed one is left out.
- **Suggested scope**: in: the table in section 7. Out: Lightning Shield, Hunter aspects, poisons, imbues, and new buffs for classes already covered.

## [done] 13. Deposit reagents in batches

- **Status**: dropped on 2027-01-01. The user reported no freeze. No code was changed.
- **Who**: Claude.
- **Depends on**: 7, step 6. **Drop this section if the screen doesn't freeze** when many reagent stacks are deposited.
- **Why**: Clean Up sends every reagent stack to the bank in one frame. `BagSort.lua` caps its own moves at 12 per step because sending many at once froze the screen: each fires lock and bag events and redraws the bags. While waiting, `CheckDeposit` also walks the deposited slots again on every `ITEM_LOCK_CHANGED`.
- **Where**: `DepositReagents`, `SortAfterDeposit`, `CheckDeposit`, `CancelDepositWait` and `CleanUpBags` in `BagRules.lua`; "bank deposit" in `spec/bagrules_spec.lua`.
- **Proposed approach**: collect the slots first, then send about 12 every 0.05 seconds. Check each slot's item and lock again before sending it. Stop on combat, when the bank closes, and on `/espiutils bags stop`. Count the 2 second limit from the last batch. Run `CheckDeposit` through `EspiUtils.Debounce` for `ITEM_LOCK_CHANGED` only. Consider first whether `BagSort.Start` could take the deposited slots and wait for them before its first scan: it already polls its own moved slots (`PendingLocked`), so there would be one lock wait instead of two. Its timeout stops the sort, while a deposit's must go on to sort.
- **Door**: two-way.
- **Verify**: specs for more than one batch, for each way to stop, and for a slot whose item changed before its batch. Then repeat step 6 in game.
- **Undo**: `git revert`.
- **Risks / open questions**: a player can use the bags between batches, which can't happen today.
- **Suggested scope**: in: the above. Out: batching anything else.

## 12. Release 1.24.0

- **Status**: step 1 is done, and tags `v1.24.0` and `v1.25.0` are on GitHub (checked 2027-01-01). Not checked: that the release workflow was green. Step 4 waits for the screenshots from section 7.
- **Who**: Claude for the version number and proofreading. User for the rest; Claude must not commit, tag, push or upload.
- **Depends on**: 1 to 6. Include 7 to 11 and 13 only as far as they are finished.
- **Why**: warriors are waiting for the Battle Shout fix, which ships here.
- **Where**: `EspiUtils.toc`, `CHANGELOG.md`, `README.md`, `docs/spec.md`, `screenshots/`, the CurseForge page.
- **Proposed approach**:
  1. Claude: set the TOC version to 1.24.0, rename "Unreleased" to "1.24.0", and read the changelog, README and spec against the code.
  2. User: play with the build in both games for a few days.
  3. User: commit, tag `v1.24.0` and push.
  4. User: upload the new screenshots to CurseForge, if section 7 produced them.
- **Door**: **one-way**.
  - **Hits**: everyone who updates.
  - **Worst case**: Lua errors or lost settings. It would show up as Discord or GitHub reports.
  - **Way back**: publish a fixed version; players can also turn features off.
  - **Make it two-way?**: a few days of local play first. An alpha build is another option.
- **Verify**: lint and specs pass on both Lua versions and the release workflow is green. Back up the WTF folder, update from a real 1.23.1 save, and confirm that settings, macros and bag order are unchanged.
- **Undo**: publish 1.24.1.
- **Risks / open questions**: none known.
- **Suggested scope**: in: the above. Out: a trailer or a website.
