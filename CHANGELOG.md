# Changelog

## 1.26.0

- New, off by default: Buff Thanks does `/thank` at strangers and party members who give you a buff of 5 minutes or longer, at most once every 5 minutes per player. Turn it on from the main settings page or with `/espiutils thanks on`.

## 1.25.0

- Boosh: WoW Forever silently blocks addons from posting to guild chat while it is linked to Discord. When that happens on level up, a second alert offers to post it: click it, then press Enter. "Story to guild" opens the chat box with the story filled in.
- Bag Rules sorts the Gyromatic Micro-Adjustor, the engineering screwdriver, with the other tools.

## 1.24.0

- The rebuff reminder recognizes Battle Shout at every rank. Training rank 2 or higher replaces rank 1, the only one it looked for, so warriors stopped getting the alert.
- The rebuff reminder no longer raises an error when the game hides the details of a buff change, as it can in dungeons.
- A damaged entry in the saved Mouseover spell list no longer keeps Mouseover from starting or raises an error at login. Entries that are just a spell name are repaired as friendly spells, and only entries without a usable name are removed.
- Bag Rules, Quest Sort and the food, rebuff, posture, water and stand up reminders put a damaged on/off setting back to its default, and Bag Rules drops damaged lines from its log.
- Raw Materials: clicking x twice quickly on a craft list row no longer removes the next recipe too. The buttons and the count box always act on the recipe the row shows.
- On a game client without the functions a feature needs, its chat commands and settings page now say it is off on this client. Commands such as `/espiutils mats on` used to answer as if it worked. This covers the food and rebuff reminders, Quest Sort, Raw Materials and Mouseover Macros.
- The Well Fed reminder waits until a food's full tooltip has loaded before deciding that it can't give the buff, so food can't be missed right after login.
- The Well Fed reminder ignores food your character is too low level to eat.
- Mouseover Macros waits to change your macros while the game's macro window is open, and syncs when you close it. A change in between could make the window save over a different macro.
- Shift-clicking a spell in the spellbook puts its name in the text box on the Mouseover Macros page while you are typing there.
- Mouseover Macros recognizes a spell whose name holds commas (Storm, Earth, and Fire) also when it is typed along with other spells.
- With "Deposit reagents when the bank is open" on, Clean Up waits until every deposit has landed before it sorts.

## 1.23.1

- When the game refuses a rebuff with "A more powerful spell is already active" (a Scroll of Intellect over a low rank of Arcane Intellect, for example), the alert goes away and that buff isn't reported on that player for 10 minutes.

## 1.23.0

- The main settings page now shows every feature with its on/off checkbox, what it does and an **Open** button for its page. A feature that failed to start is greyed out; hover over it to see why.
- Click a Well Fed alert to eat the food it found, or a rebuff alert to cast the missing or expiring buff on the player it names. Hover over the alert to see what a click will do. After eating, clicks are ignored for 12 seconds so you don't eat twice. These two alerts now catch mouse clicks; turn off "Click an alert to fix it" on the main settings page, or use `/espiutils click off`, to click through them again.
- Choose the alert sound: raid warning (still the default), ready check, alarm clock, map ping or Battle.net toast. Click the Sound button on the main settings page to step through them, or use `/espiutils sound next`. `/espiutils sound on` and `off` turn the sound on and off.
- Choose how long a right-click snoozes the posture, water and stand up reminders, from 1 to 60 minutes (5 by default), on the Timed Reminders page or with `/espiutils snooze <minutes>`.
- Write up to five reminders of your own, with a title, text and interval, on the Timed Reminders page or with `/espiutils custom add <minutes> <title>`. All your characters share them, and they snooze and wait like the built-in ones.
- The alert banner widens for long text instead of cutting it off at the usual width.
- Raw Materials: item tooltips show what your craft list needs, for example "Craft list: need 12, have 5", on every quality rank of the item. Turn it off on the Raw Materials page or with `/espiutils mats tooltip`.
- Raw Materials: a **Copy list** button (or `/espiutils mats copy`) shows what you're short of as text, one line like `12x Copper Bar` per item, ready to copy with Ctrl+C.
- Raw Materials: with "Expand other professions' recipes" off, each recipe on the craft list now goes by its own profession. The totals used to change with the profession window that was open.

## 1.22.0

- The bank's Clean Up button uses the Bag Rules sort too, for the character and warband bank: same groups and order, with tradeable gear by required level. Each retail bank tab sorts within itself. Shift-click runs Blizzard's sort, and a new Bag Rules checkbox turns this off. `/espiutils bags bank` sorts the open bank.
- Clean Up combines partial stacks across your general, reagent and profession bags, and with the bank while it's open: partial stacks in your bags top up those in the bank. "Combine stacks with the open bank" turns the bank part off.

## 1.21.1

- Alerts no longer raise an error in instances where the game hides whether you are AFK. The posture, water and stand up reminders treat you as not AFK there.

## 1.21.0

- Removed Keep Bags Open, with its settings page, its blocked-action list and the `/espiutils keep`, `/keepbags` and `/kbo` commands. It didn't work reliably and seemed to cause trouble when buying stacks from vendors. Bags open and close as the game decides again.

## 1.20.0

- Sorting the quest tracker no longer clears the waypoint you're following, and leaves the quests already in order at the top alone.
- "Only green quests" uses the game's own rating, so quests 3 to 4 levels below you no longer count as green. It also resumes paused automatic sorting, as Sort already did.
- Sort and "Only green quests" say how many quests were left out when the tracker is full.
- Automatic quest sorting runs again after you level up.
- Quest sorting no longer supports Classic clients, which the addon doesn't load on; an unsupported client says so.
- The rebuff reminder notices within a few seconds when a group member goes out of range, dies or disconnects, and when they come back without the buff or with one about to expire.
- Raw Materials: leftovers from one batch of an intermediate count toward the next use, so totals no longer ask for extra crafts.
- Raw Materials: owned reagents of every quality rank are counted, added together.
- Raw Materials: linked, guild and NPC profession windows no longer add recipes to your known recipes.
- Raw Materials: turning it on with a profession open works right away, and opening professions for the first time in combat no longer leaves the panel asking for a recipe that's already selected.
- Raw Materials: a count still being typed is saved before a recipe is added or removed or the list is cleared, and the craft list redraws after a change even in combat.
- `/espiutils mouseover` accepts several shift-clicked spell links with no commas between them.
- Settings from the old EspiBagRules and KeepBagsOpen addons now copy over even if Espi Utils was first used without them, as long as you haven't changed that module's settings. Players whose module already saved its settings in an earlier version are not affected.
- Move mode no longer lets the alert on screen run out unseen, and long alert text stays inside the banner.

## 1.19.0

- Left-click Sort on the quest tracker (`/espiutils quests sort`) tracks grey dungeon and raid quests too. Other dungeon and raid quests are still left out.

## 1.18.0

- Bag sort orders Tradeable Gear (BoE and Warbound) by the level needed to equip it, lowest first, instead of by slot. Gear with the same level still sorts by slot.

## 1.17.4

- Bag sort puts an item whose data or tooltip loads late, such as conjured food, in the right group during the same sort.
- Bag sort sorts in items that arrive while it runs, including a stack that lands in a slot a merge just emptied.
- Depositing reagents skips bags set to "Ignore this bag".
- `/espiutils mouseover sync` keeps renamed copies of a listed spell's macro instead of deleting them.
- When a part of the addon fails to start, its commands and settings page say so instead of raising more errors.

## 1.17.3

- Bag sort and depositing reagents work on clients that have no reagent bag.
- `/espiutils mouseover` adds and removes a spell whose own name has commas, such as Storm, Earth, and Fire.
- Raw Materials lists each craft step after the steps that make its reagents, including when your bags covered the first use of a reagent. The panel no longer updates while the professions window is closed.
- Fixed a rare freeze when several timed reminders were due at the same moment.
- Reminder previews wait until a cinematic ends.
- An open settings page shows what a slash command just changed.
- The rebuff reminder ignores group members' buffs on classes that only buff themselves.

## 1.17.2

- Keep Bags Open no longer prints "the game blocked RunBinding()" (or shows the "disable this addon?" popup) when a keypress is passed on from a reopened bag after the stack-split box has closed. As before, the block is saved for `/espiutils keep blocked`.

## 1.17.1

- Bag sort no longer freezes the screen on a messy bag: it moves at most 12 items at a time instead of a whole pass at once. Large sorts take a little longer.
- Bag sort debug mode (`/espiutils bags debug`) logs how long each step takes and the time since the last one, so lag can be traced to the sort or to the bag redraws after it.

## 1.17.0

- The Well Fed reminder hides while swimming and returns when you leave the water if the buff is still missing or about to expire.
- The settings page lists GitHub Sponsors as a way to support the addon.
- Raw Materials has a craft list: **Add selected** puts the selected recipe on it at the Create box count (or adds that many more), and each entry has -, +, a count box and remove (shift-click -/+ for 5). The panel then sums every listed recipe into one Need/Have/Short breakdown, with intermediates you own used up only once. `/espiutils mats add [count] | list | clear` do the same from chat. The list is saved per character.

## 1.16.0

- New minimap button that opens the settings, so WoW Forever has a button to click too. Drag it around the minimap to move it. Hide it or reset its position on the main settings page or with `/espiutils minimap [show | hide | reset]`; the position and visibility are shared by all characters.

## 1.15.2

- On Classic, automatic sorting now places a tracked quest that sits under a collapsed quest log header, instead of leaving it where it was. Headers expand only when needed and collapse back afterwards.
- On Classic, quest log headers that share a name collapse back correctly after Sort or Only green quests.
- Sort and Only green quests no longer count a quest the game tracked on its own (such as a hidden quest) as one of yours when saying how many quests were tracked.
- The options page has a Venmo link for optional support, next to the Bitcoin address.
- Internal: the Raw Materials breakdown moved to its own file with no game API calls, so its specs run without stubs.

## 1.15.1

- Quest sort uses the scaled level that sets a quest's colour, where the client scales quests, so the order matches what the tracker shows.
- On Classic, Sort and Only green quests briefly expand collapsed quest log headers to see every quest, then collapse them again. A client with no quest tags tracks dungeon and raid quests too, and says so.

## 1.15.0

- Quest tracker Sort (left-click, Sort now, `/espiutils quests sort`) now fills the tracker with every quest in your log, sorted in your chosen direction, and leaves out dungeon and raid quests. Automatic sorting still only reorders what you track.
- Right-click Sort (`/espiutils quests keepeasy`, now "Only green quests" in the options) tracks every green and grey quest in your log, dungeon quests included, not only the ones already tracked. With none, it tracks the five lowest-level quests in your log.

## 1.14.2

- Raw Materials: intermediates you already have (bolts, powder) now show as their own rows when they're used from your bags, instead of disappearing from the list.

## 1.14.1

- Splitting a stack in bags that Keep Bags Open reopened no longer brings up the game's "disable this addon?" popup. The block is still saved for `/espiutils keep blocked`, but stays quiet. Any other block still shows the popup.

## 1.14.0

- Timed reminders (posture, water, stand up) that come due while alerts are blocked now wait in the banner and show one after another when it clears, instead of being re-scheduled 2 minutes apart. The next interval counts from when the reminder actually showed.
- `/espiutils <module> options` opens that module's settings page for every module (it used to work only for quests and keep), and so do the standalone commands (`/bagrules options`, `/kbo options`, `/momacro options`).
- Saved data now carries a schema version, and one-time upgrades run once at load. Food's settings move to their own table (`EspiUtilsDB.food`); going back to an older version resets them to the defaults.
- Settings pages are built the first time you open them, not at every login and /reload.
- Rebuff reminders in a raid read only the members whose tracked buffs changed, instead of every member on every aura change; the countdown reuses what was read.
- Bag sort keeps each slot's details between passes and re-reads only the slots it moved or that changed.
- Keep Bags Open reopens your bags as soon as the panel or hidden UI that blocked them closes, instead of polling every 2 seconds for as long as it stays up.
- The quest tracker's Sort button says so in chat when it can't find the tracker, instead of silently not appearing. Quest sort listens for quest events only while automatic sorting is on.
- Internal: shared `WhenFrame` for attaching to Blizzard frames (tracker Sort button, Clean Up hook); banner countdowns update the text in place; Rebuff caches spell icons; settings checkboxes take `enabledIf`; quest sort drops a re-entry guard that never fired. Shared `Debounce`, `AfterCombat` and `ApplyDefaults` validators; Food and Rebuff share one reminder skeleton; the banner redraws only what changed; slash commands come from one table that also generates the help; module APIs return results and the slash commands print them.

## 1.13.1

- Raw Materials panel sits clear of the profession tabs, its column headers line up with the numbers, and it no longer drops reagent slots the client types differently. `/espiutils mats debug` lists the selected recipe's reagent slots.

## 1.13.0

- New Raw Materials panel beside the professions window. It expands the selected recipe, for the number in the Create box, down to raw materials (Need, Have, Short) and lists the crafts in order. "Use intermediates I already have" lets owned bolts or powder reduce the totals. `/espiutils mats [count]` prints the same breakdown. Recipes are indexed as you open each profession.

## 1.12.2

- The Bag Rules group list (Top and Bottom groups) shows again. Since 1.10.0 it was squeezed to nothing under the buttons. It is now part of the page's own scrolling.

## 1.12.1

- Bag Rules "Sort now", "Preview" and `/espiutils bags sort | preview` open your combined bags if they're closed, instead of stopping with "open your bags first".
- "Untrack non-green quests" (tracker right-click, `/espiutils quests keepeasy`) keeps your five lowest-level tracked quests when none are green or grey, instead of untracking them all. It ranks them by the same scaled level that sets their colour.

## 1.12.0

- The quest tracker has a **Sort** button on its header. Left-click sorts once in your chosen direction, even with automatic sorting off. Right-click untracks yellow, orange and red quests. Both are also available as `/espiutils quests sort`, `/espiutils quests keepeasy`, and the Sort now and Untrack non-green quests buttons on the Quest Tracker page. A manual sort says whether it sorted or was already in order.
- Removing a spell from Mouseover Macros works in combat. Its macro is deleted once combat ends. Only macros in the exact format the addon writes are deleted, the same rule sync already uses, so a hand-edited `MO` macro is left alone.
- Internal: Banner owns the preview check (`Banner.Preview`) and the combat flag (`Banner.InCombat`). It works out visibility once per event and passes it to its listeners, and it ignores mount changes unless "Hide while mounted" is on. Dismissing an alert redraws on the next frame, like pushing one. A shared tooltip helper is used throughout.
- Internal: the food reminder skips its recheck after a bag update when its food is still there. Bag Rules finds swap sources in one pass instead of a search per slot, and trims its debug log in batches. The mouseover spell-name matcher skips fuzzy matching that can't succeed.

## 1.11.0

- Bag Rules has a Quest Items group of its own. Drag it anywhere in the group order or untick it to sort quest items in Other (`/espiutils bags quest` toggles it). It replaces "Sort quest items with junk": if you had that on, Quest Items starts right after Junk.
- The banner's Move and Reset buttons now live only on the main options page, and `/espiutils food move | reset` and `/espiutils rebuff move | reset` are gone. Use `/espiutils move [reset]`.
- If timed reminders, quest sort or Boosh fail to start, chat now says so, like the other features already did. A Bag Rules, Keep Bags Open or Mouseover Macros page that failed to start says so instead of blaming an old addon.
- `/espiutils bags hearth` replies like the other group toggles ("Hearthstone group: on"), and the bags help lists every group word on one line.
- The main options page lists the pages by their real titles.
- Internal: in a party or solo, the rebuff reminder listens only to your and your party's auras, and it stops listening while it is off or you're in combat. The food reminder also stops listening then, and after a loot it rechecks only the food it found. Both skip rescans on banner events that don't change whether they can show.
- Internal: shared helpers for saved sub-tables, typed defaults, secret aura checks and bag tooltip scans. Keep Bags Open and Quest Tracker own their defaults.

## 1.10.0

- Bewsh is now Boosh everywhere you see it: the alert, chat posts (`boosh (<level>)`), the options page and the help. `/espiutils boosh` is the command; `/espiutils bewsh` still works, and your settings carry over.
- Quest Tracker can sort with the highest level at the top: tick "Highest level at the top" or use `/espiutils quests order [low | high]`. `status` shows the direction.
- Thorns is only checked on you, so druids no longer get "Thorns missing" for every group member without it.
- Mouseover macro sync removes `MO` macros for spells taken off the list on another character of the same class. Only macros in the exact format the addon writes are removed. `/espiutils mouseover sync` and the Sync button say "macros up to date" when nothing changed.
- Fixed a bank reagent deposit that could start sorting before a second deposit landed.
- Fixed "Untrack non-green quests" reading the wrong difficulty on clients that track quests by log index.
- The food reminder and Keep Bags Open no longer depend on retail-only bag and item enums.
- A rebuff alert for a group member names them: "Arcane Intellect missing on Bob".
- `/espiutils bags sort` and the "Sort now" button print the result ("sorted: …" or "already sorted"). Clean Up stays quiet.
- Typing an out-of-range number on an options page prints the allowed range instead of just snapping back.
- Quest sort says when it pauses because the game keeps undoing the order, and `status` shows it.
- Timed reminder messages use short names ("Water reminders enabled." instead of "Drink water reminders enabled.").
- Every options page scrolls, so long spell lists and smaller options windows no longer cut anything off.
- Boosh's "On level up: post…" checkboxes are greyed out while Boosh is off.
- Keep Bags Open page has "Show blocked actions" and "Clear list" buttons. Its Defaults no longer prints to chat, and "Include reagent bag" is hidden on clients without a reagent bag.
- The spell picker closes with the Settings window, says why when it has nothing to list, and spell rows use the same "Friendly"/"Hostile" wording as the picker.
- A posture, water or stand up reminder that was on screen when combat started comes back for the rest of its time when combat ends, instead of being dropped.
- The test buttons for the food, rebuff, timed and Boosh alerts show even while mounted, AFK or in an instance with those alerts hidden (still not in combat or while dead).
- A Boosh alert that fires during a cinematic waits for it to end (up to a minute) instead of being skipped.
- "Reset position" prints the same "Banner position and size reset." from every button and command.
- Internal: the food and rebuff reminders stop scanning auras and bags while the banner can't show them (combat, mounted with "Hide while mounted", and so on), and catch up as soon as it can.
- Internal: the banner now decides on its own whether any alert may show, the food reminder moved into its own file, and the banner position has its own saved table (your current position is kept). The food check remembers which items give Well Fed instead of re-reading tooltips after every loot.
- Texts that said "posture and water" now include stand up. The quests help line lists `keepeasy` and `order`, and the README lists `test` for food and rebuff.

## 1.9.0

- Posture, water and stand up reminders no longer come due at the same moment: if two would fire together, the later one is moved to at least 2 minutes after the other. This also spaces out reminders that are overdue at login or that piled up during combat.
- Bewsh options page has "Story to say / party / guild" buttons that post the "Why bewsh?" story on demand. The level-up chat checkboxes are relabelled "On level up: ...".

## 1.7.0

- One alert banner: Bewsh, posture, water, stand up, Well Fed and rebuff alerts now appear in a single movable spot and queue one after another instead of stacking. Timed alerts go in order; Well Fed and rebuff stay up and give way to them. Left-click dismisses a timed alert, right-click on a posture, water or stand up alert also snoozes it. The Options page has a "Test banner" button. The banner position is new (per-alert positions are dropped); "Reset position" on any page resets the shared banner, and a page's Defaults no longer moves it.

## 1.6.0

- New "Bewsh" level-up notification: a tile says you bewshed instead of ding, with the story on hover. Optional `bewsh (<level>)` post to guild and/or party (off by default). Settings on the new Bewsh page or `/espiutils bewsh [on | off | status | guild | party | test | story]`.

## 1.5.0

- Bag Rules sections can be dragged into any order on the Bag Rules page. This replaces the "pin" option and the `/espiutils bags pin` command.
- The food reminder only counts food whose tooltip mentions Well Fed, so plain food and water no longer silence it. It stays quiet when you carry no Well Fed food.

## 1.4.0

- Quest Tracker page has an "Untrack non-green quests" button (`/espiutils quests keepeasy`) that keeps only green and grey tracked quests.
- New hourly "Stand up" timed reminder (`/espiutils standup`), with the same options as posture and water.
- Bag Rules can switch off each sorting rule: camping, tools, set gear, use-effect gear, heirlooms, conjured, bound split and junk (`/espiutils bags camping | tools | sets | toys | heirloom | conjured | bound | junk`).
- Keep Bags Open has an "Include reagent bag" option.
- Mouseover Macros has a "Pick spells" spellbook picker and corrects near-miss spell names.
- The food reminder stays quiet when you carry nothing to eat.

## 1.3.0

- Bag Rules has a new option, "Always sort Hearthstone first" (off by default; `/espiutils bags hearth`).

## 1.2.1

- New "All reminders" options on the main page: play a sound when a reminder appears (off by default), hide while mounted, hide in battlegrounds and arenas, and hide the posture and water reminders in instances. All off by default.
- Preview button on the Food Reminder and Class Rebuff pages, and `/espiutils food test` and `/espiutils rebuff test`.
- Reminders fade in instead of popping up.
- Click a shown posture or water reminder to dismiss it; right-click dismisses it and delays the next one by 5 minutes.
- Reminders wait during cinematics and movies, and posture and water reminders wait while you are AFK.
- The rebuff reminder shows the icon of the buff it is about.
- Food and rebuff reminders share their settings and command code.
- "Reset all" on the main page restores those options and every reminder position.
- `/espiutils version`. The help list now includes `bags quest`.
- Reminders sit below the world map and other full-screen panels.
- The settings main page has Discord and Bitcoin donation boxes you can copy from.

## 1.2.0

- The Mouseover Macros page lists each spell as a row with an X to remove it and a button to switch friendly/hostile. Enter in the box adds a spell as friendly.
- New Quest Tracker option: sorts the quest tracker by quest level, lowest first. Off by default; tick it on the Quest Tracker page or use `/espiutils quests`.

## 1.1.0

- New class rebuff reminder: warns when a class buff is missing or about to run out. Tracks Fortitude, Arcane Intellect and your armor, Mark of the Wild and Thorns, Battle Shout and Inner Fire. Paladins are warned when a blessing they cast is running low. Settings are on the new Class Rebuff page or under `/espiutils rebuff`.

## 1.0.2

- Bag Rules has a new option, "Sort quest items with junk" (off by default; `/espiutils bags quest`). Quest items go to the bottom of the bags after the grey items.

## 1.0.1

- The Well Fed reminder is now hidden in rested areas (cities and inns) by default, including for existing characters. Untick "Hide in rested areas" on the Food Reminder page to show it there again.

## 1.0.0

- All reminder tiles (Well Fed, posture, water) can be moved and resized with `/espiutils move` or the Move reminders button: drag to move, scroll to resize, right-click to lock. Positions and sizes are saved account-wide, so every character shares them. The first character to log in carries its Well Fed position over.

- A module that fails to start no longer stops the rest of Espi Utils from loading.
- Missing game APIs (spell data, tooltip info, item locations, class lookup) are now guarded instead of raising errors.
- Moving the Well Fed reminder is refused in combat; failures to register the settings panel are reported in chat.
- Posture and water reminders keep their timing across reloads and logouts.
- The Well Fed reminder can be locked with a right-click, and the Move button closes the Settings window so the reminder is visible.
- Invalid saved Well Fed settings fall back to defaults; checkbox labels are clickable.
- Buff changes are batched, so the Well Fed reminder updates once per burst instead of on every aura event.
- Bag Rules looks up each item's type and reagent flag once instead of on every sort pass.
- Each settings page has a "Reset to defaults" button, and the Settings window's Defaults button now works for the Food, Timed Reminders, Bag Rules and Keep Bags Open pages. Mouseover Macros keeps your spell list.
- Keep Bags Open backs off its retries while a panel blocks bags, and reuses its bag list.
- `/espiutils help` lists the `/espi` alias and `keep blocked clear`.
- Settings from the old standalone addons now copy over: log in once with them enabled, then disable them and /reload. A mouseover spell list that 0.3.0 failed to copy is recovered the same way, as long as no spells were added since.
- The Well Fed reminder no longer appears for a moment as combat starts.
- Moving the Well Fed reminder is refused while dead.
- Turning Keep Bags Open on reopens the saved bags right away instead of on the next bag update.
- `/espiutils keep config` opens the Keep Bags Open page, like `/kbo config`.
- Bag Rules no longer prints "sorting by slot order" on every sort with separate bags (it is in the debug output), and refuses to sort on clients without the ItemLocation API instead of erroring.
- Removing mouseover spells ignores blank entries.
- The water reminder's default interval is now 30 minutes (saved intervals are unchanged).
- Clean Up at the bank waits for the reagent deposits to land before sorting.
- Releases are linted with luacheck before packaging.

## 0.3.0

- Merged EspiBagRules, KeepBagsOpen and MouseoverMacros into Espi Utils as modules. Their commands live under `/espiutils bags`, `/espiutils keep` and `/espiutils mouseover`; the old short commands still work.
- New options screen with a page per feature (`/espiutils options`, or the addon compartment menu).
- Saved settings from the three old addons are copied over on first load.
- A module stays off, with a chat notice, while its old standalone addon is enabled.

The history below is from the merged addons.

## EspiBagRules 1.5.0

- New Tools section at the very top of the bags: profession tools, fishing poles, enchanting rods, Thieves' Tools and other tools sort first, even when poor quality.

## EspiBagRules 1.3.1

- Supports the WoW Forever client (interface 16001) alongside retail.
- Reagent and profession bags: items move into a bag only if its type accepts them. Each item is tried once per sort, which fixes a sort that repeated until it gave up after 60 passes.
- Probe command lists which game APIs the client is missing.
- Loads without errors on clients that lack `Enum.ItemBind` or `ItemLocation`.
- Debug now logs each move.

## EspiBagRules 1.2.x

- Reagents sort into the reagent container when there is space.
- Stop command cancels a sort; a sort announces itself when it starts.
- A sort that falls back to slot order says so in chat.
- Heirloom items get their own section.

## EspiBagRules 1.1.0

- Guild teleport cloaks sort right after set gear, as toy gear.

## EspiBagRules 1.0.0

- First release: custom Clean Up keeping set gear together, BoE gear in the middle, and conjured, junk and bound gear pinned to the last slots.

## KeepBagsOpen 1.0.1

- Bags are no longer reopened during combat; they come back when combat ends (addon-opened bags are tainted).
- When the game blocks an action and blames the addon, it prints and saves the blocked function.

## KeepBagsOpen 1.0.0

- Initial release: bags reopen when the game closes them; bags you close yourself stay closed.
