> Delete this file once every section below is done (or moved elsewhere) and reviewed. Mark finished sections [done]; don't remove them.

# Reminder, crafting and settings upgrades

## Context

Written 2026-12-28 for the EspiUtils repo (public). Paths are relative to its root. Start from `main` (clean at 1.22.0 when this was written). Function names are the anchors; line numbers drift.

- **Goal**: eight player-facing improvements, shipped together as 1.23.0.
- **Done when**: sections 2 to 9 are done, lint and specs pass, each feature has been checked in game on retail and WoW Forever, and an existing player's settings and bags look the same after updating, apart from the new default-on features listed under Decisions.
- **Out of scope**: anything using QuestieDB (including quest items in Bag Rules), selling junk, a "what's new" message, translations, weapon poisons and imbues, Auctionator or TSM integration, per-reminder sounds or snoozes, and the work in `refactor-bag-engine.md` and `refactor-module-structure.md`.

**Today**

- `Banner.lua` draws every alert in one plain frame. Persistent alerts (Well Fed, rebuff) ignore the mouse. Alerts never show in combat.
- `Reminder.lua` has the general settings (`EspiUtilsAccountDB.general`, booleans only; `General.Set` forces every value to a boolean) and `NewBuffReminderAPI`, shared by `Food.lua` and `ClassBuffs.lua`.
- `TimedReminders.lua` has three fixed reminders and a fixed 5 minute snooze (`SNOOZE_MINUTES`).
- `Materials.lua` holds the craft list and builds breakdowns through `MaterialsCore.ComputeList`. `MaterialsPanel.lua` draws them.
- `main` has no item tooltip hook. The `item-purpose` branch does, but it may never merge, so nothing here may depend on it.
- `Options.lua` (`BuildMain`) lists the pages as plain text.

**Decisions** (settled with the player on 2026-12-28)

| Choice | Decision | Rejected |
|---|---|---|
| Click to fix | On by default, with a switch. Casts the buff or eats the food | Off by default; buffs only |
| New rebuff classes | Normal buffs in both games | Poisons and imbues; retail group buffs only |
| Custom reminders | Up to 5, shared by all characters | Per character; editing the built-in three |
| Sound and snooze | About five built-in sounds, one for all alerts. One snooze length, 1 to 60 minutes, default 5 | Choices per reminder |
| Craft list tooltip | On by default, own checkbox, only on items the list needs | Tying it to Item Purpose |
| Shopping list | Copy as text only | Auctionator, TSM |
| QuestieDB | No dependency. Quest items in Bag Rules dropped | Parking it |
| Order | Don't wait for the planned bug fixes and refactors | Bugs first |
| Release | One release | Themed releases; one per item |

**Assumptions**

- `InsecureActionButtonTemplate` exists on both clients and casts out of combat. The Warcraft wiki documents this, but it has not been tried on Forever. Section 1 tests it.
- The spell IDs in section 4 come from memory and are not checked.
- The copied shopping list has one line per item with a shortage, as `12x Copper Bar`.
- Custom reminders count their interval account-wide, since they remind the person, not the character.
- If the `item-purpose` branch is merged later, it needs a new version number (it also says 1.23.0).

**Risks**

- *Click to fix breaks.* Guard: section 1 tests a throwaway button in both games before anything is built on it.
- *Wrong buffs nag players.* Guard: no spell goes into section 4 until it has been checked in game. Unchecked ones are left out.
- *The release never ships.* Guard: every section leaves `main` ready to release, with its docs and changelog done. If one stalls, ship the finished ones and leave it for later.

**Rules for every code section**

- Support both clients. A missing API makes the feature go quiet, never raise an error.
- Saved keys may be added, never renamed or repurposed. Validate them on load, as `ApplyDefaults` does.
- Update `docs/spec.md`, `README.md` and `CHANGELOG.md` in the same section. New Lua files go in `EspiUtils.toc`.
- Never commit, tag or push. The user does that.
- Verify with:

```bash
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/luacheck:v1.2.0 .
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec
```

## 1. Test a clickable button in both games

- **Who**: user. Claude must not attempt this: it happens inside the game.
- **Why**: section 3 depends on it, and it is the riskiest unknown.
- **Where**: chat on retail and on Forever, on a character with a self-buff and some food.
- **Proposed approach**: run these one at a time, out of combat, replacing the capitals.
  1. `/run local b=CreateFrame("Button","EspiT",UIParent,"InsecureActionButtonTemplate") b:SetSize(80,80) b:SetPoint("CENTER") b:SetNormalTexture(134400) b:RegisterForClicks("AnyUp","AnyDown")`
  2. `/run EspiT:SetAttribute("type1","spell") EspiT:SetAttribute("spell1","SPELL NAME") EspiT:SetAttribute("unit1","player")` and click the button. The spell should cast once.
  3. `/run EspiT:SetAttribute("type1","item") EspiT:SetAttribute("item1","item:ITEMID")` and click it. The food should be eaten.
  4. Enter combat and run `/run EspiT:Hide()`. The button should disappear with no "action blocked" message.
- **Door**: two-way.
- **Verify**: note the result of each step for each game.
- **Undo**: `/reload` removes the button.
- **Risks / open questions**: if steps 2 or 3 fail on one game, section 3 is switched off there. If step 4 fails, stop and redesign section 3. If both games fail, drop it.
- **Suggested scope**: this test only.

## [done] 2. Sound and snooze choices

- **Who**: Claude; user picks the sounds by ear.
- **Why**: both are fixed today. This also teaches the general settings to hold values other than booleans, which section 3 builds beside.
- **Where**: `General` in `Reminder.lua`, `Snooze` in `TimedReminders.lua`, `BuildMain` and `BuildTimed` in `Options.lua`, `OptionsKit.lua`.
- **Proposed approach**:
  - Add `soundChoice` (a short string, default `"raidwarning"`) and `snooze` (whole minutes, 1 to 60, default 5) to `EspiUtilsAccountDB.general`. Keep `sound` as the on/off switch.
  - Keep a small table of choice, label, `SOUNDKIT` name and fallback ID. Candidates: raid warning (today's sound), ready check, alarm clock, map ping, Battle.net toast. An unknown saved choice falls back to raid warning.
  - `General.Set` stays boolean-only. Add `General.SetSound` and `General.SetSnooze`, each returning false for a bad value.
  - Settings: a button that steps through the sounds and plays each one, next to "Test sound". A number box for the snooze on the Timed Reminders page.
  - Commands: `/espiutils sound [on | off | next | status]` and `/espiutils snooze [minutes]`, because the main page says everything is available from chat.
  - A snooze must work when it is longer than the reminder's own interval. `lastShown` then lies in the future; make sure login still handles that.
- **Door**: two-way in code. The two saved keys are additions that older versions ignore.
- **Verify**: specs for bad saved values, each sound choice, a snooze longer than the interval, and a reload during a snooze. In game, hear each sound on both clients.
- **Undo**: `git revert`; the leftover keys are harmless.
- **Risks / open questions**: a sound missing on one client is left off the list for that client.
- **Suggested scope**: in: the above. Out: custom sound files, per-reminder choices.

## [done] 3. Click to fix

- **Status**: code and specs done before section 1 was tested, by the player's choice. The in-game checks under Verify are still open; section 1 now tests the real feature.

- **Who**: Claude for the code; user for the in-game checks.
- **Depends on**: 1.
- **Why**: alerts say what is missing, but the player still has to find the spell or the food.
- **Where**: `Banner.lua` (`Render`, `Push`, `Update`), `NewBuffReminderAPI` in `Reminder.lua`, `Evaluate` in `Food.lua` and `ClassBuffs.lua`, `BuildMain` in `Options.lua`.
- **Proposed approach**:
  - An alert may carry `action`: `{ type = "spell", spell, unit }` or `{ type = "item", item = "item:<id>" }`.
  - `Banner.lua` gets one child button from `InsecureActionButtonTemplate` that covers the frame. It is shown only when the alert on screen has an action, `clickFix` is on, and the banner is not in move mode. Create it out of combat, under `pcall`; without the template, alerts work as they do today.
  - Register both `AnyUp` and `AnyDown`. The client's own setting then decides which one casts. Set attributes only out of combat.
  - `evaluate` returns the action as a fourth value. A changed action needs a new `Push`, as a changed icon does; a countdown tick must not push again. Pushing for an action change must not replay the sound.
  - Rebuff: cast on the unit named in the alert. Use the single-target spell when known. For "any one of these" buffs (mage armors), use the one last seen on the player, else the last known one in the list. For a Paladin's expiring blessing, recast the version that was seen.
  - Food: use the item `HasFoodItem` found. **After a click, disable the action for 12 seconds**, because Well Fed arrives only after about 10 seconds of eating and a second click would eat another.
  - The action must follow roster changes, so a click never buffs whoever took over that unit token.
  - Setting `clickFix` (boolean, default true) in `EspiUtilsAccountDB.general`, a checkbox on the main page and `/espiutils click [on | off]`. The tooltip says what a click will do. Previews have no action.
- **Door**: two-way. **Changes what players see**: these two alerts now catch mouse clicks where they used to pass through.
- **Verify**: specs for which action each state gives, the 12 second pause, move mode, the switch being off, and a missing template. In game on both clients: buff yourself and a party member, eat once with a double click, enter combat with the alert up, and confirm no "action blocked" message.
- **Undo**: turn the setting off, or `git revert`.
- **Risks / open questions**: a cast can still fail for normal reasons (range, mana, rage). The game shows its own message; do nothing extra. `docs/spec.md` says rebuff "never casts for the player"; change that to "only when the alert is clicked".
- **Suggested scope**: in: Well Fed and rebuff alerts, left-click. Out: keybinds, clicking in combat, choosing between foods.

## 4. Rebuff for more classes

- **Who**: Claude for the table and specs; user for the in-game spell checks.
- **Why**: only Priest, Mage, Druid, Warrior and Paladin have entries.
- **Where**: `CLASS_BUFFS` in `ClassBuffs.lua`, `BuildRebuff` in `Options.lua`, `spec/classbuffs_spec.lua`.
- **Proposed approach**:
  1. User: on a character of each class, run `/dump C_Spell.GetSpellName(ID)` for the spell. Cast it and check that the buff's name matches the spell's name, since the reminder matches by name.
  2. Claude: add only the ones that passed.

  | Class | Game | Candidate | IDs to check | Target |
  |---|---|---|---|---|
  | Shaman | Retail | Skyfury | 462854 | group |
  | Evoker | Retail | Blessing of the Bronze | 364342 (cast), 381748 (buff) | group |
  | Warlock | Forever | Demon Skin or Demon Armor (any one) | 687, 706 | self |
  | Hunter | Forever | Trueshot Aura | 19506 | self |

  An entry already does nothing when the player doesn't know its spells, so one table serves both games.
- **Door**: two-way. **Changes what players see**: these classes start getting reminders, since rebuff is on by default.
- **Verify**: a spec per entry. In game: the alert appears when the buff is missing, goes away once cast, and stays quiet where the game hides auras.
- **Undo**: remove the entry.
- **Risks / open questions**: leave out Lightning Shield (it runs out of charges constantly) and Hunter aspects (they are swapped on purpose), as both would nag. A class nobody can test is left out.
- **Suggested scope**: in: the table above. Out: new buffs for classes already covered, poisons, imbues.

## [done] 5. Custom timed reminders

- **Who**: Claude.
- **Depends on**: 2.
- **Why**: players want their own nudges, not only posture, water and stand up.
- **Where**: `TimedReminders.lua`, `BuildTimed` in `Options.lua`, `MODULES` and `COMMANDS` in `EspiUtils.lua`, `spec/timedreminders_spec.lua`.
- **Proposed approach**:
  - Save in `EspiUtilsAccountDB.customReminders`, a list of up to 5 `{ id, title, text, minutes, enabled, lastShown }`. `id` is a number from 1 to 5 that stays with the entry. Clean the list on load, as `SanitizeList` does for the craft list.
  - Title up to 30 characters, text up to 60, so both fit the banner. *(Built as: the banner widens from 300 to at most 480 px for long text, on every alert.)* Escape `|`, so typed text can't add colours or links.
  - Reuse the existing reminder object, so scheduling, staggering, snooze and AFK rules are shared. Banner key: `custom<id>`.
  - `InitModule` gives a module one saved table. Add a separate `MODULES` entry for the account table, started after `timed`, so a failure there leaves the built-in three working.
  - Settings: below the built-in three on the Timed Reminders page, five fixed rows with title, text, minutes, enabled, Preview and Clear. An empty title means an unused row. No page rebuild is needed.
  - Command: `/espiutils custom [list | add <minutes> <title> | del <n> | on <n> | off <n> | test <n>]`.
  - "Reset to defaults" on that page must not delete custom reminders. Say so beside the button.
- **Door**: the code is two-way. The saved format is **one-way** once released.
  - **Hits**: players who write custom reminders.
  - **Worst case**: a later format change loses their text.
  - **Way back**: a migration in a later version.
  - **Make it two-way?**: not needed. Older versions ignore the key.
- **Verify**: specs for the limit of 5, corrupt saves, staggering against the built-in three, deleting one that is on screen, and `|` in the text. In game: create one, switch character, and see it there.
- **Undo**: `git revert`; the saved list stays unused.
- **Risks / open questions**: none known.
- **Suggested scope**: in: the above. Out: times of day, custom icons, sharing reminders.

## [done] 6. Craft list line in item tooltips

- **Who**: Claude.
- **Why**: while looting or shopping, players can't see whether an item is needed for their craft list.
- **Where**: new `MaterialsTooltip.lua`, `Materials.lua`, `ComputeList` in `MaterialsCore.lua`, `BuildMaterials` in `Options.lua`, new `spec/materials_tooltip_spec.lua`.
- **Proposed approach**:
  - Hook `TooltipDataProcessor.AddTooltipPostCall` for `Enum.TooltipDataType.Item`. Skip forbidden tooltips and secret item IDs (`EspiUtils.IsSecret`). `git show item-purpose:ItemPurpose.lua` (`OnTooltip`) shows a working pattern; copy the idea, not a dependency.
  - Text: `Craft list: need 12, have 5`, or `Craft list: need 12, have all`. Show it for every quality rank of the item. `ComputeList` rows need to carry their other ranks for that.
  - Cache one item-to-row map. Build it on the first tooltip, and drop it when the craft list, the recipe index, the material settings or the bags change. An empty list costs one check.
  - With the professions window closed, `CurrentProfession` is nil and `Lookup` ignores `expandOthers = false`. The tooltip would then disagree with the panel. Decide the profession from the listed recipe's own index entry in that case, with a spec. *Changed in review on 2026-12-29, with the player's yes: the listed recipe's own profession is used whichever window is open. It is saved with the list entry when added.*
  - Setting `tooltip` (boolean, default true) in `EspiUtilsDB.materials`, a checkbox, and `/espiutils mats tooltip`.
- **Door**: two-way. **Changes what players see**: a new tooltip line, only while the craft list has entries.
- **Verify**: specs for ranks, caching, an empty list, the closed window and a client without the tooltip API. In game: hover items in bags, bank, auction house and chat links, and compare with the panel's numbers.
- **Undo**: turn the setting off, or `git revert`.
- **Risks / open questions**: check in game that recipe reagents can be read with the professions window closed after a fresh login. If not, show no line until the window has been opened once.
- **Suggested scope**: in: the above. Out: a line for the selected recipe when the list is empty.

## [done] 7. Copy the shopping list

- **Who**: Claude.
- **Why**: missing materials are visible in the panel but can't be taken anywhere.
- **Where**: `MaterialsPanel.lua`, `Materials.lua`, `Widgets.lua`, `spec/materials_panel_spec.lua`.
- **Proposed approach**:
  - A "Copy list" button on the panel opens a small window with a multi-line text box, already selected, and "Ctrl+C to copy".
  - One line per item with a shortage: `12x Copper Bar`, in the panel's order. Use the breakdown on screen, so it covers the craft list or the selected recipe. With nothing short, disable the button.
  - Build the text in a pure function in `MaterialsCore.lua`. Escape closes the window.
  - Command: `/espiutils mats copy`.
- **Door**: two-way.
- **Verify**: specs for the text, nothing short, and names not loaded yet. In game: paste the result outside the game.
- **Undo**: `git revert`.
- **Risks / open questions**: check the button fits the panel's 330 px width beside Add selected and Clear.
- **Suggested scope**: in: plain text. Out: any addon's import format.

## [done] 8. On/off overview on the main settings page

- **Who**: Claude.
- **Depends on**: 5 (it changes the same pages).
- **Why**: the main page lists page names as text, so players must open each page to see what is on.
- **Where**: `BuildMain` in `Options.lua`, `OptionsKit.lua`, `spec/options_spec.lua`.
- **Proposed approach**:
  - Replace the "Pages" text with one row per feature: checkbox, name, a few words on what it does, and an "Open" button that calls `EspiUtils.OpenOptions(key)`.
  - Use each module's existing getter and setter, so side effects such as events and queued posts still run. Timed Reminders gets one row for each of the built-in three. Mouseover Macros has no switch, so it gets a row with only "Open".
  - A module that is off (`EspiUtils.ready[key]` is false) shows a greyed row with `ModuleOffText(key)` as its tooltip.
  - Rows refresh through `RefreshOptions` after a change on any page or from chat.
- **Door**: two-way. **Changes what players see**: the main page layout.
- **Verify**: specs that each checkbox calls its module's setter, that a failed module is greyed, and that a chat command updates the open page. In game: check the layout on both clients.
- **Undo**: `git revert`.
- **Risks / open questions**: the page gets longer; confirm it still scrolls down to the support links.
- **Suggested scope**: in: the above. Out: redesigning the other pages.

## 9. Store page, final check and release

- **Status**: step 1 (version 1.23.0, Notes line, proofreading) is done. Steps 2 to 4 are left for the user.
- **Who**: user for screenshots, the store page and the release. Claude for the version number and proofreading. Claude must not commit, tag, push or upload.
- **Depends on**: whichever of 2 to 8 are finished. An unfinished one does not block this; leave it out.
- **Why**: `screenshots/` has only three pictures, all of reminders, so most features are invisible to someone browsing.
- **Where**: `screenshots/`, `README.md`, `EspiUtils.toc`, `CHANGELOG.md`, the CurseForge project page.
- **Proposed approach**:
  1. Claude: set version 1.23.0 in the TOC, update its Notes line, and read `CHANGELOG.md`, `README.md` and `docs/spec.md` against the code.
  2. User: play with the build in both games for a few days.
  3. User: take screenshots of a clickable alert, sorted bags with the Bag Rules page, the sorted quest tracker, the Raw Materials panel with a craft list, a craft list tooltip, and the new main settings page. Hide character and guild names.
  4. User: save them in `screenshots/`, upload them to CurseForge, then commit and tag `v1.23.0` the usual way.
- **Door**: the release is **one-way**.
  - **Hits**: everyone who updates.
  - **Worst case**: Lua errors, or an alert that never goes away. It would show up as Discord or GitHub reports.
  - **Way back**: publish a fixed version; players can also turn features off.
  - **Make it two-way?**: a few days of local play first. Releasing an alpha build is another option.
- **Verify**: lint and specs pass, the tag matches the TOC version (`release.yml` checks this), and the packaged zip has the new Lua files. Update from a real 1.22.0 save and confirm that settings and bag order are unchanged.
- **Undo**: publish 1.23.1.
- **Risks / open questions**: none known.
- **Suggested scope**: in: the above. Out: a trailer or a website.
