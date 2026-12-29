# User guide

[Back to the README](../README.md)

## The Co-op dock

| Tab | What it is for |
| --- | --- |
| Session | Host, join, invite codes, leave |
| People | Who is here and where; follow, go to, change roles |
| Chat | Messages for everyone |
| Tools | Playtests, scene lock, ping, Git status |
| Activity | Who changed what |
| Review | Incoming files and settings that could run code |
| Settings | Startup, profile, cursors, drawings, hidden tabs |

![The Co-op dock on the right, with a scene open and Sam's cursor and drawing in the viewport](images/1_live_scene_editing.png)

## Edit together

Open a scene or a script and work as usual. Changes appear in everyone's editor as they are made.

- Scenes sync live: adding, moving, renaming and deleting nodes, and changing properties.
- Several people can type in the same GDScript file. You see each other's carets, and undo only affects your own typing.
- Other files and project settings sync when they are saved or changed.
- If two people change the same file, the losing copy is kept in `.coop/conflicts/`.
- Lock a scene in **Tools > This scene** when you want to edit it alone.

C# scripts, shaders and text files sync when saved, not letter by letter.

![Sam's caret in a script open in Alex's editor](images/2_live_script_editing.png)

## Roles

- **Host**: owns the session and approves people.
- **Editor**: can change the project. The host can limit an editor to certain folders.
- **Viewer**: can watch, point and chat, but not change anything or control the shared game.

Choose the role under **Invite for** before copying a code, or change it later in **People > Manage**.

## Invite codes and returning teammates

- The code is reused when you host again. **New codes** replaces it for new people.
- People you accepted can rejoin without asking again. **Settings > Forget accepted teammates** removes that access, and **Manage > Remove from session** removes one person.
- After the first session, the project hosts or rejoins automatically when opened. Turn this off in **Settings > Startup**.

## Draw on the scene

1. In **Settings > Annotations**, pick marker, arrow or freehand.
2. Turn on **Annotate now** and click or drag in the 2D or 3D view. Right-click cancels.

Drawings fade after the lifetime you set (0 keeps them) and are never saved in the scene. In 3D they are placed on the ground plane (y = 0), and freehand works only in 2D.

![Chat and drawings over the scene: a yellow arrow, an orange rectangle and a red circle](images/5_chat_and_annotations.png)

## Playtest: one shared game

The game runs on the PC of whoever starts it. Everyone else gets a **Shared game** window.

1. In **Tools**, set **Run** to **One shared game**.
2. Choose who **controls** it.
3. Start the open scene or the main scene. Your scenes and scripts are saved and synced first.
4. **Stop all** ends it. Closing the Shared game window only closes yours.

![The Tools tab with Run set to One shared game](images/3_shared_playtest_tools.png)

Tips:

- Don't minimize the game on the starter's PC: the picture would stop.
- The picture adapts to each connection. The larger the game window, the sharper it is; the size comes from **Project Settings > Display > Window**.
- Whoever presses a mouse button first has the mouse until they let go.
- `get_global_mouse_position()` only follows the starter's mouse. To follow whoever moved last:

```gdscript
const CoopPlaytest = preload("res://addons/godot_coop/runtime/coop_playtest.gd")

func _process(_delta):
    look_at(CoopPlaytest.mouse_position(self))
```

![The shared game window with Sam's cursor in it](images/4_shared_game_window.png)

## Playtest: a copy on each PC

Use this to test your game's own multiplayer code. The starter's game is the server, and the others connect through the session.

```gdscript
const CoopPlaytest = preload("res://addons/godot_coop/runtime/coop_playtest.gd")

func _ready():
    if CoopPlaytest.is_active():
        multiplayer.multiplayer_peer = CoopPlaytest.create_peer()
```

`CoopPlaytest.is_controller()` and `is_spectator()` tell your input code who may play.

## Troubleshooting

| Problem | Try this |
| --- | --- |
| "Versions don't match" | Everyone needs the same Godot version and the same version of this addon. |
| Can't join on the same network | Allow Godot through the firewall on the host's PC, on private networks. |
| Can't join over the internet | Use a VPN such as Tailscale or ZeroTier, then press **New codes** and send the new code. |
| A file didn't arrive | Look in the **Review** tab. It may be waiting for approval. |
| Your version of a file was replaced | Look in `.coop/conflicts/` in your project folder. |
| "Files have been modified outside Godot" | Choose **Reload from disk**, and don't open the same project folder in two editors. |
| No shared game window | Check that everyone has the same version of this addon. |

## Report a problem

Open an issue at https://github.com/mayapatech/coop-live-edit/issues with your Godot version and the text from **Settings > About > Copy version info**. Never post an invite code or anything from the `.coop` folder.
