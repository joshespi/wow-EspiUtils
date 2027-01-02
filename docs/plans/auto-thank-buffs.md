> Delete this file once every section below is done (or moved elsewhere) and reviewed. Mark finished sections [done]; don't remove them.

# Auto-thank players who buff you

## Context

Written 2027-01-01 for the EspiUtils repo (public). Paths are relative to its root.

- **Why**: when a passing player gives you a long buff, thanking them is polite but easy to miss. The addon can do it for you.
- **Goal**: a new, off-by-default feature called "Buff Thanks". When a stranger or party member gives you a new buff of 5 minutes or longer, your character does `/thank` at them.
- **Done when**: with the feature on, a long buff from a stranger and from a party member each gets one `/thank` at the right person, in both retail and WoW Forever. Nothing happens at login, after loading screens, in combat, or when the caster is unknown. Lint and specs pass on Lua 5.4 and 5.1.
- **Out of scope**: whispers, `/say`, other emotes, custom text, thanking raid members, thanking after combat, thanking for refreshed buffs, per-player ignore lists, settings other than on/off.

**Today**

- Nothing in the addon thanks anyone. Version is 1.25.0. The TOC covers retail (120105, 120100, 120007) and WoW Forever (16001).
- `Bewsh.lua` is the pattern for a small module: defaults, `Initialize…(store)`, an API table, a slash handler with `Usage`.
- Reuse `EspiUtils.IsSecret` and `EspiUtils.AurasSecret` (`Core.lua`), `EspiUtils.ApplyDefaults` and `EspiUtils.OnOff` (`Util.lua`), and `EspiUtils.Printer` and `EspiUtils.RegisterEvents`. `PayloadHidden` in `ClassBuffs.lua` (local) shows how to check a `UNIT_AURA` payload safely.
- Other addons already do this. Thanks for the Buff (MIT, github.com/Gogo1951/Thanks-for-the-Buff) uses the same approach on WoW Forever, and lists retail as still in testing. Use it to learn the API behavior; do not copy its code.

**What the game allows** (from warcraft.wiki.gg and that addon's source)

- Aura data is hidden in combat, boss encounters, M+ and PvP matches. The combat log is not available to addons.
- Caster: `aura.sourceUnit` when the caster has a unit token. Otherwise `C_UnitAuras.GetAuraCasterGUID("player", auraInstanceID)`, then `UnitNameFromGUID(guid)`, which that addon reads as `name, realm`. Any of these can be nil or secret.
- Emote: `C_ChatInfo.PerformEmote("THANK", target)`. `DoEmote` is the deprecated older form. `target` can be a unit token or a short name without realm. **Without a target, the emote goes to your current target.**

**Decisions** (settled with the user on 2027-01-01)

| Choice | Decision | Rejected |
|---|---|---|
| How | `/thank` emote | Whisper (spammy to strangers); a choice of both (more settings) |
| Who | Strangers and party members | Strangers only; everyone including raids |
| Which buffs | Duration of 300 seconds or more | Over 1 minute; a fixed spell list |
| Default | Off | On |
| Repeat wait | 5 minutes per player, fixed | 1 minute; once per session |
| Combat | Buffs gained in combat are skipped | Catching up after combat |
| Refreshes | Only new buffs count | Refreshes too |

**Assumptions** (not confirmed with the user)

- The setting is account-wide, like Boosh, because it is off by default and about manners rather than class.
- Players see "Buff Thanks". The code, saved key and command use `thanks`.
- In a raid, raid members are never thanked, including your own subgroup. Strangers outside the raid still are.
- No thanks while you are AFK, dead, stealthed or on a flight path.
- Replacing a buff with another version of it (Fortitude with Prayer of Fortitude) can count as new.
- No deadline.

**Risks**

- *The game won't name casters.* Guard: sections 1 and 2 test this in game before anything is built, and say when to stop.
- *Emotes look spammy.* Guard: off by default, a 1 to 2 second delay, at least 3 seconds between emotes, 5 minutes per player, and a quiet period after login and loading screens.
- *It thanks the wrong person.* Guard: never call the emote without a confirmed target, prefer a unit token over a name, and check the unit's GUID again just before the emote.

**Rules for every code section**

- Support retail and WoW Forever. A missing API makes the feature go quiet, never raise an error. Check `EspiUtils.IsSecret` before comparing or testing any aura, unit or name value.
- Claude must not commit, tag, push or upload. The user does that.
- Verify with these two commands. They don't depend on each other, so run them at the same time:

```bash
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/luacheck:v1.2.0 .
docker run --rm -v "$PWD:/data:ro" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec
```

- For Lua 5.1, run the commands of the 5.1 job in `.github/workflows/lint.yml` in an `ubuntu:24.04` container.

## [done] 1. Write a throwaway probe addon

- **Status**: written and linted on 2027-01-01, in `~/EspiThanksProbe`.
- **Who**: Claude.
- **Why**: the caster lookup and the targeted emote are documented only partly. They decide whether the feature is worth building.
- **Where**: a new folder `EspiThanksProbe` outside this repo (ask the user where; the default is `~/EspiThanksProbe`), holding one `.toc` with this addon's Interface line and one `.lua`. Never add it to the repo.
- **Proposed approach**:
  - On `UNIT_AURA` for the player, print one line per added helpful aura: name, duration, `sourceUnit`, the GUID from `GetAuraCasterGUID`, the name and realm from `UnitNameFromGUID`, and "secret" or "nil" where that is the answer. Print separately when the update is a full one.
  - `/tprobe unit` emotes THANK at `target`. `/tprobe name <name>` emotes at that short name. Each prints what the call returned. Also print `ADDON_ACTION_BLOCKED` events that name the probe.
- **Door**: two-way.
- **Verify**: luacheck reports no errors for the file.
- **Undo**: delete the folder.
- **Risks / open questions**: none known.
- **Suggested scope**: the probe only. No settings, no specs.

## 2. Run the probe in game

- **Who**: user. Claude must not attempt this: it happens inside the game.
- **Depends on**: 1.
- **Why**: this tests the riskiest unknown before any real code is written.
- **Where**: retail and WoW Forever, in the open world. Copy `EspiThanksProbe` into each game's `Interface/AddOns` folder, turn on `/console scriptErrors 1`, and turn off any other thank-you addon.
- **Proposed approach**: write the result next to each line, for each game.
  1. A stranger who is not your target buffs you. Is the caster's name printed?
  2. A stranger from another realm buffs you (retail). Are name and realm printed?
  3. A party member buffs you. Is the name printed?
  4. Someone recasts a buff you already have. Is a new line printed?
  5. Use `/reload`, then walk through a loading screen. Are your existing buffs printed as added, or as a full update?
  6. Target a player and run `/tprobe unit`. Does the emote name them?
  7. Target player A and run `/tprobe name B` for a nearby player B. Does it name B and not A?
  8. Run `/tprobe name` with the name of someone who is not nearby, with A still targeted. Does nothing happen, or does it emote with no name, or at A?
  9. Repeat 6 inside a dungeon, out of combat. Is it blocked?
- **Door**: two-way. Strangers will see a few emotes.
- **Verify**: every line has a result for each game, or "not tested".
- **Undo**: delete the probe folder from both games.
- **Risks / open questions**: how to decide:
  - Line 1 fails in both games: **stop** and ask the user whether a party-only version is still worth it.
  - It fails in one game only: build it, and say so in the README. That game goes quiet.
  - Line 7 or 8 emotes at the wrong person: use unit tokens only. Strangers without one are then not thanked.
- **Suggested scope**: this checklist only.

## [done] 3. Build the module

- **Status**: built on 2027-01-01, before section 2 was run, because the user asked for it. Emotes go to unit tokens only, never to a name, since lines 7 and 8 of section 2 have no result. So a stranger with no matching unit (target, mouseover, focus, party, nameplate) is not thanked. Once section 2 is run: add the name fallback if lines 7 and 8 allow it, and check the 5 second quiet period against line 5.
- **Who**: Claude.
- **Depends on**: 2.
- **Why**: this is the feature itself.
- **Where**: new `Thanks.lua` and `spec/thanks_spec.lua`; a line in `EspiUtils.toc` after `Bewsh.lua`; new read-only globals in `.luacheckrc` (such as `UnitNameFromGUID`, `DoEmote`, `IsStealthed`, `UnitCastingInfo`, `UnitChannelInfo`, `UnitInParty`, `UnitInRaid`).
- **Proposed approach**:
  - `EspiUtils.InitializeThanks(store)` applies `DEFAULTS = { enabled = false }`. It returns `"unsupported"` before registering events when there is no `C_UnitAuras` or no emote function.
  - `EspiUtils.Thanks` holds `GetSettings`, `SetEnabled`, `ResetDefaults` and `Usage` (`[on | off | status]`). `EspiUtils.HandleThanksCommand(action, value)` handles the command. Status says whether it is on and what it does.
  - Register `UNIT_AURA` (through `RegisterUnitEvent` for the player) and `PLAYER_REGEN_DISABLED` only while enabled. Turning it off unregisters them and empties the queue. `PLAYER_ENTERING_WORLD` stays registered while it is off (decided in review, 2027-01-01), so the quiet period also holds when it is turned on right after a loading screen.
  - **Detect**: ignore an update when in combat, when `AurasSecret()` is true, when the payload is hidden or missing, when it is a full update, or within 5 seconds of `PLAYER_ENTERING_WORLD`. From `addedAuras`, keep helpful ones with a duration of 300 or more. Skip the aura when any field it needs is secret.
  - **Caster**: resolve as described in Context, with `GetAuraCasterGUID` in a `pcall`. Keep only GUIDs that start with `Player-` and are not yours. This skips NPCs and pets. Skip raid members, and skip anyone whose group status is unknown while you are in a raid.
  - **Queue**: one entry per GUID, at most 5. Skip a GUID thanked in the last 5 minutes. Wait 1 to 2 seconds (random), and leave 3 seconds between emotes. Start the 5 minutes when the emote is sent. Keep the times in memory only, and drop old ones.
  - **Send**: check the state again. Drop the entry if you are in combat, dead, AFK, stealthed or on a flight path. If you are casting, try again each second for up to 10 seconds, then drop it. Use a unit token whose GUID still matches (the original token, target, mouseover, focus, party, nameplates), else the short name if section 2 allows it, else drop it. Never send without a target. Wrap the call in `pcall` and print nothing when it fails.
- **Door**: two-way. It is off by default. The saved key `EspiUtilsAccountDB.thanks` is new; once released, don't rename it.
- **Verify**: lint, and specs on both Lua versions. Cases to cover:
  - Thanks a stranger with a unit token, a stranger with only a name, and a party member.
  - Does not thank: yourself, an NPC, a pet, a raid member, a harmful aura, a duration of 299 or 0, a full update, a refresh, an unknown caster.
  - Nothing in combat, in the 5 seconds after entering the world, or while the feature is off.
  - Every secret field and a secret payload: no emote and no error.
  - Three buffs from one player give one emote. The same player is thanked again after 5 minutes. Two players are at least 3 seconds apart.
  - Combat starting during the delay drops the emote. Casting delays it. A unit token that now points at someone else is not used.
  - **The emote function is never called with a nil or empty target.**
  - Missing client functions return `"unsupported"`. A damaged saved value becomes the default.
- **Undo**: `git revert`, or remove the file and its TOC line.
- **Risks / open questions**: adjust the 5 second quiet period to what line 5 of section 2 shows.
- **Suggested scope**: in: the module and its specs. Out: the settings page and docs (section 4).

## [done] 4. Add the command, settings and docs

- **Status**: done on 2027-01-01. If section 2 leads to a name fallback, update the limits on strangers on the settings page, in `README.md` and in `docs/spec.md`.
- **Who**: Claude.
- **Depends on**: 3.
- **Why**: players need a way to find it and turn it on.
- **Where**: `MODULES` and `COMMANDS` in `EspiUtils.lua`; `FEATURES`, a new `BuildThanks`, and `InitializeOptions` in `Options.lua`; `spec/espiutils_spec.lua` and `spec/options_spec.lua`; `README.md`, `docs/spec.md`, `CHANGELOG.md`.
- **Proposed approach**:
  - Module entry: key `thanks`, title "Buff Thanks", plural, store `account`, table `thanks`, placed after `bewsh`.
  - Command: names `thanks` and `thank`, options page `thanks`.
  - Main page row: "Buff Thanks", "Does /thank at players who buff you".
  - Settings page: a note saying who is thanked, for which buffs and when it stays quiet; one enable checkbox; the usual defaults button. Say that running another auto-thank addon as well gives double thanks.
  - Docs: a README section beside Boosh, entries in `docs/spec.md` (saved data, defaults, client support, a module section), and a line under `## Unreleased` in `CHANGELOG.md`.
- **Door**: two-way. **Players see** a new row, page and command. Nothing else changes until they turn it on.
- **Verify**: lint and specs on both Lua versions, with the module, command and page lists in the two specs updated.
- **Undo**: `git revert`.
- **Risks / open questions**: none known.
- **Suggested scope**: in: the above. Out: a version bump and the release.

## 5. Try it in game

- **Who**: user. Claude must not attempt this: it happens inside the game.
- **Depends on**: 4.
- **Why**: specs use a fake game client.
- **Where**: retail and WoW Forever, with this repo's addon folder. Remove the probe and turn off other thank-you addons.
- **Proposed approach**:
  1. Confirm it is off after updating, then run `/espiutils thanks on`.
  2. Get a long buff from a stranger, with someone else targeted. One `/thank` names the right person.
  3. Get two buffs in a row from a party member. There is one `/thank`.
  4. Use `/reload` and take a portal with buffs on. Nothing happens.
  5. Get a buff in combat. Nothing happens, and there is no error or "action blocked" message.
  6. Get buffed in a raid group. Nothing happens.
  7. Play with it on for a few days and note anything that feels spammy.
- **Door**: two-way.
- **Verify**: every line passes in both games, or the README names the game where it doesn't.
- **Undo**: `/espiutils thanks off`.
- **Risks / open questions**: releasing it is a separate, **one-way** step that the user does when ready. Anyone who updates gets it, but it stays off for them.
- **Suggested scope**: this checklist. Fixes go back into sections 3 and 4.
