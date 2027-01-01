# R6 viewmodel arms with your own animations

Status: approved 2027-01-01. Use timing follows the event markers (see the plan).

## Why
In first person, held items should look like *you* holding them: your own R6
arms, skin colour and shirt sleeves, moving with animations made by hand in
Studio. Each item also gets an Inspect animation.

## Goals
- The plain block arm is replaced by the player's own R6 arms.
- An animation made on the `TemplateR6` setup plays the same in the game.
- Every item can have Equip, Hold, Use and Inspect animations.
- Items without animations keep working.

## Not included
- Other players do not see these animations. They still see the item in the hand.
- No R15 arms (the game is R6).
- No on-screen Inspect button on phones in this version.

## Approaches considered
- **A. Copy of the player's R6 body, only arms and item visible. Chosen by the
  user.** Matches the existing `TemplateR6` + `BsodaPull` setup. The arms are
  only seen when an animation lifts them into view.
- B. Separate arms-only model. Exact control of the arms, but a second rig to
  build and maintain.
- C. Animate the real body. Others see it, but walk animations fight with it
  and the arms clip into the camera.

## How it behaves
- **Body:** a client-only R6 rig with standard part and joint names, the
  player's body colours and their Shirt. Torso, head and legs are invisible. It
  is rebuilt on respawn and when the shirt or colours change.
- **Camera:** the rig's head sits at the camera. The rig is drawn smaller and
  closer (the existing `VIEW_SCALE`), which looks the same size but pokes into
  walls less. Each item has an optional position nudge.
- **Item:** joined to `Right Arm` by a Motor6D, using the joint name, item part
  name, C0 and C1 from the animation rig, so the item itself can be animated too.
- **Animation rigs:** one rig per item, based on `TemplateR6`. The can keeps
  its current setup. Zesty Bar and Notebook rigs are made from the user's models.
  Scissors and Alarm Clock use the placeholder models until real ones exist.
- **Equip:** plays once when the item comes out.
- **Hold:** loops. Without one, the last frame of Equip is held.
- **Use:** plays on click, then returns to Hold. The item takes effect at its
  event marker; without a loaded Use animation it takes effect at once.
- **Inspect:** plays once, then returns to Hold. Using or switching stops it. It
  cannot start during Equip or Use, or while a minigame is open.
- **Missing animations:** an item with neither Equip nor Hold uses a default
  raised-arm pose plus today's code motions. Walk bob and turn sway always stay on.
- **Ids:** `GameConfig.HELD_ITEMS.ITEMS[id].animations = { Equip, Hold, Use,
  Inspect }`; blank means not made yet.

## Inspect key
Reuses the SWAP action: Q by default, Y on a gamepad, rebindable in Settings.
Some minigames use the same key (patterns, cutting chains and gum with scissors),
so Inspect is off while one is open.

## Checks
In Studio: arms match the avatar's colours and shirt, each item shows, `BsodaPull`
plays like it does in the editor, Inspect starts and cancels correctly, Q still
works in minigames, respawning rebuilds the arms, no new console errors.
