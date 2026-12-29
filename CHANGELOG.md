# Changelog

## 1.1.2-custom.9

First public release of this modified version. Compared with Godot Co-op 1.1.2:

### Added

- One shared game playtest: one PC runs the game, everyone sees it and can control it, with named cursors.
- Playtest control modes: everyone, only the starter, or only the others.
- Arrows, markers and freehand drawings in 2D and 3D.
- Settings tab: startup, profile, cursor size, and which features and tabs to show.
- Automatic hosting and rejoining when the project opens, and remembered teammates.

### Fixed

- Following a teammate, "Go to" and 2D cursor positions in Godot 4.8.
- Cursors and drawings in every pane of the 3D split view.
- Dropdowns in the dock closing by themselves while hosting.
- Godot's built-in input actions being written into project.godot.

### Security

- Run arguments and the main loop type now need review, like autoloads and plugins.
- Scenes that hide @tool behind escape characters, or are too large to check, are held for review.
- While hosting, risky settings from teammates always wait for your review.
