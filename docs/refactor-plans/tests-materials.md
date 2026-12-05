> Delete this file once every section below is done (or moved elsewhere). Remove a section as soon as it's completed.

# Test plan: Materials breakdown

## Add a unit test harness for Materials.lua

**Why:** EspiUtils has no tests; CI only runs luacheck. The Raw Materials breakdown (`Expand` / `AddRaw` / `Compute`) has branchy accumulation logic that's only checked in-game. 1.14.2 changed it so owned intermediates used from the bags get their own row; nothing guards that.

**Where:**
- `Materials.lua`: `Lookup`, `AddRaw`, `Expand`, `Compute` (local functions, ~L100-185)
- `Options.lua:558`: `useIntermediates` setting
- `.github/workflows/lint.yml`: add a test job next to luacheck

**Proposed approach:**
- Use busted (`spec/materials_spec.lua`). Harness already exists: see `spec/questsort_spec.lua` for the stub/`loadfile` pattern; CI `test` job in `lint.yml` runs all of `spec/`. Locally: `docker run --rm -v "$PWD:/data" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec`.
- Stub the WoW globals Materials.lua touches at load and in `Compute`: `C_TradeSkillUI` (`GetRecipeSchematic`, `GetRecipeInfo`, `GetAllRecipeIDs`), `C_Item` (counts, names, icons), `C_Timer.After`, `CreateFrame` (enough for load), and the `EspiUtils` addon table / saved vars.
- The functions are file-local. Expose a test seam: e.g. `EspiUtils.Materials._test = { Compute = Compute, recipes = recipes }` behind a flag, or have `Compute` reachable through the module API already used by `/espiutils mats`.
- Feed a fake recipe table (top recipe -> intermediate -> raw) and fake owned counts.

**Cases to cover:**
- No owned intermediate: intermediate expands to raw mats, no row for the intermediate, one craft step.
- Fully owned intermediate (`useIntermediates` on): intermediate row with `need` = amount taken, `short` 0; no craft step; its raw mats absent.
- Partly owned intermediate: row `need` = bag part only; craft step for the remainder with `ceil(rest / yield)` crafts; raw mats scaled to those crafts.
- Owned count 0: no intermediate row (`AddRaw` skips `need <= 0`).
- `useIntermediates` off: owned intermediates ignored, no row, full expansion.
- Same intermediate reached by two reagents: shared `ctx.pool` drained once; row `need` sums both takes; single step row with summed crafts.
- Cycle (`path`) and `MAX_DEPTH`: recursion stops and the item lands as a raw row.
- `expandOthers` off with a different-profession recipe: treated as raw.
- Sort order: short desc, then name.

**Test command:** `busted spec` (or `docker run --rm -v "$PWD:/data" -w /data lunarmodules/busted spec`).

**Risks / open questions:**
- How much of Materials.lua's load-time UI code needs stubbing; may be easier to split pure logic into its own file first (that'd be a refactor, scope it separately).
- Test seam must not leak into the shipped addon API; `.pkgmeta` should ignore `spec/`.

**Suggested scope:** In: busted setup, WoW stubs for Materials only, the cases above, CI job. Out: tests for other modules, UI rendering.
