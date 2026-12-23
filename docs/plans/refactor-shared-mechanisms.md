> Delete this file once every section below is done (or moved elsewhere). Remove a section as soon as it's completed.

# Refactors parked by the whole-codebase review (2026-12-23)

Sections are independent unless one says otherwise. Run the specs with `docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec` and the linter with `docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/luacheck:v1.2.0 .`.

## 1. One init path and one "module is off" gate

- **Why**: Only the three modules that replace an old addon (bags, keep, mouseover) record whether they started. The others go through a bare `Start()` whose result is dropped, so if Quest sort or Raw Materials fails to start, its command and settings page raise a second error. Other modules carry their own scattered guards.
- **Where**: `EspiUtils.lua` (`LEGACY`, `Start`, `InitModule`, `RunModule`, the `ADDON_LOADED` handler), `Options.lua` (page builders, `s and s.enabled` in `BuildTimed`), `Reminder.lua` (`HandleBuffReminderCommand` returns silently), `TimedReminders.lua` (`HandleTimedReminderCommand` has its own message).
- **Proposed approach**: One module table (key, title, init, store, handler, optional `legacy = {...}`) and one init loop that always sets `EspiUtils.ready` or `EspiUtils.offReason`. Check it once in `Run()` and once in the Options page builder, then delete the per-module guards.
- **Door**: two-way.
- **Risks / open questions**: Keep the current init order. A module that is off must still print its reason for its short slash commands (`/kbo` and so on).
- **Suggested scope**: In: init, gating, removing guards. Out: saved-data migrations and the legacy copy logic.

## 2. Separate planning from issuing in the bag sort engine

- **Why**: The move budget (`OutOfMoves()`) is checked inside every pass, and it sets `run.carry` as a side effect of asking a question. Every new pass must repeat the checks. Separately, a conjured item whose tooltip had not loaded is meant to be retried on the next pass (see the comment in `IsConjured`), but `Scan` reuses the old record, so it stays in the wrong group for the rest of that sort. The same applies to item data that `StaticInfo` could not read yet.
- **Where**: `BagRules.lua`: `Move`, `OutOfMoves`, `PickPair`, `MergeRegion`, `FillSpecialBags`, `OrderRegion`, `Step`, `Scan`, `Classify`, `IsConjured`, `StaticInfo`.
- **Proposed approach**: Passes return a list of planned moves (`{ from, to, amount }`). One issuer sends the first `MAX_MOVES_PER_STEP` and sets the carry flag when more remain. Mark `tried` and `fillTried` when a move is issued, not when it is planned. Have `Classify` flag a record it could not fully read, and have `Scan` classify flagged records again.
- **Door**: two-way.
- **Risks / open questions**: `BagRules.lua` has no specs, so write engine specs first. An item whose data never loads must not keep a sort running.
- **Suggested scope**: In: the engine and the retry fix. Out: classification rules, saved order format, button hook.

## 3. Move the shared library out of Reminder.lua

- **Why**: `Print`, `Printer`, tooltips, `AfterCombat`, `WhenFrame`, the secret-value checks, `LAST_BAG`, `NumSlots` and `BagTooltipMatches` sit behind the buff reminder code, so they are hard to find and specs have to stub them.
- **Where**: `Reminder.lua` from `HandleToggleCommand` down; `EspiUtils.toc`; the file list in `docs/spec.md`; `spec/helpers.lua` and the stubs in `spec/questsort_spec.lua` and `spec/food_spec.lua`.
- **Proposed approach**: Move them unchanged to a new `Core.lua`, loaded right after `Util.lua`. Leave the General settings and the reminder factory in `Reminder.lua`.
- **Door**: two-way.
- **Risks / open questions**: TOC order matters: `Banner.lua` and every module need these at load time.
- **Suggested scope**: In: the move, and specs loading the real helpers. Out: changing any helper's behavior.

## 4. Attach the Raw Materials panel with WhenFrame

- **Why**: `Materials.lua` has its own attach-and-retry code (`attached`, `attacher`, `AttachPanel` returning true or false), while Quest sort uses `EspiUtils.WhenFrame` for the same job. The `attacher` frame also wakes on every addon load until the professions window first loads.
- **Where**: `Materials.lua` (`AttachPanel`, `attacher`, `InitializeMaterials`), `Reminder.lua` (`WhenFrame`).
- **Proposed approach**: `WhenFrame(getSchematicForm, "Blizzard_Professions", AttachPanel, { combat = true, missing = function() end })`.
- **Door**: two-way.
- **Risks / open questions**: Confirm which addon owns `ProfessionsFrame` on each supported client; a wrong name means no panel. Easier after section 3, since the specs could then load the real `WhenFrame`.
- **Suggested scope**: In: attaching. Out: panel rendering.

## 5. Pull the spell picker out of BuildMouseover

- **Why**: `BuildMouseover` is about 185 lines with functions nested four deep, and the create, size and label button block is repeated five times in the file.
- **Where**: `Options.lua`: `BuildMouseover`, `openPicker`, `makePickRow`, `AddButtons`.
- **Proposed approach**: A file-level `CreateSpellPicker(mo, onAdded)` returning the frame, still created on first use, plus a small `NewButton(parent, width, height, text)`.
- **Door**: two-way.
- **Risks / open questions**: No spec covers `Options.lua`; check the page in game.
- **Suggested scope**: In: moving code. Out: layout or behavior changes.
