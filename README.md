<p align="center"><img src="docs/images/logo.png" width="140" alt="Two cursors, one blue and one orange"></p>

# Co-op Live Edit & Playtest

Edit the same Godot project together, live, and playtest it together in one shared game.

**Godot 4.8** · **MIT licence** · by [mayapatech](https://github.com/mayapatech) · based on [Godot Co-op](https://github.com/i-Roboticist/godot-coop) by i-Roboticist

![Two people editing a level: Sam's cursor, selection and drawings show in Alex's editor](docs/images/1_live_scene_editing.png)

## What you can do

- **Edit scenes together.** Nodes and properties change in everyone's editor as you work.
- **Type in the same script.** You see each other's carets, and undo only affects your own typing.
- **See each other.** Named cursors, selection outlines, follow, chat and drawings over the scene.
- **Play one shared game.** It runs on one PC; everyone sees it and can click and type in it.
- **Stay in control.** Approve who joins, make people read-only, lock scenes, and review anything that could run code.

| Write scripts together | Chat and draw on the scene |
| --- | --- |
| ![Sam's caret in a script open in Alex's editor](docs/images/2_live_script_editing.png) | ![Chat next to a scene with an arrow and a circle drawn on it](docs/images/5_chat_and_annotations.png) |

## Install

Everyone in the session does this. The addon doesn't install itself on teammates' PCs.

1. Download the zip from the [releases page](https://github.com/mayapatech/coop-live-edit/releases), or use **Code > Download ZIP**.
2. Copy the `addons/godot_coop` folder into your project, so you have `your_project/addons/godot_coop/plugin.cfg`.
3. Open the project in Godot 4.8 and enable **Co-op Live Edit & Playtest** in **Project > Project Settings > Plugins**.
4. The **Co-op** dock appears on the right.

If you already use the original Godot Co-op, remove its folder first. Both use `addons/godot_coop`, so only one can be installed.

## Try the demo

The repository is also a small Godot 4.8 project. Clone it, open it in Godot, and press **Play** to run `demo/level.tscn`. The demo has no multiplayer code; use it to try the shared playtest.

## Start a session

> Make a backup or commit first. A session edits your real files, and joining makes your project match the host's.

**Host**

1. Open the Co-op dock and start hosting.
2. Copy the invite code and send it to your teammates privately.
3. Approve each person when they ask to join.

**Join**

1. Open your copy of the project. It can be an empty project with only this addon.
2. Paste the invite code and click **Join**.
3. Wait for approval and for the files to sync. Then open any scene.

## Playtest together

Open the **Tools** tab, keep **Run** on **One shared game**, and click **Start ... for everyone**.

| The starter's Tools tab | What a teammate sees |
| --- | --- |
| ![Tools tab with the shared playtest options](docs/images/3_shared_playtest_tools.png) | ![The running game with Sam's cursor in it](docs/images/4_shared_game_window.png) |

See the [user guide](docs/USAGE.md) for control modes, drawings, roles, your own multiplayer code and troubleshooting.

## Good to know

- Everyone needs the same Godot version and the same version of this addon.
- The host's editor is the meeting point. When the host leaves, the session ends.
- The shared game has one mouse and one keyboard for all players. Sound, gamepads and first-person mouse look are not sent.
- C# scripts, shaders and text files sync when saved, not letter by letter.
- Tested on Windows with Godot 4.8. macOS and Linux have not been tested with this version.

## Privacy and safety

- Traffic between editors is encrypted with keys made from the invite code. Anyone who has the code can ask to join, so keep it private.
- Teammates see your display name, colour and, if you enter one, your email (used to credit you in Git commits).
- There are no accounts, and project files go only to people in the session. If you set up a relay, they pass through it encrypted.
- To connect over the internet, editors contact public STUN servers (Google, Cloudflare, Twilio) and public message services (HiveMQ, EMQX, Mosquitto, ntfy.sh). Those services see your IP address, but the messages are encrypted. Turn internet joining off to use only your local network, a VPN or a relay.
- Files and settings that can run code in your editor wait in the **Review** tab. That check can't catch everything, and a shared project's game code runs when you play it, so only work with people you trust.
- The `.coop` folder holds invite secrets. Never commit or share it.

## Licence and credits

[MIT](LICENSE). You can use, change and share it, also commercially, if you keep the copyright notices.

- **mayapatech**: this modified version, including the shared game playtest, drawings, Settings tab, automatic sessions, Godot 4.8 fixes and stricter review.
- **[i-Roboticist](https://github.com/i-Roboticist/godot-coop) and contributors**: the original Godot Co-op 1.1.2.
- **Tim Baumann**: [ot.js](https://github.com/Operational-Transformation/ot.js), which the live script merging is ported from.

The changes in this version were made with the help of an AI assistant (Claude by Anthropic).

This is an independent project, not affiliated with or endorsed by the Godot Foundation.
