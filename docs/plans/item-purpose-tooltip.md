> Delete this file once every section below is done (or moved elsewhere) and reviewed. Mark finished sections [done]; don't remove them.

# Item purpose line in tooltips

## Context

Written 2026-12-27 for the EspiUtils repo (`/home/joshe/EspiUtils`, public, MIT). All paths are relative to it.

- **Goal**: a quick category on item tooltips that answers "what is this for?", so the player can decide to keep, sell or vendor it. Many quest items are tradable and look like junk or crafting materials.
- **Done when**: on WoW Forever, with QuestieDB installed, the three test items below show their quest and faction. Without QuestieDB the module still labels what the game itself knows, raises no errors, and never claims an item has no use.
- **Out of scope**: map pins, quest tracking, drop sources, recipe lists (Reagent Scout does those), vendor or sell advice, prices, a database of our own, and any change to WoW Flip Ledger.

**Today**

- The player tried Reagent Scout 1.8.4. It covers recipes and class spells only. On Troll Tribal Necklace it says "No use in any recipe or class spell Reagent Scout knows", which reads as junk although a quest wants the item.
- EspiUtils has no item tooltip hook yet. `BagRulesCore.lua` (`IsQuestItem`) already detects quest items by `Enum.ItemClass.Questitem` or `C_Container.GetContainerItemQuestInfo`. `Materials.lua` saves the recipes the character knows in `EspiUtilsDB.materials.recipes` (output item to `{ recipeID, yield, varies, profession, reagents }`).
- A working tooltip hook to copy the pattern from: `/home/joshe/wow-flip-ledger/addon/WowFlipLedger/Tooltip.lua` (`TooltipDataProcessor.AddTooltipPostCall` with `Enum.TooltipDataType.Item`).

**Test items**, from QuestieDB's `data/Forever` files on 2026-12-27:

| Item | ID | Item class | Quest |
|---|---|---|---|
| Gorilla Fang | 2799 | 12 (Quest) | 349 Stranglethorn Fever, level 45, no race limit |
| Troll Tribal Necklace | 9259 | 15 (Miscellaneous) | 2880 and 2881 (repeatable) Troll Necklace Bounty, level 45, Alliance races only |
| Soft Bushy Tail | 4582 | 15 (Miscellaneous) | 7901 Soft Bushy Tails, repeatable, Darkmoon Faire, no race limit |

The item class alone identifies only Gorilla Fang. The other two need quest data.

**Decisions**

- **EspiUtils, not WoW Flip Ledger.** The ledger is about prices and P/L, and its tooltip block is already long. EspiUtils already has quest item detection and a recipe index.
- **Read QuestieDB when it is installed; bundle nothing.** QuestieDB is a separate, data-only addon from Questie, with a documented API for other addons and Forever data (about 8 MB zipped). The player rejected Questie itself as too bulky. Bundling was rejected because QuestieDB's `LICENSE.md` says unclear parts count as "all rights reserved", its docs advise against bundling, and the CMaNGOS and VMaNGOS databases are GPL while this repo is MIT.
- **One short line by default**, not a list of quests.

**Settled with the player** (2026-12-27, when work started)

- QuestieDB is installed on Forever. The step 1 chat commands have not been run yet; the code was built first and copes with a missing or refused library.
- The module is off by default, with a checkbox and a command to turn it on. Nothing is built or hooked into quest data while it is off.
- Without QuestieDB: the game-known labels only. Turning the module on says once in chat, and the settings page says always, that quest names need the separate QuestieDB addon.
- A quest for the character's own faction but not their race shows `Quest: <name> (other races only)`.
- The short crafting label shows even with Reagent Scout installed.
- QuestieDB doesn't cover retail, so retail gets only the labels that need no quest data.

**Risks**

- *It becomes as cluttered as what it replaces.* Guard: one line, with extra quests only as "+N more".
- *A wrong or missing label causes a needed item to be vendored.* Guard: never print "no use" or "safe to sell". Quest data for Forever is known to be incomplete.
- *Slow login or tooltips.* Guard: build the lookup in small batches and measure it (step 2).

Verify every code step with:

```bash
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/luacheck:v1.2.0 .
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec
```

## 1. Check QuestieDB in game

- **Who**: user. Claude must not attempt this: it installs an addon in the live game folder.
- **Why**: the design depends on QuestieDB working on Forever without Questie, and on the player being happy to have it installed.
- **Where**: the Forever client.
- **Proposed approach**:
  1. Install only **QuestieDB** for Forever from CurseForge. Do not install Questie.
  2. Log in and check that it adds no map icons, tracker or windows.
  3. Run these one at a time and note what prints:
     - `/dump GetLibQuestieDB ~= nil`
     - `/run local L=GetLibQuestieDB(6,"EspiUtils") print(L and L.Quest.name(2880), L and L.Quest.requiredRaces(2880))`
     - `/run local L=GetLibQuestieDB(6,"EspiUtils") local o=L.Quest.objectives(2880) print(o[3] and o[3][1] and o[3][1][1])`
- **Door**: two-way.
- **Verify**: the commands print `true`; `Troll Necklace Bounty` and a non-zero number (4294967373 on 2026-12-27); then `9259`.
- **Undo**: remove the QuestieDB folder.
- **Risks / open questions**: if it doesn't load or the player doesn't want it, stop and ask. The fallback is to build steps 3 and 4 without quest data, which leaves the Necklace and the Tail unlabelled.
- **Suggested scope**: this check only.

## [done] 2. Item to quest lookup

- **Who**: Claude. **Depends on**: 1.
- **Why**: a tooltip needs "which quests want item X". QuestieDB's item records have a `relatedQuests` field, but it is empty in the raw data for all three test items. The quest records do have the link.
- **Where**: new `ItemPurposeCore.lua` (no frames, like `MaterialsCore.lua`), new `spec/itempurpose_spec.lua`, `EspiUtils.toc`, `.luacheckrc`.
- **Proposed approach**:
  - Add `## OptionalDeps: QuestieDB` to the TOC so it loads first. Get the library once with `GetLibQuestieDB(6, "EspiUtils")`. Don't use the deprecated `LibQuestieDB` global. A missing getter or a nil result means no quest data.
  - Go through `Quest.GetAllIds()` (a shared table, read-only). For each quest, add its ID under every item in `objectives(id)[3]` (rows whose first value is the item ID) and in `requiredSourceItems(id)`.
  - Do it in timed batches after login, out of combat. Keep only item ID to quest IDs; read names and levels when a tooltip needs them. Save nothing to disk.
  - Faction comes from `requiredRaces`: 0 means any. Look up masks in `Enum.raceMaskById` and test them with `math.floor(mask / bit) % 2`. Don't use 32-bit `bit` operations: Forever's Skyborne races use bits 32 and 33.
  - Numeric getters return 0, not nil, when empty.
- **Door**: two-way.
- **Verify**: specs with a fake library cover the three test items, a quest with no objectives, an item wanted by several quests, `requiredSourceItems`, Alliance-only, Horde-only and unrestricted masks including bits 32 and 33, and a missing or refused library. In game, measure with `debugprofilestop`: no batch over about 5 ms.
- **Undo**: `git revert`.
- **Risks / open questions**: `requiredRaces` can be 0 when only one faction can reach the quest giver. Say nothing about faction in that case.
- **Suggested scope**: in: the lookup and its specs. Out: anything visible.

## [done] 3. Choose the label

- **Who**: Claude. **Depends on**: 2.
- **Why**: one item can be several things. The rules should be testable without the game.
- **Where**: `ItemPurposeCore.lua`, `spec/itempurpose_spec.lua`.
- **Proposed approach**: a pure function that returns up to two labels, quest first, then crafting.
  - Quest, first match:
    1. In the character's log: `Quest: <name> (in your log)`.
    2. Usable by this character and not completed, or repeatable: `Quest: <name> (<level>)`, plus `repeatable`.
    3. Only the other faction: `Quest: <name> (Alliance only)` or `(Horde only)`.
    4. Same faction, other race: `Quest: <name> (other races only)`.
    5. All completed and not repeatable: `Quest: <name> (done)`.
    6. No known quest, but the game classes it as a quest item: `Quest item`.
  - More than one quest: show the best match and `+N more`.
  - Crafting: `Used in your <profession>` when a recipe in the Materials index uses it (other quality ranks included), else `Crafting material` when the game marks it as a crafting reagent.
  - Nothing known: no line at all.
  - Repeatable is the first bit of `specialFlags`. Completed is `C_QuestLog.IsQuestFlaggedCompleted`.
- **Door**: two-way.
- **Verify**: one spec per rule. A Horde character gets `Quest: Troll Necklace Bounty (Alliance only)` for 9259.
- **Undo**: `git revert`.
- **Risks / open questions**: confirm on Forever which `C_Item.GetItemInfo` return marks a crafting reagent. If it is missing, use the Trade Goods item class.
- **Suggested scope**: in: the rules. Out: class and profession limits on quests, reputation and rewards.

## [done] 4. Tooltip line, setting and command

- **Who**: Claude. **Depends on**: 3.
- **Why**: this is the part the player sees.
- **Where**: new `ItemPurpose.lua`, `EspiUtils.toc`, `EspiUtils.lua` (`MODULES`, `COMMANDS`), `Options.lua`, `Materials.lua` (a read-only way to ask which profession uses an item), specs.
- **Proposed approach**:
  - Hook item tooltips with `TooltipDataProcessor.AddTooltipPostCall`. Do nothing if the item ID is missing or a secret value (see how `Core.lua` checks).
  - Add the labels as one line, in a muted colour. Remember the result per item; clear it on quest log, quest turn-in and recipe index changes, and when the lookup finishes.
  - Setting `itemPurpose = { enabled = false }`, a settings page with one checkbox and a note saying whether QuestieDB was found, and `/espiutils purpose [on | off | status]`. Follow the existing module pattern, so a load error only turns this module off.
- **Door**: two-way. **Changes what players see**: a new tooltip line, off by default.
- **Verify**: lint and specs pass. In game on Forever, hover the three test items with QuestieDB on, then off; only Gorilla Fang is labelled when it is off. Check bags, bank, auction house and chat links, with Reagent Scout and WoW Flip Ledger enabled. On retail, check for Lua errors.
- **Undo**: turn the setting off, or `git revert`.
- **Risks / open questions**: line order among tooltip addons can't be controlled reliably; accept it.
- **Suggested scope**: in: the above. Out: bag icons or borders, and using the label in Bag Rules sorting.

## 5. Docs and release

- **Status** (2026-12-27): docs, changelog, TOC version 1.23.0 and `.pkgmeta` (slug `questiedb`) are done. Left: the in-game checks from sections 1, 2 and 4, then the release, both by the user.
- **Who**: Claude for the docs; user for the release. Claude must not commit, tag or publish.
- **Depends on**: 4, checked in game.
- **Why**: the spec is this repo's rulebook, and players need to know QuestieDB is optional.
- **Where**: `docs/spec.md` (file list, settings, commands, client support table, a feature section), `README.md`, `CHANGELOG.md`, the TOC notes and version, and `.pkgmeta`.
- **Proposed approach**: say plainly that quest names need the separate QuestieDB addon and that Questie is not required. List QuestieDB as an optional dependency in `.pkgmeta`; look up its exact CurseForge slug first. User: review, commit and release the usual way.
- **Door**: docs are two-way. The release is one-way.
  - **Hits**: everyone who updates EspiUtils.
  - **Worst case**: Lua errors or slow tooltips, seen as bug reports.
  - **Way back**: publish a fixed version.
  - **Make it two-way**: play with it locally for a few days first.
- **Verify**: lint and specs pass, the version matches in the TOC and changelog, and the packaged zip contains the new files and no QuestieDB data.
- **Risks / open questions**: none known.
- **Suggested scope**: this feature only.
