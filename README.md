# Espi Utils

Small quality-of-life tools for World of Warcraft (retail 12.x and WoW Forever). Open the settings with `/espiutils options` (Esc > Options > AddOns > Espi Utils), the minimap button, or use the commands below. `/espiutils` with no arguments lists them. The main settings page turns each feature on or off and has an **Open** button for its page.

This addon replaces the standalone EspiBagRules and MouseoverMacros addons. A module stays off while its old addon is enabled. To bring your old settings over, log in once with both the old addons and Espi Utils enabled, then disable the old addons and `/reload`: the settings are copied on that load. (WoW only loads an addon's saved settings while that addon is enabled, so disabling the old ones first leaves nothing to copy.) Bag Rules settings are only copied if you haven't changed that module's settings in Espi Utils yet.

## Features

### Food reminder

Shows a reminder when Well Fed is missing or about to expire. It stays quiet when you carry no such food you are high enough level to eat, while swimming, or on a flight path.

`/espiutils food [on | off | status | lead <seconds> | test]`

### Class rebuff reminder

Shows a reminder when a buff your class maintains is missing or about to expire: Priest Fortitude and Inner Fire, Mage Arcane Intellect and armors, Druid Mark of the Wild and Thorns, Warrior Battle Shout. Group buffs are checked on you and on group members who are nearby. For Paladins it only warns when a blessing you cast is running low. If the game refuses your buff because a stronger one is active (a Scroll of Intellect, for example), that buff isn't reported on that player for 10 minutes. Hidden in combat, while dead, and (by default) in rested areas.

`/espiutils rebuff [on | off | status | lead <seconds> | test]`

### Timed reminders

Posture, water and stand up reminders that show for a few seconds at an interval, once you are alive and out of combat. Click a shown reminder to dismiss it; right-click to dismiss it and delay the next one (by 5 minutes unless you change the snooze, 1 to 60, on the Timed Reminders page). They wait while you are AFK, and all reminders wait during cinematics.

`/espiutils <posture|water|standup> [on | off | status | interval <minutes> | test]`

`/espiutils snooze [minutes]` sets the snooze for all of these, custom reminders included; with no number it says what it is.

Add up to five reminders of your own at the bottom of the Timed Reminders page: a title (up to 30 characters), an optional text (up to 60) and an interval of 1 to 180 minutes. They follow the same rules as the three above. All your characters share them, and the interval counts across characters. A row without a title is saved but doesn't run. "Reset to defaults" leaves them alone.

`/espiutils custom [list | add <minutes> <title> | del <n> | on <n> | off <n> | test <n>]`

### Reminder options

On the main settings page: play a sound when a reminder appears, hide reminders while mounted, hide them in battlegrounds and arenas, and hide the posture, water, stand up and custom reminders in instances. These are off by default. Pick the sound with the Sound button next to "Test sound": raid warning (the default), ready check, alarm clock, map ping or Battle.net toast, leaving out any your client lacks. `/espiutils sound [on | off | next | status]` does the same from chat. Left-click a Well Fed or rebuff alert to eat the food or cast the buff; hover over it to see which. This is on by default, and `/espiutils click [on | off | status]` or the checkbox on the main settings page changes it. `/espiutils food test` and `/espiutils rebuff test` preview a reminder for a few seconds; `/espiutils version` prints the version.

### Moving and resizing reminders

All alerts (Boosh, posture, water, stand up, custom, Well Fed, rebuff) appear in one banner and queue in order. `/espiutils move` shows the banner: drag it to move it, scroll over it to resize it, and right-click it (or run `/espiutils move` again) to lock. The position and size are saved account-wide, so every character uses the same layout. `/espiutils move reset` puts it back.

### Minimap button

Click the minimap button to open the settings, on retail and WoW Forever (retail also has the addon compartment). Drag it around the edge of the minimap to move it. Hide it or reset its position on the main settings page, or with `/espiutils minimap [show | hide | reset]`; with no option it says whether the button is shown. Saved account-wide.

### Bag Rules

Bag Rules lets you drag item groups within and between **Top** and **Bottom**. Top starts in the first slot of your general bags and Bottom ends in the last slot. Both follow the list order, with empty slots between them. The order is shared across characters.

By default, Top contains Hearthstone (off by default), Camping, Tools, Equipment Sets, Use-Effect Gear, Heirlooms, Other, Tradeable Gear, and Quest Items. Bottom contains Conjured, Junk, and Bound Gear. Use a row's checkbox to turn its group on or off; with Quest Items off, quest items sort in Other. Preview shows counts in the saved order.

Tradeable Gear sorts by the level needed to equip it, lowest first. Equipment Sets sort set by set, then by equipment slot. Other gear groups sort by equipment slot.

Partial stacks are merged, also from your general bags into the reagent and profession bags. Those bags sort within themselves, and bags set to "Ignore this bag" are left alone. Shift-click Clean Up for Blizzard's sort.

The bank's Clean Up button sorts the open character or warband bank by the same groups and order. On retail each tab sorts within itself, so items stay in the tab you put them in, except partial stacks, which combine across tabs. On WoW Forever the bank's bags sort as one. Tabs set to be ignored by Clean Up are left alone. Shift-click runs Blizzard's sort.

While the bank is open, either Clean Up button also tops up partial stacks in the bank with partial stacks from your bags, including food and potions. Turn off "Combine stacks with the open bank" on the Bag Rules page to keep them apart.

`/espiutils bags [sort | bank | stop | preview | on | off | quest | hearth | camping | tools | sets | toys | heirloom | conjured | bound | junk | log | debug | probe]`

Each group can be switched off with its checkbox on the Bag Rules page or with its command (`hearth`, `camping`, `tools`, `sets`, `toys`, `heirloom`, `conjured`, `bound`, `junk`, `quest`).

`/bagrules` and `/brules` still work. The log keeps the last 200 lines in the saved variables, written on `/reload` or logout.

### Quest Tracker

Sorts the quest tracker by quest level (off by default; where quests scale, the scaled level that sets their colour), with the lowest level at the top or, with "Highest level at the top", the highest. Tick it on the Quest Tracker page or use `/espiutils quests [on | off | status | sort | order [low | high]]` (no argument toggles sorting; `order` with no argument flips the direction). It reorders your tracked quests, so turning it off leaves the current order in place.

Left-click **Sort** on the tracker header (or `/espiutils quests sort`) to track every quest in your log except dungeon and raid quests that aren't grey, sorted once in your chosen direction, even with automatic sorting off. Right-click **Sort** to track only the green and grey quests in your log, dungeon quests included. If none qualify, it tracks up to five of your lowest-level quests regardless of sort direction. This is the same action as "Only green quests" in the options or `/espiutils quests keepeasy`. If the tracker can't take every quest, both keep the lowest levels and say how many were left out.

Automatic sorting only reorders the quests you already track; it never adds or removes any. Sorting keeps the waypoint you're following, as long as its quest stays tracked.

### Raw Materials

Adds a panel beside the professions window that breaks the selected recipe down to raw materials for the number in the Create box: Need, Have and Short, plus the crafts in order (for example the bolts a Copper Modulator needs). "Use intermediates I already have" lets owned intermediates reduce the totals. All quality ranks of a reagent are counted together, and leftovers from one batch go toward the next. Recipes are indexed as you open each profession, so open Mining once for Copper Bar to expand to ore. Linked, guild and NPC profession windows are not indexed. `/espiutils mats [count]` prints the breakdown to chat; `on | off | status | panel | tooltip` control it.

To plan several crafts at once, click **Add selected** to put the selected recipe on the craft list at the Create box count (clicking it again adds that many more). Each entry has -, + and a count box (shift-click -/+ for 5) and x to remove it; **Clear** empties the list. While the list has entries, the panel shows one combined breakdown for everything on it, for example five Copper Modulators plus a Bronze Strut, with intermediates you own counted once. `/espiutils mats add [count]`, `list` and `clear` do the same from chat. The list is saved per character.

While the list has entries, the tooltip of each material on it shows a line such as "Craft list: need 12, have 5" (or "have all"), so you can check while looting or shopping. Turn it off on the Raw Materials page or with `/espiutils mats tooltip`.

**Copy list** opens a small window with what you're short of, one line per item (`12x Copper Bar`), already selected: press Ctrl+C to copy it, and Escape to close. It covers what the panel shows, the craft list or the selected recipe. `/espiutils mats copy` does the same from chat.

### Mouseover Macros

Keeps a character macro named `MO <spell>` for each spell in a per-class list:

```
#showtooltip Flash Heal
/cast [@mouseover,help,nodead][] Flash Heal
```

`/espiutils mouseover [add | harm | del | list | sync] <spells>`. `add` casts on a friendly mouseover, `harm` on a hostile one, both falling back to your target. Shift-click spells in the spellbook to insert them. The list is shared by all characters of the same class; macros are per character. Macro names are cut to 16 characters, so two spells that end up with the same name can't both be added. Changes made in combat, or while the game's macro window is open, reach your macros once that is over. `/momacro` still works.

Typed spell names are matched against your spellbook and near-misses are corrected. On the settings page, "Pick spells" lists your spellbook with Friendly and Hostile buttons; or type spells and press Enter (friendly) or use the Add buttons; each listed spell has an X to remove it and a button to switch it between friendly and hostile.

### Boosh

Everyone says "ding" when they level, a habit from the EverQuest days. Back in vanilla WoW, Espi joked that it's really more of a "boosh" noise, and it stuck.

When you level up, a "Boosh!" alert tells you that you booshed (hover over it for the story; click to dismiss). Optionally post `boosh (<level>)` to guild chat, group chat, or both. Group posts go to your party or raid, or to instance chat if you only have a matchmaking group. Both chat options are off by default. If combat locks chat, posts wait until combat ends. WoW Forever blocks addons from posting to guild chat while it is linked to Discord; you then get an alert to click that fills in the chat box, and Enter posts it. `story guild` fills in the chat box right away.

`/espiutils boosh [on | off | status | guild | party | test | story [say | party | guild]]` (`/espiutils bewsh` works too). `story` prints the story to you; add `say`, `party` or `guild` to post it there instead (`say` posts it as one message; party and guild get one sentence per message).

### Buff Thanks

Your character does `/thank` at a stranger or party member who gives you a new buff of 5 minutes or longer. Off by default: tick it on the Buff Thanks page or use `/espiutils thanks on`.

Each player is thanked at most once every 5 minutes. Strangers are only thanked while they are your target, mouseover or focus, or their nameplate shows, so the emote can't go to the wrong player. Raid members are never thanked. It stays quiet for buffs gained in combat or within 5 seconds of a loading screen, for refreshed buffs, when the game doesn't say who cast the buff, and while you are dead, AFK, stealthed or on a flight path. If another addon also thanks players for buffs, turn one of them off, or they are thanked twice.

`/espiutils thanks [on | off | status]` (`/espiutils thank` works too).

## Install

Copy the `EspiUtils` folder into `_retail_/Interface/AddOns/` (or the Forever equivalent).

## Development

Developers: see the [behavior spec](docs/spec.md) for rules, defaults, saved data and client support.

Lint and run the specs with a local [luacheck](https://github.com/lunarmodules/luacheck) and [busted](https://github.com/lunarmodules/busted):

```sh
luacheck .
busted spec
```

Or with Docker:

```sh
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/luacheck:v1.2.0 .
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec
```

To run both before each commit that touches Lua files or their config, enable the hook once per clone:

```sh
git config core.hooksPath .githooks
```

## Feedback and support

Request a feature or report a bug on [Discord](https://discord.gg/6QXzmaSjW) or through [GitHub Issues](https://github.com/joshespi/EspiUtils/issues).

## Donate

- [Venmo](https://venmo.com/u/Josh-Espinoza-18)
- [GitHub Sponsors](https://github.com/sponsors/joshespi)
- Bitcoin (BTC) address `bc1q3742790fs0xe93nlcj3e4ta5m0fenykkt5euqq`
