# R6 viewmodel arms: implementation plan

**Goal:** first-person held items use the player's own R6 arms and the
hand-made Equip / Hold / Use / Inspect animations.

**Spec:** `docs/superpowers/specs/2027-01-01-r6-viewmodel-arms-design.md`

## Decided by the delivered animations
- Rigs are `BsodaRig`, `ZestyBarRig`, `NotebookRig` in Workspace. A copy of each
  (without AnimSaves) goes in `BaldiAssets/ViewmodelRigs/<BSODA|ZESTY|NOTEBOOK>`.
- Use has event markers, so the item now takes effect at the marker, not at the
  click: `BsodaProjectile` / `ZestyBarActivate` activate, `BsodaSound` /
  `ZestyBarSound` play the sound (both at 0.617 s and 0.533 s).
- Hold is published as not looped: the code loops it.
- Notebooks have no Use and no Inspect; clicking them does nothing.

## Tasks
1. `BaldiClient/ViewmodelRig.luau`: `build(itemId, look, character, cfg)` returns
   the rig model with the player's arm colours and Shirt, scaled, plus its tracks.
   Items with no rig get a code-built body holding `HeldItemModels.build`.
2. `HeldItemClient`: shows the rig, plays the tracks, `playUse`, Inspect on SWAP.
3. `ItemUseClient`: sends `UseItem` from the marker; instant when no Use
   animation is ready. Exposes `minigameOpen`.
4. `GameConfig.HELD_ITEMS`: ids, marker names, sounds. `AssetConfig.SOUNDS`:
   `bsoda`, `zesty` slots.
5. Sync, then test in Studio.

## Review focus (each is checked in the Studio test)
- Switching item before the marker: nothing is used up.
- Spam-clicking during Use: one use only.
- Animation fails to load: the item still works at once, in the raised pose.
- A minigame opens before the marker: the item is kept.
- The item is gone at the end of Use: it must not pop back into view.
