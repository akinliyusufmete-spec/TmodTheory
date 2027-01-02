# Which scripts run in the game

Checked on 2 January 2027 in the open Studio place, two ways: by following every `require` from the scripts Roblox starts, and by listing the modules that were really loaded during a playtest. Both lists agree.

## Summary

| Group | Scripts | What happens to them |
|---|---|---|
| Runs in every match | all modules not listed below | Kept, sorted into folders |
| Loads but is switched off | 9 modules, plus the voiceline text packages | Kept, no longer started while their feature is off |
| Runs only when needed | 3 modules | Kept |
| Never runs | 14 scripts | Moved to `ServerStorage.Archive`, disabled |
| Old backups | 116 scripts | Moved to `ServerStorage.Archive` |

Nothing is deleted.

## Never runs

| Script | Why |
|---|---|
| `BaldiGame.NpcAnimator` | Nothing requires it. NPCs are animated on the client by `NpcAnimatorClient`. |
| `BaldiGame.WaypointGraph` | Nothing requires it. |
| `BaldiGame.SportageAI` | Nothing requires it. |
| `BaldiClient.UiKit` | Nothing requires it. |
| 7 scripts called `Script` inside `BaldiAssets.Items` | The game strips scripts from every item it clones, so they never start. |
| `Npcs.Guidelines … face.Script` | Meant to swap the face at random, but it is stripped from the clone, so this never happens in game. |
| 2 empty scripts in `Workspace.Assets` vending machines | Empty. |

`Workspace.Menu … PlayerCharacterModel.Animate` is a LocalScript in Workspace, which Roblox does not run. It stays with its model.

## Loads but is switched off

| Module | Switched off by |
|---|---|
| `HubTravel` | `MULTIPLAYER_ENABLED = false` |
| `MatchServer`, `MatchMap` | Only needed on a match server started from the Hub |
| `ChainAI`, `BeansAI` | Only in the multiplayer match. Both still spawned a rig and ran loops while parked. |
| `ChainMinigame`, `BeansGumClient` | The client side of Chain and Beans. |
| `MazeArena` | The Multiplied mode is `CLOSED` |
| `PlaceholderMap` | Only used if the real map is missing. |
| `HyperText`, `Memoizer`, `Signal` packages | Voicelines are off, but the text engine still loaded about 0.5 MB on every player. |

## Runs only when needed

- `HudLayoutEditor`: when a touch player edits their buttons.
- `ModifierPanelBuilder` and `ModifierPanelTheme`: only if `ModifiersGui` is missing from StarterGui.

## Objects that cost memory without being used

| Object | Instances | Cost |
|---|---|---|
| `ReplicatedStorage.miscmodels` | 1,067 | Sent to every player, not used by any script |
| `AnimSaves` inside the Frosty, LP, Sai and Silver templates | about 1,740 | Sent to every player, only used by the animation editor |
| `Workspace.Assets` prop gallery | 1,087 | Held by the server, about 2,000 studs from the map |
| `ServerStorage` "Eclipse Animator Saves" | 13,825 | Held by the server, only used by the animation plugin |

The first two are about 2,800 of the 3,863 instances in ReplicatedStorage.

`miscmodels` is now in `ServerStorage.Archive`. The other three stay where you edit them, and the running server drops them when it starts (`Core/PrepareServer`). Pieces of `Workspace.Assets` within 1,200 studs of the world's center are kept, so a prop you drag into the school doesn't disappear.

## Result, measured in playtests

| Instances while the game runs | Before | After |
|---|---|---|
| ReplicatedStorage (sent to every player) | 3,917 | 1,103 |
| ServerStorage, including the school before the first run | 18,259 | 3,473 |

Tested: start-up, respawn, the menu, the modifier panel, a run with every modifier on, a notebook minigame, the chain accessory, and Chain and Beans with `MATCH.STUDIO_TEST` on. No new errors.

## New layout

```text
ServerScriptService
  Main, WorldSoundApplier
  BaldiGame
    Core         GameManager, PlayerProfiles, Badges, RemoteSetup,
                 PrepareServer (new), ServerFeatures (new)
    Map          MapResolver, PlaceholderMap, DoorService, ExitDoorManager
    Npcs         NpcBase, NpcFactory, NpcRoster, SimplePath, VoicelineService, DetentionSystem,
                 ChatReviveAI, LpAI, FrostyAI, SilverAI, SweeperAI, GuyAI, TortoiseAI, ChainAI, BeansAI
    Items        ItemEconomy, HeldItems, NotebookSpawner, AvatarAccessories, AssetResolver
    Modifiers    ModifierService and the 7 modifier features
    Multiplayer  MatchServer, MatchMap, HubTravel, MazeArena

ReplicatedStorage
  BaldiShared
    Config       GameConfig, AssetConfig, CharacterConfig, ModifierConfig
    Modules      Cosmetics, SoundLoader, AnimationLoader, ModifierAssets, HeldItemModels, ColorInverter
    BaldiAssets  Npcs, Items, HeldItems, ViewmodelRigs, Traps, Accessories, ChainLink, ChainTips, ChainCharms
  Packages       HyperText, Memoizer, Signal, EzUISprings, README (licence notice)

StarterGui
  Menus          MainMenuGui, ModifiersGui, HudEditorGui
  Hud            GameplayMenuGui, KeystrokeGui, ToastGui, VoicelineGui
  Minigames      NotebookMinigameGui, MathMinigameGui, MemoryMinigameGui, SequenceMinigameGui
  Characters     SilverGrabGui, DetentionGui, FrostGui, ChainShackleGui, BeansGumGui, GuyUI
  Transitions    TransitionGui, FlashGui

StarterPlayerScripts
  Main
  BaldiClient
    Core         UiFx, DeviceUi, InputHandler, SoundController
    Menu         MenuController, InventoryScreen, ModifierMenuController, ModifierPanelBuilder,
                 ModifierPanelTheme, HudLayoutEditor
    Hud          HudController, StaminaController, KeystrokesController, VendingMachineUI,
                 VoicelineController, DetentionOverlay, FrostyVignette
    Minigames    NotebookMinigame, MathMinigame, MemoryMinigame, SequenceMinigame, SilverMinigame,
                 ChainMinigame, BeansGumClient
    Items        ItemUseClient, HeldItemClient, ViewmodelRig, NotebookSkinner, CosmeticState,
                 ChainManager, ChainSim
    Effects      NpcAnimatorClient, ChaseTension, GuyRevealFlash
    Modifiers    ModifierClient, MaskedView and the 8 modifier features

ServerStorage
  Archive        unused scripts, old backups, miscmodels, and a backup of every script and screen from before this change
```

The StarterGui folders are for editing only. When a server starts, `PrepareServer` lifts the screens back out of the folders, because Roblox re-creates foldered screens on every respawn and that would reset the HUD.
