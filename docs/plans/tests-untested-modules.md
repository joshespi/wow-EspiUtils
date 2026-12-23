> Delete this file once every section below is done (or moved elsewhere). Remove a section as soon as it's completed.

# Tests for modules that have none (review of 2026-12-23)

Existing pattern: each spec loads one file with `loadfile` into a fake addon from `spec/helpers.lua` and stubs the WoW globals it needs. Extend `helpers.lua` rather than copying stubs. `docs/spec.md` states the expected behavior.

Verify with:

- `docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec`
- `docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/luacheck:v1.2.0 .`

Every section is a two-way door: only specs and spec helpers change. If a test shows the code is wrong, report it; do not bend the test.

## 1. Saved-settings upgrades and startup (`EspiUtils.lua`)

- **Why**: A mistake here damages players' saved settings, which a later release cannot restore.
- **Where**: `RunMigrations`, `CHARACTER_MIGRATIONS`, `ACCOUNT_MIGRATIONS`, `Migrate`, `InitModule`, `Start`, `Run`.
- **Proposed approach**: Stub every module's init and handler on the fake addon, load the file, then fire `ADDON_LOADED` through the captured event handler.
- **Cases**: each migration from its old shape; running each twice; a save with a higher `schema` is left alone; a non-number `schema`; an old addon's data is copied once and never over real settings; nothing is copied while the old addon is enabled; one failing init does not stop the rest; `Run` dispatches aliases, opens settings for `options`, and refreshes built pages.
- **Risks / open questions**: None known.
- **Suggested scope**: In: the above. Out: help text wording.

## 2. Bag sort engine (`BagRules.lua`)

- **Why**: The most complex untested code, and the refactor in `refactor-shared-mechanisms.md` section 2 needs it covered first.
- **Where**: `NormalizeOrder`, `InitBagRules`, `Classify`, `Compare`, `BuildRegions`, `Scan`, `Step` and the passes it runs, `DepositReagents`.
- **Proposed approach**: A fake bag model in `helpers.lua` that implements pickup, split, swap, merge and locks, driven by a fake ticker. Assert the final layout, not individual moves.
- **Cases**: mixed bags reach the expected order; partial stacks merge; a messy bag never issues more than 12 moves in a step; combat stops the sort; locked items are reported; a lock that never clears times out; ignored bags are untouched; reagents fill the reagent bag; a client with no `Enum.BagIndex.ReagentBag` sorts and deposits without error; invalid, incomplete and older saved orders.
- **Risks / open questions**: The fake bag model must match how the client stacks and swaps items.
- **Suggested scope**: In: engine and order validation. Out: reading on-screen button positions.

## 3. Banner queue and visibility (`Banner.lua`)

- **Why**: Every alert goes through it, and its priority, pause and wait rules interact.
- **Where**: `CanPreview`, `Visibility`, `Pick`, `Render`, `Push`, `Update`, `Dismiss`, `Preview`, `Init`.
- **Proposed approach**: Extend `FakeUI` with animation groups, mouse and scale methods, and use a fake clock whose timers can be cancelled.
- **Cases**: timed alerts go before persistent ones; an alert interrupted by combat resumes with its remaining time and does not rerun `onShow`; the 60 second wait limit and the `hold` exception; each hide option; AFK and instance rules apply only to `timed` alerts; previews ignore hide options but are refused in combat, while dead and during a cinematic; bad saved positions and scales are dropped.
- **Risks / open questions**: None known.
- **Suggested scope**: In: queue and visibility. Out: dragging and resizing.

## 4. Rebuff reminder and shared reminder code (`ClassBuffs.lua`, `Reminder.lua`)

- **Why**: Aura caching decides what is reread, so a mistake shows stale or missing reminders.
- **Where**: `RebuildGroup`, `ReachableUnits`, `AuraEventMatters`, `GetRebuffState`; `NewBuffReminderAPI`, `AfterCombat`, `WhenFrame`, `HandleReminderCommand`.
- **Proposed approach**: Fake units with auras, capture event handlers, and fire `UNIT_AURA` with and without a payload.
- **Cases**: missing and expiring buffs per target type; a member out of range is skipped and reread on return; mana-only buffs skip warriors; Paladin reports only expiring blessings; a warrior ignores other members' aura events; secret values give no reminder; the countdown edits in place; `AfterCombat` keeps the last function per key; `WhenFrame` reports a missing frame once.
- **Risks / open questions**: None known.
- **Suggested scope**: In: the above. Out: spell ID correctness.

## 5. Keep Bags Open (`KeepBagsOpen.lua`)

- **Why**: It tells player closes from game closes by hook order, which is easy to break.
- **Where**: `Reconcile`, `SaveState`, `Process`, `OnGameMenuToggle`, `OnBlocked`, `SetEnabled`, `SetReagent`.
- **Proposed approach**: Fake bag frames with script hooks and a `hooksecurefunc` for globals.
- **Cases**: a player close is saved, a game close is undone; Escape with and without another window open; closed bags wait for combat to end; the retry limit; a blocked `RunBinding()` is quiet only after a reopen; the blocked list keeps 10 entries and counts repeats.
- **Risks / open questions**: Taint cannot be tested outside the game.
- **Suggested scope**: In: the above. Out: anything about taint.

## 6. Level-up chat and macro sync (`Bewsh.lua`, `MouseoverMacros.lua`)

- **Why**: One posts to other players and the other deletes macros.
- **Where**: `PostChat`, `FlushChat`, `TellStory`; `apply`, `prune`, `isOurMacro`, `macroName`, `resolveSpell`. `spec/mouseovermacros_spec.lua` already covers the list.
- **Proposed approach**: Record sent messages; model macros as a list with create, edit and delete.
- **Cases**: nothing is posted with both options off; locked chat is queued, then sent only to channels still open; hand-made `MO ` macros are never deleted; account macros with the same name are skipped; full macro slots; a long name with multi-byte characters is cut cleanly; fuzzy and ambiguous spell names.
- **Risks / open questions**: None known.
- **Suggested scope**: In: the above. Out: `Options.lua`, which stays an in-game check.
