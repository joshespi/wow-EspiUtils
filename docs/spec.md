# Espi Utils behavior spec

Developer-facing spec of what the addon does today. The README stays the player-facing source of truth; this file is precise about rules, defaults, ranges and edge cases. Where README or CHANGELOG disagree with the code, the code wins and this file follows the code.

Layout: shared rules, saved data, client support, one section per module, out of scope.

Entry points:

- `/espiutils <word> ...` (alias `/espi`), dispatched from one command table in `EspiUtils.lua`. No or unknown word prints the help (one line per command).
- Every module's command handler takes `(action, value)`: the lowercased second word and the text after it, case kept. A module that repeats its bracketed usage text in its own messages exports it as `Usage` on its module table, and the help line reads it from there.
- `/espiutils <word> options` (or `config`) opens that module's settings page. `/espiutils options|config|settings` opens the main page.
- Standalone aliases: `/bagrules` `/brules` (bags), `/momacro` `/mouseovermacros` (mouseover).
- Settings window (`Options.lua`; page and control builders in `OptionsKit.lua`, the Bag Rules page in `OptionsBags.lua`, the Mouseover Macros page in `OptionsMouseover.lua`): a main page plus one subpage per module (custom reminders share the Timed Reminders page), built the first time a page is opened. Uses the `Settings` canvas API, else `InterfaceOptions_AddCategory`. A command refreshes the pages already built, so an open page shows what it changed; a page shown again refreshes too.
- Main page: one row per feature (Food, Rebuff, posture, water, stand up, custom reminders, Bag Rules, Quest Tracker, Raw Materials, Mouseover Macros, Boosh, Buff Thanks) with a checkbox, name, short description and "Open". The checkbox uses the module's own setter. Custom reminders and Mouseover Macros have no single switch, so no checkbox, and neither has Rebuff for a class without tracked buffs. A module that is off has a greyed, unclickable row with `ModuleOffText` as its tooltip; "Open" still works and its page says why. Below the rows: the reminder options, minimap button and links.
- Minimap button and (retail) addon compartment entry, both open the settings.

Module word aliases: `bags`/`bag`, `quests`/`quest`, `mats`/`materials`, `mouseover`/`mo`, `boosh`/`bewsh`, `thanks`/`thank`.

Files (TOC order): Util, Core, Widgets, Reminder, Banner, Food, TimedReminders, ClassBuffs, BagPlan, BagRulesCore, BagSort, BagRules, QuestSort, MaterialsCore, MaterialsPanel, MaterialsTooltip, Materials, Bewsh, Thanks, MouseoverMacros, OptionsKit, OptionsBags, OptionsMouseover, Options, MinimapButton, EspiUtils.

## Shared rules

### Failure isolation

Each module's init, the general settings, the banner's setup and each saved-data migration run under `xpcall`. A failed migration, and those after it, run again on the next load. A failing module prints "<Title> failed to start. See the error above." and the rest of the addon still loads. Its commands then print "<Title> is off: it failed to start. /reload, and report the error if it comes back." ("are off: they failed" for plural titles) and its settings page shows only that reason.

A module whose required client functions are missing is off too, but that is not an error: its init returns "unsupported" before it registers events, hooks or buttons, and nothing is printed at login. See Client support.

### Banner (`Banner.lua`)

All alerts (Boosh, posture, water, stand up, custom, Well Fed, rebuff) appear in one banner frame and share one queue.

- Queue is keyed. Pushing a key already queued or showing replaces it and restarts it.
- One alert on screen at a time. Redraws are debounced to the next frame; combat start hides the banner immediately.
- Two kinds of alert:
  - Timed: has a `duration`. Leaves on its own, or on click. Boosh (6 s), its blocked guild post offer (20 s) and posture/water/stand up/custom (8 s).
  - Persistent: no `duration`. Well Fed and rebuff. Stays until its producer dismisses it.
- Priority: timed alerts first (the one showing, then oldest first), then the persistent alert already showing, then the oldest persistent one. A persistent alert gives way to any timed alert that may show, and returns afterwards.
- Alerts only show when allowed (see Visibility). An alert that is not allowed waits in the queue.
- Wait limit: a timed alert that has never started and is not `hold` is dropped after 60 s of waiting (`MAX_WAIT`). The Boosh level-up alert is not `hold`, so it can be dropped. The Boosh guild post offer and posture, water, stand up and custom reminders are `hold`, so they wait as long as it takes.
- A timed alert interrupted mid-display (combat, move mode) pauses its timer and resumes with the time it had left. It does not re-fire `onShow`.
- Clicks (not in move mode): either click dismisses a timed alert. Left-click also runs its `onLeftClick` (the Boosh guild post offer), right-click its `onRightClick` (snooze for the timed reminders). A persistent alert with an `action` (Well Fed, rebuff) runs it on left-click while `clickFix` is on; other clicks on it do nothing. Without an action, with `clickFix` off, or if the client can't make the button, persistent alerts ignore the mouse. Clicking food pauses food clicks for 12 s (`EAT_PAUSE` in `Food.lua`); the alert still catches the mouse meanwhile. Previews have no action.
- Boosh has a tooltip with the story; its guild post offer has one saying why the extra step is needed.
- Frame strata MEDIUM (under the world map), clamped to the screen, 0.25 s fade-in. Size 300x54, widening to fit the title and text of a new alert, up to 480. Both stay on one line inside the frame; text too long even for that is cut off.

Note on terms: "timed" has two meanings in code. `alert.duration` makes an alert leave on its own (Boosh and the timed reminders). `alert.timed = true` additionally applies the AFK and instance rules (only posture, water, stand up and custom).

### Visibility

`Banner.CanShow()` is true only when all hold:

- Not in combat (tracked from `PLAYER_REGEN_DISABLED`, which fires before `InCombatLockdown()` is true).
- Not dead or a ghost.
- No cinematic or movie playing (`CINEMATIC_START`/`PLAY_MOVIE` until `CINEMATIC_STOP`/`STOP_MOVIE`/`PLAYER_ENTERING_WORLD`).
- Not mounted, when "Hide while mounted" is on.
- Not in a battleground or arena, when "Hide in battlegrounds and arenas" is on.

Alerts with `timed = true` (the posture, water, stand up and custom reminders) additionally need:

- Not AFK. In instances the client can hide AFK status as a secret value; that counts as not AFK.
- Not in an instance, when "Hide posture, water, stand up and custom reminders in instances" is on. Well Fed, rebuff and Boosh are not affected by this option.

Previews (`/espiutils ... test`, Preview buttons, `Banner.Test`) ignore the hide options but still wait for alive, out of combat and no cinematic (`false` returned, nothing queued, "Preview available while alive and out of combat." printed). AFK and instance rules are ignored by previews too.

Well Fed and rebuff add their own rules on top (see their sections), including "hide in rested areas".

### General settings (`EspiUtilsAccountDB.general`)

| Name | Default | Type | Effect |
|---|---|---|---|
| `sound` | false | boolean | Plays the `soundChoice` sound whenever a different alert comes on screen, including a persistent alert returning after a timed one. Countdown text ticks never replay it. |
| `hideMounted` | false | boolean | Hides all alerts while mounted. Mount events are ignored unless this is on. |
| `hidePvP` | false | boolean | Hides all alerts in battlegrounds and arenas. |
| `timedHideInstances` | false | boolean | Hides posture, water, stand up and custom reminders in instances. |
| `clickFix` | true | boolean | Left-clicking a Well Fed or rebuff alert eats the food or casts the buff. |
| `soundChoice` | `"raidwarning"` | string | Which sound plays (below). |
| `snooze` | 5 | whole number 1 to 60 | Minutes a right-click delays a timed reminder, custom ones included. |

Saved values of the wrong type, an unknown `soundChoice` and a `snooze` out of range fall back to the default.

| `soundChoice` | `SOUNDKIT` name | ID used when the name is missing |
|---|---|---|
| `raidwarning` | `RAID_WARNING` | 8959 |
| `readycheck` | `READY_CHECK` | 8960 |
| `alarmclock` | `ALARM_CLOCK_WARNING_3` | none |
| `map_ping` | `MAP_PING` | 3175 |
| `bnettoast` | `UI_BNET_TOAST` | none |

A sound with neither is left off the list on that client. A saved choice the client lacks plays raid warning and stays saved, since the account's settings are shared between clients.

Commands: `/espiutils sound [on | off | next | status]` (`next` picks the following sound and plays it, even with the sound off) and `/espiutils snooze [minutes]`. `/espiutils click [on | off | status]` sets `clickFix`; with no word it says what it is.

Settings page "Reset all" resets all of these, `snooze` included, and the banner position and size. The Timed Reminders page's reset also restores `snooze`. Settings page has a "Sound: <name>" button that steps through the sounds and plays each, "Test sound" and "Test banner" (three sample alerts, 3 s each, shown in order).

### Move mode

`/espiutils move` toggles move mode, `/espiutils move reset` restores the default. Anything else prints usage.

- Refused in combat and while dead.
- Unlocked: banner shows "Alerts / Drag to move. Scroll to resize." and takes the mouse. Drag moves, mouse wheel resizes, right-click or `/espiutils move` again locks. An alert on screen is hidden behind the move hint and its countdown pauses; after locking (including by combat or death) it resumes with the time left.
- Combat start or death locks it.
- Scale range 0.5 to 2, step 0.1 per wheel tick, stored rounded to 2 decimals.
- Position is the banner center's offset from the screen center in UIParent units (`x`, `y`). Default (no saved position): anchored `TOP` of UIParent, 0, -42, scale 1.
- Saved account-wide (`EspiUtilsAccountDB.banner`). Reset wipes the table.

### Reminder commands (Food, Rebuff, timed)

Shared handler. `on`/`off` set enabled and say so. The value word (`lead` or `interval`) sets the number. `test` previews. No word or `status` prints enabled state and detail. Anything else prints usage. A bad number prints the range message and changes nothing. All values must be whole numbers.

### Utilities other modules rely on

- `AfterCombat(key, fn)`: runs now out of combat, else once at `PLAYER_REGEN_ENABLED`; the same key queued twice keeps the later fn. Used by Quest sort, Mouseover sync and others.
- `WhenFrame`: attaches to a Blizzard frame now, or after its owner addon loads. If the frame never appears, runs the module's `missing` function once. Raw Materials gives none and stays silent: its commands work without the panel.
- `Debounce`: collapses bursts of events into one call.
- Aura "secret values": when the client hides aura data (`C_Secrets.ShouldAurasBeSecret`, `issecretvalue`), Food and Rebuff show nothing rather than guess, and Buff Thanks thanks nobody. AFK status is the exception for alerts (see Visibility); Buff Thanks takes a hidden one as AFK.

## Saved data

Stored format. Changes to key names, shapes or meaning of anything below are one-way doors: players keep their file across versions and downgrades. Add keys, never rename or repurpose them. New saved-data upgrades go on the end of the migration lists.

### Variables

TOC: `SavedVariables: EspiUtilsAccountDB, EspiBagRulesDB, MouseoverMacrosDB`; `SavedVariablesPerCharacter: EspiUtilsDB`. `EspiBagRulesDB` and `MouseoverMacrosDB` exist only so legacy settings can be read and copied (see Legacy migration). They are never written by the addon.

Each module's init gets only its own table from the two below. The module list in `EspiUtils.lua` names it (`store`, `table`), and a missing or non-table value becomes `{}` first. The settings window has none.

### `EspiUtilsDB` (per character)

| Key | Contents |
|---|---|
| `schema` | number of character migrations that have run |
| `food` | `{ enabled, hideResting, lead }` |
| `rebuff` | `{ enabled, hideResting, lead }` |
| `timedReminders.<posture\|water\|standup>` | `{ enabled, minutes, lastShown }` (`lastShown` is the server time in seconds the interval counts from: when the alert last appeared or the interval restarted, or, after a snooze, the time that makes the next one due when the snooze ends, which is in the future if the snooze is longer than the interval) |
| `questSort` | `{ enabled, order }` |
| `materials` | `{ enabled, showPanel, countBank, useIntermediates, expandOthers, tooltip, recipes, list }` |
| `keep`, and a `keep` entry in `migrated`, `legacyDefaults` and `legacyReplaced` | left over from the removed Keep Bags Open module; not read or written. Do not reuse the name `keep`. The old addon's own `KeepBagsOpenDB` is no longer listed in the TOC, so this addon's saved copy of it is gone after the next save |

### `EspiUtilsAccountDB` (account-wide)

| Key | Contents |
|---|---|
| `schema` | number of account migrations that have run |
| `general` | the general settings above |
| `banner` | `{ x, y, scale }` (all optional) |
| `customReminders` | list of up to 5 `{ id, title, text, minutes, enabled, lastShown }`, in `id` order (see Custom reminders). `lastShown` as in `timedReminders` |
| `minimap` | `{ hide, angle }` |
| `bewsh` | `{ enabled, guild, party }` (key keeps the code name; players see "Boosh") |
| `thanks` | `{ enabled }` (players see "Buff Thanks") |
| `bags` | Bag Rules settings, `order`, `log` (see Bag Rules) |
| `mouseover` | `{ spells = { <CLASS> = { { name, kind }, ... } } }` |
| `migrated` | `{ bags = true, mouseover = true }` |
| `legacyDefaults` | `{ bags = {...} }` the defaults as saved, without `log`, while still waiting for legacy data |
| `legacyReplaced` | `{ bags = {...} }` the untouched table a legacy copy replaced (backup, never read) |

### Schema migrations (`EspiUtils.lua`)

- Each saved table has a `schema` number counting how many migrations have run. Migrations run in order at load, once, before any module init, so inits can assume the current shape.
- Append only. Never reorder or remove. Each should be safe to run twice (a hand-edited `schema`).
- A save from a newer version (addon downgraded) keeps its higher `schema` and no migration runs.
- Character: 1 sets `food.hideResting` true for existing characters (it became default-on); 2 drops the pre-banner food tile position (`x`, `y`); 3 moves Food's top-level `enabled`, `hideResting`, `lead` into `food`.
- Account: 1 moves the 1.7 to 1.9 `tiles.banner` position to `banner` and drops `tiles`.
- Going back to a version older than 1.14.0 resets Food's settings to defaults (they moved to `EspiUtilsDB.food`).
- Bag Rules still reads its legacy shapes itself, because migrated legacy data arrives on a later load than the schema migrations (see below).

### Fallback to defaults (`Util.lua`)

- `ApplyDefaults(db, defaults, opts)` fills keys that are `nil`. It also resets any value whose type differs from the default's. Options: `overwrite` resets every key; `valid = { key = fn }` resets a key whose value fails `fn`.
- `SubTable(store, key)` returns `store[key]`, replacing a missing or non-table value with `{}`.
- Applied per module on load, so a corrupt or hand-edited value becomes the default instead of an error:

| Module | Rule |
|---|---|
| General, Boosh, Buff Thanks, Minimap, Materials, Food, Rebuff, Timed reminders, Quest sort, Bag Rules | wrong type becomes default |
| General | `soundChoice` must be a known sound; `snooze` a whole number 1 to 60 |
| Food | `lead` must be a whole number 0 to 300 |
| Rebuff | `lead` must be a whole number 0 to 600 |
| Timed reminders | `minutes` must be a whole number 1 to 180. A `lastShown` that isn't a number, or puts the next alert further off than both the interval and 60 minutes, starts the interval over |
| Custom reminders | the list is rebuilt: entries that aren't tables or have neither title nor text are dropped; `title` and `text` are cleaned and cut (a non-string becomes empty); `minutes` as above, else 30; `enabled` is true unless `false`; `lastShown` as above; an `id` that isn't 1 to 5, or is taken, becomes a free one; entries beyond 5 are dropped |
| Quest sort | `order` must be `"asc"` or `"desc"` |
| Banner | `x`/`y` must both be numbers; `scale` must be 0.5 to 2; else removed |
| Bag Rules | `order` is validated separately; an invalid order is rebuilt (see Bag Rules). `log` lines that aren't text are dropped |
| Mouseover | this class's list is cleaned in place, in order and past holes: a plain text entry becomes a `help` spell of that name, trimmed; a `kind` that is not `help` or `harm` becomes `help`; entries without a non-blank text `name` are dropped. Other classes' lists are left alone until that class logs in |
| Materials list | `list` is rebuilt, past holes too: entries need a numeric `recipeID`, `count` becomes a whole number 1 to 9999, one entry per recipe (counts of duplicates are summed, capped at 9999), `name` kept only if a string |

### Legacy migration (EspiBagRules, MouseoverMacros)

- A legacy-replacing module (bags, mouseover) stays off while its old addon is enabled. Its command prints "<Title> is off: disable the old <Addon> addon in the AddOns list and /reload." Its settings page shows only an Off note with that reason.
- Enabled check: `C_AddOns.DoesAddOnExist` and `GetAddOnEnableState(name, player) > 0`, else `IsAddOnLoaded`. Nothing is created or copied while the old addon is enabled.
- Copy: when the old addon is disabled, the module table has no real data (`bags`: empty, or still equal to `legacyDefaults[key]` ignoring `log`; `mouseover`: no non-empty class list) and the old saved variable (`EspiBagRulesDB`, `MouseoverMacrosDB`) holds real data (`mouseover`: a non-empty class list; `bags`: a non-empty table), it is deep-copied in and "<Title>: settings copied from <Addon>." is printed.
- `bags`: after each init without real data, the table is recorded in `legacyDefaults[key]`. A non-empty table without a record counts as changed. The table a copy replaces is kept in `legacyReplaced[key]`; there is no restore command.
- Retried on every load until the module has real data, then `migrated[key]` is set and the copy never runs again.
- WoW only loads an old addon's variables while that addon is enabled, so players must log in once with both enabled, then disable the old one and `/reload` (README says this).
- Storage after migration: bags in `EspiUtilsAccountDB.bags`, mouseover in `EspiUtilsAccountDB.mouseover`.

## Client support

Rule: every module targets both retail 12.x and WoW Forever. TOC Interface versions: 120105, 120100, 120007, 16001. A missing optional API must degrade gracefully: the feature goes quiet or narrower, never errors. The rest of the addon must keep working.

Without the functions Food, Rebuff, Quest sort, Raw Materials, Mouseover Macros or Buff Thanks require, that module is off: all its commands print "<Title> is off: this client lacks the game functions it needs." ("are off: ... they need." for plural titles), its settings page shows only that reason, and its row on the main page is greyed with it as the tooltip. Its saved on/off switch isn't touched, so it works as set on a client that has them. Bag Rules is exempt: it starts anyway, since `/espiutils bags probe` has to run there. A class without tracked buffs is not unsupported.

Per module, what happens when an API is missing:

| Module | Required, else the module is off | Optional, behavior when missing |
|---|---|---|
| Banner | none | `IsMounted`, `UnitIsAFK`: those checks are skipped. Visibility events registered under `pcall`, so absent events are skipped. `InsecureActionButtonTemplate` (missing: alerts can't be clicked); `C_CVar.GetCVarBool` or `GetCVarBool` (missing: clicks count on release); `IsModifierKeyDown` (missing: a modified click on food also starts the pause); `GetUnboundedStringWidth` (missing: the banner keeps its width) |
| Food | `C_Spell.GetSpellName`, `C_UnitAuras.GetAuraDataBySpellName` | `UnitOnTaxi`, `IsSwimming`: that quiet rule is skipped. Tooltip API (`C_TooltipInfo.GetBagItem`): any Consumable/Food & Drink item counts as Well Fed food. `C_Item.IsItemDataCachedByID`, or `C_Item.GetItemSpell` and `C_Spell.IsSpellDataCached`: that loading check is skipped, so a tooltip without Well Fed counts as final sooner. `C_Item.GetItemInfo`, `UnitLevel`: food of any level counts. Item enums fall back to raw IDs (0, 5). `PLAYER_CONTROL_*` events under `pcall`. `C_Item.GetItemNameByID`: the click tooltip says "your food" |
| Rebuff | same two APIs. A class without tracked buffs gets no reminder and `test` is blocked, but the module is on | `C_SpellBook.IsSpellKnown`, `IsPlayerSpell` or `IsSpellKnown` (any one); `UnitPowerMax` (missing or secret: `UnitPowerType` decides who uses mana); `UnitInRange` (missing or a secret result means the member counts as in range); `UNIT_AURA` payload (missing or secret means every event rescans); `C_Spell.GetSpellTexture` (default icon); `IsInRaid`/`IsInGroup`; `UnitGUID` (missing or secret: no click action for other members, and refused casts are ignored); `SPELL_FAILED_AURA_BOUNCED`, `UNIT_SPELLCAST_SENT`, `UI_ERROR_MESSAGE` (missing, or a secret target, spell or message: refused casts are ignored) |
| Timed reminders | `C_Timer` only | `UnitIsAFK` |
| Boosh | none | `C_ChatInfo.SendChatMessage` else `SendChatMessage`; `C_ChatInfo.InChatMessagingLockdown` (missing means chat is never locked); `LE_PARTY_CATEGORY_INSTANCE` (missing means no instance chat); `ChatFrameUtil.OpenChat` or `ChatFrame_OpenChat` (missing: a blocked guild post is printed as a `/g` line to type) |
| Buff Thanks | `C_UnitAuras`, `UnitGUID`, and `C_ChatInfo.PerformEmote` or `DoEmote` | `C_UnitAuras.GetAuraCasterGUID` (missing: only casters the aura names a unit for); `UnitIsDeadOrGhost`, `IsStealthed`, `UnitOnTaxi`, `UnitIsAFK`, `UnitCastingInfo`, `UnitChannelInfo`, `IsInRaid`: that check is skipped; `GetNumGroupMembers` (missing: nobody is thanked while you are in a raid) |
| Minimap button | none | shown on every client, no compartment needed. Addon compartment entry is retail only (TOC fields) |
| Bag Rules | none to start. Without `ItemLocation`, `sort`/`preview` say "this client has no ItemLocation API" | `BagItemAutoSortButton` (missing prints "Clean Up button not found, use /espiutils bags sort"); combined-bag APIs (fall back to slot order); `C_Bank` and `BankPanel` (missing, or without a function the bank sort needs: no bank sort, and bag sorts leave the bank alone); `C_Bank.ShouldUsePlayerBagsInBank` (missing means each tab sorts alone); `C_Item.CanBeRefunded` (missing means no refund check); `/espiutils bags probe` lists every API it uses that the client lacks |
| Quest sort | the full `C_QuestLog` set it calls (log, watches, tags, `GetQuestDifficultyLevel`) and `C_PlayerInfo.GetContentDifficultyQuestForPlayer` | scaled level nil for a quest (its plain level is used); quest events under `pcall`; tracker frame `ObjectiveTrackerFrame` (missing prints a note and the command still works); `Constants.QuestWatchConsts` (missing means no cap); `C_SuperTrack` (missing means no waypoint to keep) |
| Raw Materials | Dragonflight-era `C_TradeSkillUI` (`GetAllRecipeIDs`, `GetRecipeInfo`, `GetRecipeSchematic`, `GetBaseProfessionInfo`) | `ProfessionsFrame` (missing means no panel, and `mats [count]`, `mats add` and `mats copy` with an empty list ask for an open profession); `Enum.CraftingReagentType` (basic slots typed differently are still read); `IsTradeSkillLinked`, `IsTradeSkillGuild`, `IsTradeSkillGuildMember`, `IsNPCCrafting` (missing means the window counts as your own); `IsDataSourceChanging` (missing means never changing); `TooltipDataProcessor` and `Enum.TooltipDataType.Item` (missing means no tooltip line); bank events under `pcall` |
| Mouseover Macros | macro API: `GetNumMacros`, `GetMacroInfo`, `GetMacroBody`, `GetMacroIndexByName`, `CreateMacro`, `EditMacro`, `DeleteMacro` | `C_SpellBook` (missing means an empty spellbook: no name correction, no picker list; typed names are used as typed); `C_Spell.GetSpellName` (a spell link keeps the name it shows); `C_Spell.GetSpellInfo` (no "not in your spellbook" note); `ChatFrameUtil.InsertLink` else `ChatEdit_InsertLink` (missing means shift-clicked spells don't reach the settings page's text box); `MacroFrame` (missing until the macro window is first opened: a sync doesn't wait) |
| Settings window | none | `Settings` API else `InterfaceOptions_AddCategory` |

## Food reminder (`Food.lua`)

Purpose: warn when Well Fed is missing or about to expire, only if the bags hold food that gives it.

Settings (`EspiUtilsDB.food`):

| Name | Default | Range/type | Effect |
|---|---|---|---|
| `enabled` | true | boolean | master switch |
| `hideResting` | true | boolean | hide while in a rested area |
| `lead` | 60 | whole seconds 0 to 300 | warn this long before expiry; 0 means missing-buff reminders only, no countdown |

Commands: `/espiutils food [on | off | status | lead <seconds> | test]`. `lead` outside 0 to 300 or non-whole prints "Enter a whole number from 0 to 300. Use 0 for missing-buff reminders only." `status` prints "Expiry warning: N seconds." or "off".

Shows (persistent alert, title "Well Fed"):

- Buff missing: "Food buff missing", rechecked every second while due.
- Buff has `0 < remaining <= lead`: "Expires in m:ss", counting down in place (text edit, no re-push, no sound replay).
- An expired buff (remaining <= 0) counts as missing.
- Click: eats the food the bag scan found.
- Buff matched by localized name of spell 19705, so every Well Fed version counts.

Stays quiet when:

- The Banner cannot show (combat, dead, cinematic, mounted/PvP hide options).
- Disabled, or `hideResting` and the player is resting.
- On a flight path (`UnitOnTaxi`).
- Swimming (`IsSwimming`) and the reminder is due. Not due and swimming has no effect. It rechecks every second and returns once out of the water if still due.
- Auras are secret, or the buff has a secret expiration, or the Well Fed spell name has not loaded yet.
- No food in the bags that can give Well Fed (this covers both the countdown and the missing-buff reminder). Only items of class Consumable, subclass Food & Drink whose tooltip mentions the localized Well Fed name qualify; plain food and water do not. Food whose required level is above the player's does not count; levelling up checks again. An item whose tooltip or item info has not loaded, or that shows no Well Fed while the item or its spell is still loading, is skipped and rechecked after 1 second while the reminder is due, unless other food qualifies; "no food" is only cached once all of it has loaded. Per-item answers are cached for the session. A buff with no expiration time counts as active.
- The buff is active with more than `lead` seconds left.

Events: bag changes rescan only if the food last found moved or is gone. `UNIT_AURA` (player) is registered only while enabled and out of combat. Restriction changes hide, then re-evaluate next frame.

`test` shows a 5 s preview, then the real state takes over.

## Class rebuff reminder (`ClassBuffs.lua`)

Purpose: warn when a buff the class maintains is missing or about to expire.

Settings (`EspiUtilsDB.rebuff`):

| Name | Default | Range/type | Effect |
|---|---|---|---|
| `enabled` | true | boolean | master switch |
| `hideResting` | true | boolean | hide while in a rested area |
| `lead` | 120 | whole seconds 0 to 600 | warn this long before expiry; 0 means missing only |

Commands: `/espiutils rebuff [on | off | status | lead <seconds> | test]`. `status` adds "No buffs are tracked for this class." for other classes. `test` is blocked (with ", for classes with tracked buffs" note) for those classes.

Tracked buffs by class (a buff is tracked when the player knows any of its spells, and any caster's version of it then counts; names are matched by localized name, so every rank counts; knowing a higher rank of Battle Shout counts as knowing it, as each rank replaces the one before):

| Class | Buffs | Target |
|---|---|---|
| Priest | Power Word: Fortitude / Prayer of Fortitude; Inner Fire | group; self |
| Mage | Arcane Intellect / Arcane Brilliance (units with a mana pool only, whatever power bar they show); Frost Armor, Ice Armor, Mage Armor (any one) | group; self |
| Druid | Mark of the Wild / Gift of the Wild; Thorns | group; self |
| Warrior | Battle Shout | self |
| Paladin | Blessings of Might, Wisdom, Kings, Salvation, Sanctuary (and Greater versions) | group, "mine" |

Other classes track nothing; the module stays off for them.

Rules:

- "group": the player plus group members who are reachable: connected, alive, visible, and within `UnitInRange` when the client can say. Raid up to 40, party up to 4. Unreachable members are not scanned and their cache is dropped. In a group, a class with group buffs checks again every 3 seconds, as no event says when a member comes into or leaves reach. Out of combat, a member who leaves drops off the reminder and one who returns unbuffed is reported.
- A missing group or self buff reports "<Buff> missing" (plus " on <name>" for another member, omitted if the name is secret). The first missing buff found wins. Buffs silenced by a refused cast (below) are skipped.
- Otherwise the buff with the least time left within `lead` reports "<Buff> expires in m:ss" (with " on <name>" after the buff for another member), with the spell's icon.
- "mine" (Paladin): only auras the player cast are watched, and only an expiring one is reported. A blessing that is gone is never reported.
- Refused casts: when the game answers a tracked buff with "A more powerful spell is already active" (`SPELL_FAILED_AURA_BOUNCED`) within 2 seconds of the player sending it, that buff is not reported on that player, missing or expiring, for 10 minutes. Other buffs and players are unaffected, and a later successful cast does not end the silence early. It is kept per player GUID and not saved, so a reload clears it. Only the last spell sent counts. The player is the cast's named target (you, for a self buff sent without a target name); when the name fits no group member, or several from different realms, the refusal is ignored.
- An entry whose spells the player does not know has nothing to scan.
- Click: casts by spell name (highest known rank) on the unit in the alert. The single-target spell when known, else the group one; an expiring blessing is recast as the version seen; mage armor is the one last seen on the player, else the last known in the list. The click does nothing if the unit token now belongs to someone else.
- Buffs with no expiration never expire in this logic (treated as present).
- Hidden in combat, while dead and by the same banner rules as Well Fed; hidden in rested areas unless `hideResting` is off.
- Aura events are tracked per unit and only while enabled and out of combat (party/solo: player and party units; raid: the global event filtered to group members, only for classes that buff the group). A payload that cannot touch a tracked buff is ignored; one the client hides, in whole or in part, counts as touching one.

## Timed reminders (`TimedReminders.lua`)

Purpose: posture, water and stand up nudges on an interval.

| Reminder | Banner title | Text | Default interval |
|---|---|---|---|
| `posture` | Posture check | Sit tall and relax your shoulders. | 40 min |
| `water` | Drink water | Take a sip of water. | 25 min |
| `standup` | Stand up | Stand up and stretch your legs. | 60 min |

Settings (`EspiUtilsDB.timedReminders.<command>`): `enabled` true; `minutes` whole number 1 to 180; `lastShown` (server time, set by the addon).

Commands: `/espiutils <posture|water|standup> [on | off | status | interval <minutes> | test]`. Bad interval prints "Enter a whole number from 1 to 180 minutes." `status` prints "Interval: N min."

Behavior:

- Alert is timed (8 s), `timed` and `hold` (see Banner): waits for alive, out of combat, not AFK, no cinematic, and instance/PvP/mounted hide options. Does not expire while waiting.
- When the interval elapses the alert is pushed and the interval restarts as a fallback. When the alert actually appears on screen the interval restarts from then and `lastShown` is saved.
- On login, the interval resumes from `lastShown`: due time is `lastShown + minutes*60 - now`, minimum 0. Without a valid `lastShown` (see Fallback to defaults), or after enable or interval change, the interval starts over from now.
- Stagger: a due time is pushed back until no other reminder is due within 120 s, so reminders do not pile up.
- Left-click dismisses. Right-click dismisses and delays the next reminder to `general.snooze` minutes from now (staggering may add more), also across a reload, whether that is shorter or longer than the interval. Snooze only applies while enabled.
- Disabling a reminder dismisses its alert and cancels its interval. Enabling or changing the interval restarts it.
- `test` previews through the banner (ignores AFK and instance rules) and leaves the interval alone.
- Reset (settings page) restores `enabled` true and the default minutes for all three, and `snooze` to 5. Custom reminders are left alone; a note by the button says so.

### Custom reminders

Up to five reminders the player writes. Same reminder object as the three above, so the behavior above (stagger, snooze, AFK and instance rules) applies. Banner key `custom<id>`.

Its own module (`custom`), started after `timed`: either can fail without stopping the other, and the shared settings page shows an Off note for the one that is off.

Settings (`EspiUtilsAccountDB.customReminders`), account-wide, so the interval counts across characters:

- `id`: whole number 1 to 5, unique. The settings row and the `<n>` in commands. Stays with the entry; deleting one doesn't renumber the others.
- `title` up to 30 characters, `text` up to 60. Counted in UTF-8 characters. Control characters become a space, outer spaces are trimmed. Saved as typed; `|` is escaped only when shown (banner, chat, edit boxes).
- `minutes` 1 to 180, default 30. `enabled` default true. `lastShown` set by the addon.
- An entry with an empty `title` is a half-filled row: kept, with its text and minutes, but it never runs. Adding a title starts it; removing the title stops it and dismisses its alert. With no text either, the entry is dropped on the next load.

Commands: `/espiutils custom [list | add <minutes> <title> | del <n> | on <n> | off <n> | test <n>]`. No word lists. `add` uses the first unused row and cuts a long title; with none unused it says so. `on` and `test` need a title.

- Editing the title (not to or from empty) or text leaves the interval alone. Changing the minutes or enabling restarts it.
- Deleting dismisses the alert and cancels the interval.
- Settings page: five fixed rows (title, text, minutes, enabled, Preview, Clear) below the built-in reminders. A box saves when it loses the focus or a button in its row is clicked; Escape restores it.

## Boosh level-up alert (`Bewsh.lua`)

Purpose: on `PLAYER_LEVEL_UP`, show a "Boosh!" alert and optionally post `boosh (<level>)` to chat. Code name Bewsh; players see "Boosh". Identifiers, banner keys `bewsh` and `bewshguild` and the saved table name keep the old name.

Settings (`EspiUtilsAccountDB.bewsh`, account-wide):

| Name | Default | Type | Effect |
|---|---|---|---|
| `enabled` | true | boolean | show the alert and post |
| `guild` | false | boolean | post to guild chat (needs a guild) |
| `party` | false | boolean | post to party or raid, or instance chat |

Commands: `/espiutils boosh [on | off | status | guild | party | test | story [say | party | guild]]` (alias `bewsh`). `guild` and `party` toggle. No word or `status` prints the state.

Behavior:

- Alert: title "Boosh!", text "You booshed! Level N." (6 s, normal visibility rules; dropped if blocked for over 60 s).
- Group channel: home party/raid (`RAID` if in a raid, else `PARTY`), else `INSTANCE_CHAT` if in an instance-category group, else none.
- Chat lockdown (`InChatMessagingLockdown`): posts are queued and sent at `PLAYER_REGEN_ENABLED`. On flush, channels no longer open are skipped. If chat is still locked, deferred posts are dropped with a message.
- A failed send prints "couldn't post to <channel>."
- Blocked guild post (WoW Forever with guild chat linked to Discord): the send raises no error, only `ADDON_ACTION_BLOCKED` naming EspiUtils. Within 2 s of a level-up guild send, it pushes the alert `bewshguild` (20 s, waits as long as it takes to show); a left click opens the chat box with `/g boosh (<level>)`, and the player's Enter sends it. After several level-ups only the newest is offered. For `story guild` the chat box opens on the next frame with the whole story as one message.
- Turning it off clears pending posts and dismisses both alerts. Turning `guild` off dismisses the guild post offer. Reset restores defaults and does the same.
- `test` previews the alert for the current level; blocked in combat or dead.
- `story` prints the story; `story say` sends it as one message; `story party|guild` sends one sentence per message (a sentence must end with `.`, `!` or `?`). Prints a reason when no group, no guild, or chat is locked.

## Buff Thanks (`Thanks.lua`)

Purpose: `/thank` at a stranger or party member who gives you a long buff.

Settings (`EspiUtilsAccountDB.thanks`, account-wide):

| Name | Default | Type | Effect |
|---|---|---|---|
| `enabled` | false | boolean | listen for buffs and thank their casters |

Commands: `/espiutils thanks [on | off | status]` (alias `thank`). No word or `status` prints the state.

Behavior:

- `UNIT_AURA` for the player and `PLAYER_REGEN_DISABLED` are registered only while it is on. `PLAYER_ENTERING_WORLD` always is, so the quiet time also holds when it is turned on right after a loading screen. Turning it off or resetting drops everyone waiting.
- Counts: helpful auras in `addedAuras` with a duration of 300 s or more. Ignored: full updates, refreshes (`updatedAuraInstanceIDs`), anything in combat or while aura data is hidden, an aura with a hidden field it needs, and the first 5 s after `PLAYER_ENTERING_WORLD`, which also drops everyone waiting. Turned on later than that, it starts at once.
- Caster: the GUID of `sourceUnit`, else `GetAuraCasterGUID`. Only `Player-` GUIDs other than your own. In a raid, a raid member is skipped, and so is everyone when a member's GUID is missing or hidden.
- Queue: one entry per player, at most 5, in order. Each waits a random 1 to 2 s, with at least 3 s between emotes. A player thanked in the last 300 s is skipped; the time starts when the emote is sent and is kept in memory only.
- Entering combat drops everyone waiting. Before sending: in combat, with aura data hidden, dead, AFK, stealthed or on a flight path (a hidden answer counts as yes), everyone waiting is dropped. While you are casting or channeling it tries again every second, and drops the entry after 10 s.
- Target: a unit whose GUID is still that player's: the aura's own, then target, mouseover, focus, party, nameplates. With none, nothing is sent. It never emotes at a name or without a target, because the game could then pick your current target.
- A failed emote prints nothing and doesn't count as a thank-you.

## Bag Rules (`BagRules.lua`, `BagPlan.lua`, `BagRulesCore.lua`, `BagSort.lua`)

Purpose: custom bag sort behind the Clean Up button, with orderable groups.

Only `BagRules.lua` reads the saved settings; the other files get what they need passed in.

- `BagPlan.lua`: groups, group order, the sort comparison and the planners for merges, fills and swaps. No game API.
- `BagRulesCore.lua`: scans the bags, reads items and equipment sets, and picks each item's group.
- `BagSort.lua`: the move engine. Sends the planned moves step by step, and reports the result.
- `BagRules.lua`: settings, log, which slots to sort and in what order (bags and bank), preview, probe, bank deposit, the buttons and commands.

Settings (`EspiUtilsAccountDB.bags`):

| Name | Default | Effect |
|---|---|---|
| `enabled` | true | the Clean Up button uses this sort (off: Blizzard's) |
| `bank` | true | the bank's Clean Up button uses this sort (off: Blizzard's) |
| `mergeBank` | true | partial stacks in the bags top up partial stacks in the open bank, in both the bag and the bank sort |
| `depositReagents` | false | the bags' Clean Up with the bank open first deposits crafting reagents (not from bags set to "Ignore this bag"), then sorts once none of the deposited slots is locked, after 2 seconds at the latest |
| `hearthFirst` | false | group the standard Hearthstone separately (key name kept for saved settings) |
| `camping` | true | camping items get their own group |
| `tools` | true | profession and rogue tools get their own group |
| `setGear` | true | equipment-set gear grouped together |
| `toyGear` | true | use-effect gear sorts like a toy |
| `heirloom` | true | heirlooms own group |
| `conjured` | true | conjured items own group |
| `splitBound` | true | bound gear separate from tradeable gear |
| `junk` | true | grey items own group |
| `questItems` | true | quest items own group; off sorts them in Other |
| `debug` | false | per-pass detail in chat and the log, plus per-step timing (see Engine) |
| `order` | see below | `{ top = {ids}, bottom = {ids} }` |
| `log` | `{}` | run history |

Groups and IDs (saved orders store these numbers; new groups take the next number): 1 Hearthstone, 2 Camping, 3 Tools, 4 Equipment Sets, 5 Use-Effect Gear, 6 Heirlooms, 7 Other, 8 Tradeable Gear, 9 Conjured, 10 Junk, 11 Bound Gear, 12 Quest Items. Other and Tradeable Gear have no on/off switch.

Default order: Bottom = Conjured, Junk, Bound Gear (9, 10, 11); Top = the rest in ID order. Top starts in the first slot of the general bags, Bottom ends in the last, empty slots between.

Order validation at load: valid only if both sides are tables without holes or stray keys, every entry is a known, unique group number. Groups missing from a valid order (added in a later version) are appended to Top. An invalid order is replaced by the default (unpinned layout only if the old `pinBound` was `false`). Obsolete `pinBound` and `questToJunk` are removed; `questToJunk` placed Quest Items right after Junk when it was on, Junk was on, and the order was invalid or Quest Items was new.

Commands: `/espiutils bags [sort | bank | stop | preview | on | off | quest | hearth | camping | tools | sets | toys | heirloom | conjured | bound | junk | log | debug | probe | help]`.

- `bank` sorts the open bank, else says "open your bank first"; while a sort waits for a deposit it says "already sorting". `sort` sorts now; `stop` cancels, also while the sort waits for a reagent deposit; `preview` prints counts per group in order, moves nothing. `sort` and `preview` open combined bags if closed, and refuse when that is needed in combat. Clean Up clicks while a sort waits for a deposit do nothing.
- `on`/`off` set `enabled`. Group words toggle that group's setting and say so. `debug` toggles. `log` prints the last 15 lines. `probe` lists missing client APIs. `help`/unknown word prints state plus help.
- Shift-click on either Clean Up button always runs Blizzard's sort; the tooltip says so while its setting is on. A plain click on the bank's skips Blizzard's confirmation.

Sort rules:

- Refused in combat, with an item on the cursor, with no ItemLocation API, with no bags to sort, or while already sorting. Combat starting mid-sort stops it.
- General bags sort as one region in display order. The reagent bag and profession bags sort within themselves. Bags set to "Ignore this bag" are left alone.
- Within a group, items sort by equipment slot, type, quality (best first), item level (highest first), then name. Equipment Sets go set by set first. Tradeable Gear goes by required level first (lowest first, no requirement counts as 0), read from the item link, as copies of one item can differ. That covers Warbound gear, and bound gear when Bound Gear is off.
- Bank: sorts the bank type on screen (character or warband). Each tab sorts within itself; where the bank holds bags (`C_Bank.ShouldUsePlayerBagsInBank`, WoW Forever) the plain ones sort as one region and profession bags alone. Tabs with the `DisableAutoSort` flag are left alone.
- Closing the bank stops a bank sort. A bag sort goes on without the bank.
- Partial stacks are merged inside each region first, then across regions: general bags into reagent/profession bags, in a bank sort also later bank tabs into earlier ones and the bank's plain bags into its profession bags, and with `mergeBank` on, any bag into the open bank. Stacks from different regions that the game swaps instead of merging are swapped back. Only existing partial stacks are topped up; full stacks stay. Items that are refundable, or that the bank type doesn't allow, stay out of the bank. Items in general bags move into free slots of reagent/profession bags they fit, except Camping items and bags.
- An item whose data or tooltip has not loaded is sorted by what is known, and read again on every later step of that sort. It never keeps a sort running.
- Items that arrive, leave or change while a sort runs are sorted in, including one that lands in a slot the sort just emptied.
- Engine: one step per 0.05 s; waits up to 3 s for item locks. A step issues at most 12 moves (merges, fills and swaps together); a pass that needs more carries on in the next step. At most 60 passes and 600 steps (lock waits not counted).
- Debug timing: every tick is timed, including ticks spent waiting for item locks. A tick that issues moves, or that starts more than 100 ms after the previous tick ended, logs its moves, its own time in ms and the ms since the previous tick (frames drawn in between, so bag redraws show there). Lock-wait ticks are labelled "waiting for locks after step N". The result line, and the "sort stopped" line when a sort gives up or errors, adds the slowest step and the longest gap.
- Log lines persist in the account DB: kept to the last 200, trimmed in batches once past 250. Written to disk on `/reload` or logout.

## Quest Tracker sorting (`QuestSort.lua`)

Purpose: order the quest tracker by quest level. Uses the scaled level that sets the quest's colour where the client scales quests, else the quest's level.

Settings (`EspiUtilsDB.questSort`):

| Name | Default | Range/type | Effect |
|---|---|---|---|
| `enabled` | false | boolean | automatic sorting |
| `order` | `"asc"` | `"asc"` or `"desc"` | `asc` lowest level at the top, `desc` highest |

Commands: `/espiutils quests [on | off | status | sort | keepeasy | order [low | high]]`. No argument toggles sorting. `order` alone flips direction; `low` is `asc`, `high` is `desc`. Changing order while off says sorting is off.

Behavior:

- Automatic sort: only while enabled; runs after `QUEST_ACCEPTED`, `QUEST_WATCH_LIST_CHANGED`, `PLAYER_ENTERING_WORLD` and `PLAYER_LEVEL_UP` (sorted 1 s later, so scaled levels have updated); events registered only while enabled. Debounced. It reorders the quests already tracked and never adds or removes any. Quests already in order at the top stay; the rest are untracked and re-added, as the client can only add to the end. Turning sorting off leaves the current order.
- Ties sort by title, then quest ID.
- Automatic sort waits for the end of combat. `sort` and `keepeasy` and the buttons print "can't change the tracker in combat." and do nothing.
- Waypoint: if a reorder moves the super-tracked quest, its waypoint is put back on the next frame, or after combat. Not if the quest is no longer tracked or the player has followed something else since.
- Loop guard: after 3 consecutive passes that changed the order, sorting pauses ("the game keeps changing the tracker order back") until sorting is toggled, the order changes, `sort` or `keepeasy` runs, or a quest event finds the tracker already in order. If the watches don't come out in the sorted order right after a pass, the old order is put back and sorting pauses at once.
- `sort` (left-click Sort): tracks every quest in the log except dungeon and raid quests (tags Dungeon, Heroic, Raid, Raid10, Raid25) that aren't grey, sorted once in the chosen direction, even with auto sort off. Grey is the game's own rating for that quest (`Enum.RelativeContentDifficulty.Trivial`); a quest with no rating isn't grey.
- `keepeasy` (right-click Sort, "Only green quests"): tracks only quests the game rates Easy (green) or Trivial (grey), dungeon quests included; a quest with no rating is neither. With none, tracks the 5 lowest-level quests in the log regardless of order direction.
- The tracker cap (`Constants.QuestWatchConsts.MAX_QUEST_WATCHES`) is respected after subtracting watches the module never touches (hidden, task and bounty quests, and ones not in the log). Past the cap the highest levels are dropped and the message ends "Highest levels left out: N." (`keepeasy`'s own limit of five isn't counted). Quests the game refuses to track are skipped and counted in the message. "no room in the tracker" when other watches fill it.
- "already tracking those quests." when nothing would change.
- Sort button: 44x20 on the tracker header, tooltip describes both clicks. Attached when the tracker frame exists (out of combat); else prints a note and the commands still work.

## Raw Materials (`Materials.lua`, `MaterialsCore.lua`, `MaterialsPanel.lua`, `MaterialsTooltip.lua`)

`MaterialsPanel.lua`: the Raw Materials panel on the professions window: draws what `Materials.lua`'s model gives it. `MaterialsTooltip.lua`: the craft list line in item tooltips.

Purpose: panel beside the professions window breaking the selected recipe, or the craft list, down to raw materials.

Settings (`EspiUtilsDB.materials`):

| Name | Default | Effect |
|---|---|---|
| `enabled` | true | module on; off hides panel and toggle button, unregisters events |
| `showPanel` | true | panel shown (toggle button "Mats <" / "Mats >") |
| `countBank` | true | owned counts include bank and reagent bank |
| `useIntermediates` | true | owned intermediates reduce raw totals, and still appear as their own rows |
| `expandOthers` | true | expand reagents crafted by other professions once indexed |
| `tooltip` | true | craft list line in item tooltips |
| `recipes` | `{}` | recipe index: output item ID to `{ recipeID, yield, varies, profession, reagents }`; each reagent is `{ id, qty, otherRanks }`, `otherRanks` (optional) being the item IDs of its other quality ranks |
| `list` | `{}` | craft list: `{ { recipeID, count, name, profession }, ... }`; `profession` (optional) is the one that was open when the recipe was added |

Recipe index:

- Built while a profession window is open (`TRADE_SKILL_SHOW`/`LIST_UPDATE`, 0.5 s debounce), learned recipes only, saved per character, so other professions resolve after being opened once. Each recipe is read once per session; unlearned or not fully loaded ones are tried again on the next list update. Also built when the module is turned on with the window open. Linked, guild and NPC windows are skipped, and nothing is read while the window is switching professions.
- Basic reagent slots only; modifying and finishing slots are skipped. Slots with no required quantity are skipped.
- Yield is `max(1, quantityMin)`; `varies` when max differs from min (a note says "Some yields vary; the minimum is assumed."; for the selected or a listed recipe itself, only when the minimum is above 1). Two recipes for one output keep the higher yield.

Breakdown (`MaterialsCore`, pure, no WoW API):

- Expands reagents depth-first to a maximum depth of 6, never into itself (cycle guard) and never back into the entry's own recipe output.
- Owned counts add all quality ranks of a reagent together; the row shows the first rank's item.
- Crafts needed = `ceil(need / yield)` per intermediate, after leftovers of earlier crafts in the same breakdown are used. Leftovers get no row. Craft steps are ordered so each comes after the steps that make its reagents.
- With `useIntermediates`, a shared pool of owned intermediates is taken first and used once across the whole list.
- `expandOthers` off skips recipes from another profession than the listed recipe's own, whichever window is open. That is the profession saved with the entry, else the indexed one. Only a recipe with neither uses the open window's; with none open it expands everything.
- Outputs: raw rows `{ id, need, have, short, name }` sorted by shortage descending then name; the other quality ranks by item ID (`ranks`); craft steps; entries. Entries whose reagents cannot be read are left out; nil if none can be read.
- Panel lines: "Craft N x item" for each intermediate step, then the listed recipes last. N counts crafts; " (makes M)" follows when a craft makes more than one.

Craft list:

- **Add selected** (or `mats add [count]`) adds the selected recipe at the Create box count (or the given count), or adds that many to an existing entry. Counts are whole numbers 1 to 9999 (fractions round down, larger values and sums cap at 9999); a `mats add` count that isn't a number falls back to the Create box. The recipe name is saved when added.
- Each entry: -, + and a count box (shift-click -/+ steps 5) and x remove. **Clear** empties.
- While the list has entries the panel shows one combined breakdown for everything on it and ignores the Create box.
- With an empty list, the panel follows the Create box count (polled every 0.25 s) and the selected recipe.

Tooltip line:

- `Craft list: need N, have M`, or `have all` when nothing is short, on every quality rank of each material row. Only while the module and `tooltip` are on and the list has entries. Forbidden tooltips and secret item IDs are skipped.
- An item with its own row uses that row, even if it is also another row's rank.
- Numbers are remembered until the list, settings, recipe index, bags or bank change. Recipes that can't be fully read are tried again after 5 s.

Shopping list:

- **Copy list** (or `mats copy`) opens a window with one `Nx item` line per row that is short, N being the shortage, in the panel's order, selected for Ctrl+C. Escape closes it. The button is disabled with nothing short.
- It covers the craft list, or the selected recipe while the list is empty. `mats copy` needs no profession window for the craft list; for the selected recipe it needs one open. It prints a message instead of opening when nothing is short or no reagents are found.
- An open window follows the breakdown, including item names that load late (shown as `item:<id>` until then). Text is replaced and reselected only when it changes; with nothing left short it says "Nothing is short."

Commands: `/espiutils mats [count | add [count] | list | copy | clear | on | off | status | panel | tooltip]`. `count` or no argument prints the selected recipe's breakdown (needs an open profession window and a selected recipe; count defaults to the Create box, minimum 1). `status` prints on/off, panel state, known recipe count, craft list length. `panel` toggles the panel. `tooltip` toggles the tooltip line. An undocumented `debug` prints the selected recipe's reagent slots.

Panel refreshes are debounced and skipped in combat (refreshed at combat end), except after a change to the craft list, which always redraws. Each row's buttons and count box act on the recipe the row shows, and do nothing once that recipe is off the list. A count being typed is saved before a recipe is added, before - or + changes a count, before the list is cleared, and when its row is about to show another recipe or none; it always goes to the recipe it was typed for. Panel attaches to `ProfessionsFrame` out of combat, waiting for the addon to load if needed. It picks up the recipe already selected.

## Mouseover Macros (`MouseoverMacros.lua`)

Purpose: keep a character macro `MO <spell>` for each spell in a per-class list.

Data: `EspiUtilsAccountDB.mouseover.spells[<CLASS>] = { { name, kind }, ... }`, kind `help` or `harm`. Shared by every character of a class; macros are per character.

Macro body (exact; also the test for "ours"):

```
#showtooltip <spell>
/cast [@mouseover,help,nodead][] <spell>
```

`harm` uses `[@mouseover,harm,nodead][]`. Falls back to the target.

Commands: `/espiutils mouseover [add | harm | del | list | sync] <spells>`. Spells are comma separated, except that a full spell name holding commas (in the list or spellbook) is kept whole, also among other names; shift-clicked spell links are accepted, with or without commas between them. `del` also accepts `remove`. No word prints help.

- `add` friendly, `harm` hostile; adding an existing spell switches its kind. Names match the list case-insensitively.
- Name matching against the spellbook (castable, non-passive, non-offspec): exact, then unique prefix, then unique substring, then edit distance up to `min(2, floor(len/4))` with a unique best. Corrections are printed. Ambiguous matches use the text as typed with a note. A spell not in the spellbook is saved anyway with a note. A name already in the list is used as it is, without matching.
- Macro names are `MO ` plus the spell, cut at 16 bytes (not inside a multi-byte character). A spell whose truncated name equals another entry's is refused ("macro name same as ... after truncation").
- Sync (after changes, at `PLAYER_LOGIN`, `sync`): creates, updates and deletes. In combat it waits until combat ends. While the game's macro window is open it waits until that closes, since the window saves by macro number and a sync shifts the numbers. Deletes only macros named `MO ...` whose body matches the exact generated format and whose spell is no longer in the list (hand-made macros that start with "MO ", and renamed copies of a listed spell's macro, are left alone). Skips with a note when an account macro already has the name or character macro slots (18) are full. Updates a generated macro whose body differs. A character macro with the name but not the generated format is the player's own: it is skipped with a note ("your own macro is named ...").
- Reports "macros synced: N created, N updated, N removed"; `sync` also says "macros up to date".
- Settings page: "Pick spells" lists the spellbook with Friendly and Hostile buttons, a text entry (Enter adds friendly; a spell shift-clicked in the spellbook is added to the text while the box has the focus), X to remove, and a button to switch kind.

## Minimap button (`MinimapButton.lua`)

Settings (`EspiUtilsAccountDB.minimap`):

| Name | Default | Type | Effect |
|---|---|---|---|
| `hide` | false | boolean | hide the button |
| `angle` | 225 | degrees | position around the minimap edge, counter-clockwise from the right (225: bottom left) |

Commands: `/espiutils minimap [show | hide | reset]`. No option reports "Minimap button: shown/hidden." `reset` restores the angle. Anything else prints usage.

Behavior: left or right click opens settings. Drag around the edge to move. Tooltip: "Click to open the settings." and "Drag to move." No libraries. Shown on every client.

## Out of scope

What the addon deliberately does not do, as far as the code, README and CHANGELOG make evident:

- No reminder in combat, while dead, or during cinematics (previews also wait for these).
- Food does not remind on a flight path or when the bags hold no food that gives Well Fed. It does not track other consumables.
- Rebuff does not track classes without an entry in its table, and it reports nothing for a gone Paladin blessing. It casts only when the alert is clicked. It can't tell that a stronger buff is active until the game refuses a cast, and a refused group-wide cast (Arcane Brilliance) silences only its named target.
- Rebuff and Food show nothing when the client hides aura data.
- Bag Rules does not sort in combat, does not touch bags marked "Ignore this bag" or bank tabs left out of Clean Up, and never overrides Shift-click Clean Up. It does not delete or sell anything.
- Quest sort does not add or remove tracked quests when automatic (only `sort` and `keepeasy` change what is tracked), and does not change tracker order in combat.
- Raw Materials does not craft anything, and does not know recipes of a profession you have not opened on this character.
- Mouseover Macros does not touch macros it did not write, and does not manage account macros.
- Boosh posts on its own only to guild and group, only the text `boosh (<level>)`, and only when those options are on. Both chat options are off by default.
- Buff Thanks only does `/thank`: no whispers, chat messages or other emotes. It does not thank raid members, refreshed buffs or buffs gained in combat, and does not catch up after combat.
- No libraries are used (the minimap button is hand-built).
- No per-character banner position: layout is account-wide.
- The README's list of old standalone addons is the only migration source; nothing else is imported.
