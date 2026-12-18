> Delete this file once every section below is done (or moved elsewhere). Remove a section as soon as it's completed.

# Test plan: Raw Materials craft list (panel and selected-recipe commands)

## Panel and selected-recipe harness for Materials.lua

**Why**: The craft list panel and the commands that need a selected recipe have no specs. `spec/materials_adapter_spec.lua` stubs `CreateFrame` with a frame that has only `SetScript`, `RegisterEvent` and `UnregisterAllEvents`, and leaves `ProfessionsFrame` nil, so `AttachPanel` never runs and `selectedRecipe` is never set (it is only set by the `hooksecurefunc(form, "Init", ...)` hook).

**Where**:
- `Materials.lua`: `AttachPanel`, `RenderPanel`, `RenderList`, `GetListRow`, `CommitBox`, `StepButtonClick`, `CommitFocusedBox`, `RemoveEntry`, `ClearList`, the OnUpdate Create box poll, and the `add`, `""` and `<count>` branches of `EspiUtils.HandleMaterialsCommand`.
- New or extended spec: `spec/materials_adapter_spec.lua` (or a new `spec/materials_panel_spec.lua`), with shared fakes in `spec/helpers.lua`.

**Proposed approach**:
- Build a fake widget factory in `spec/helpers.lua`: frames, buttons, font strings, textures and edit boxes as plain tables that record `SetText`, `SetShown`/`Show`/`Hide`, `SetEnabled`, `SetPoint`, `SetScript` handlers, focus (`HasFocus`, `ClearFocus` firing `OnEditFocusLost`), and `GetText`.
- Fake `ProfessionsFrame` with `CraftingPage.SchematicForm` (an `Init` method) and `CraftingPage.CreateMultipleInputBox` (`GetValue`, `SetValue`), plus `IsShown`.
- Stub `hooksecurefunc` to wrap the method so calling `form:Init({ recipeID = 1 })` sets the selected recipe.
- Make `C_Timer.After` run the callback immediately (or collect callbacks and flush them) so `ScheduleRefresh` renders synchronously.
- Stub `IsShiftKeyDown`, `InCombatLockdown`, `C_Item.GetItemIconByID`, `EspiUtils.SetTooltip`, `EspiUtils.OnOff`.

**Untested behaviors to cover**:
- Add selected: adds at the Create box count; clicking again adds that many more; button disabled with no selected recipe.
- `-`/`+` change the count by 1, by 5 with shift; the count never drops below 1 or goes above 9999.
- Count box: Enter commits a typed number; 0 or empty puts the saved count back; Escape puts the saved count back.
- Focus commit: type in row 2's box, click x on row 1; the typed count lands on the entry that was in row 2, not the one that moved up.
- Clear empties the list and disables the Clear button.
- Header: "Craft list" with entries; "<name> xN" for the preview; "Raw materials" with nothing to show.
- Empty text: "No reagents found for the craft list." / "No reagents found for the selected recipe." / "Select a recipe to see its raw materials."
- Entries the breakdown could not read are greyed.
- "Craft in this order" shows with intermediate steps or with 2+ listed entries.
- The Create box poll only refreshes while the list is empty.
- Chat: `mats add` with and without a count prints "added N x name (now M)."; `mats add` without an open profession or selection prints "open a profession and select a recipe first."; `mats 3` prints the selected recipe's breakdown even when the list has entries.

**Door**: two-way (specs and test helpers only).

**Risks / open questions**:
- The fake widget layer can grow large; keep it to the methods Materials.lua calls.
- `hooksecurefunc` stub must keep the original method working, or `Init` calls from the test will not reach the hook.

**Suggested scope**: In: the harness and the behaviors listed above. Out: layout pixel positions and panel height math, the recipe indexer (`IndexRecipes`), and other modules' UI.

**Verify**: `docker run --rm -v "<repo>:/data" -w /data ghcr.io/lunarmodules/busted:v2.2.0 spec` (CI runs `busted spec`).
