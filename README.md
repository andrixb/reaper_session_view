# ReaSession

A grid of loops for REAPER, in the style of Logic Pro's Live Loops. Each row is a REAPER track and each column is a scene. A cell holds an audio or MIDI clip. Clips start on the beat or bar, follow the project tempo and play through their track, so its effects, instrument and mixer settings apply.

There are two layouts:

- **Live Loops** (the default): tracks in rows, scenes in columns, square cells with a trigger in the middle, as in Logic Pro.
- **Session**: tracks in columns and scenes in rows, with a mixer underneath, as in Ableton Live.

ReaSession was made to go with [ReaPertino](https://github.com/mtunix/reapertino), the Logic Pro-style theme for REAPER. If ReaPertino is installed, ReaSession uses its colours (Dark 13 or Classic) and its Logic 13 keys. It also works without ReaPertino, with a built-in dark look.

## Requirements

- REAPER 6 or 7 (tested with 7.x on macOS)
- [ReaImGui](https://github.com/cfillion/reaimgui) 0.9 or newer, from ReaPack
- [SWS](https://www.sws-extension.org) 2.13 or newer, from ReaPack

## Install

**Mac installer:** open `ReaSession-<version>.pkg` and follow the steps. It:

- copies ReaSession into REAPER's Scripts folder
- adds its three actions (it asks you to quit REAPER for this)
- offers to bind **L** and **Cmd+Home**. Keys that already do something else are left alone, and your key settings are saved first as `reaper-kb.ini.before-reasession`.

The package isn't signed. If macOS refuses to open it, go to *System Settings → Privacy & Security* and click *Open Anyway*. Run it again to update.

**With ReaPack:** *Extensions → ReaPack → Import repositories…* and paste

```
https://github.com/andrixb/reaper_session_view/raw/main/index.xml
```

Then find "ReaSession" in *Extensions → ReaPack → Browse packages* and install it. This gives you three actions:

| Action | What it does |
|---|---|
| ReaSession | Opens the grid |
| ReaSession - Show or hide the grid | Opens the grid, or hides and shows it while it keeps playing. Bind it to **L** for the Logic key. |
| ReaSession - Copy selected items to a new scene | Logic's "Copy to Live Loops Scene". Bind it to **Cmd+Home**, so it also works while you're in the arrangement. |

**By hand:** copy `ReaSession.lua`, the `reasession` folder and the two helper scripts into a folder inside REAPER's `Scripts` folder. Then load the three `.lua` files with *Actions → Show action list → New action → Load ReaScript…*.

## First steps

1. Run **ReaSession**. The window can be docked like any other.
2. **+ Track** adds a row, either for a new track, for the selected tracks or for every track in the project.
3. Drag audio or MIDI files from the Finder or the Media Explorer onto cells. You can also right-click an empty cell and choose *Load file…*, *Take selected item* or *New MIDI clip*.
4. Click the triangle in a cell to play it. It starts at the next quantize point, which you choose in the control bar (a bar by default). Click the triangle at the top of a scene column to play every cell in that scene. Tracks with nothing in that scene stop.
5. Press **Space** to stop the transport. The squares at the end of each row stop that track, and the square in the corner stops them all.

## The grid

- **Click** a cell's trigger to play it, or to stop it if its launch mode is Toggle. Clicking elsewhere in the cell selects it.
- **Shift-click** selects a range of cells and **Cmd-click** adds a cell to the selection. What you set in the inspector applies to every selected cell.
- **Alt-click** queues a cell. Queued cells all start together with the next cell or scene you play, as in Logic. One queued cell per track.
- **Double-click** a cell to open it in the editor, or in the MIDI editor if it's a MIDI clip.
- **Drag** cells to move them. Hold **Alt** to copy.
- **Right-click** a cell, a track header or a scene for more: colour, replace, insert into the arrangement, show in the Media Explorer, record input, duplicate scene, and so on.
- **Cmd+mouse wheel** zooms. *View → Wide cells* gives wider cells (Ctrl+Alt+Z).

A cell shows its waveform or notes, a ring for its progress, and small signs when it loops, has a follow action or uses a launch mode other than Trigger.

Track headers have mute, solo, record-arm (**R**) and input monitoring (**I**) buttons, plus a volume fader with a level meter.

## Inspector (I)

The inspector on the left shows what's selected.

- **Cell:** name, colour, loop, follow tempo (with ×2 and /2 for the clip tempo), transpose, gain, launch mode (Trigger, Toggle or Gate), its own quantize value, fade-in and fade-out, and a follow action (Next, Previous, Random, Again, Stop and others) after a number of bars.
- **Scene:** name, tempo, time signature and a scene follow action (the next scene, the first, a random one and so on after a number of bars). A tempo or time signature is set on the timeline when the scene starts.
- **Track:** name, colour, record input, effects, and a button to stop it.

## Editor (E)

The editor at the bottom shows the selected cell.

- **Audio:** the waveform, with a green start marker and a red end marker that snap to beats (hold Shift to place them freely). There are also fields for start, length and transpose, and switches for reverse, loop and follow tempo. *Fit tempo* sets the clip tempo so the section is a whole number of bars, and *Snap to bars* rounds the section to whole bars. Changes to a playing clip apply straight away and stay in time.
- **MIDI:** the notes, and *Open in MIDI editor*.

## MIDI clips

MIDI clips play through the track's instrument. To make one, right-click an empty cell and choose *New MIDI clip* with a length of 1 to 8 bars. To change one, double-click it.

Either way the clip opens in REAPER's own MIDI editor. When you close the MIDI editor, or click **Done editing MIDI** in the control bar, the notes are saved to a `.mid` file in the project's media folder and the cell uses it. **Discard** throws the changes away.

## Recording

1. Arm a track with its **R** button. Choose its input by right-clicking the track header (*Record input*; MIDI inputs are there too). Turn on **I** if you want to hear the input.
2. Choose a length in the control bar's recording box: Open, or 1 to 16 bars.
3. Click an empty cell on the armed track. Recording starts at the next quantize point. If the transport is stopped, you get one bar of count-in first.
4. Fixed-length recordings end by themselves. Open recordings end at the next quantize point after you click the cell again.
5. The recording goes into the cell and starts playing. The temporary item is removed from the arrangement.

Turn off *Preferences → Recording → Prompt to save/delete/rename new files*, or REAPER asks after every recording.

## From the grid to the arrangement and back

- **Performance recording** (the round button in the control bar, **Ctrl+P**): while it's on, everything that plays in the grid is also written to the tracks in the arrangement, so a performance becomes an arrangement. Cells that are already playing when you turn it on are written from that moment.
- **Scene → To arrangement**, or *Options → Export all scenes to the arrangement*: places scenes one after another on the timeline, starting at the edit cursor.
- *Insert into arrangement at edit cursor* (in a cell's right-click menu) places one pass of a cell.
- **Copy selected items to a new scene** (**Cmd+Home**): select items in the arrangement, one or more per track, and this makes a scene of them. The leftmost item on each track goes into that track's row. If a track isn't in the grid yet, a row is added for it. If the items are inside a region, the scene takes the region's name. Audio items keep the part of the file they play, and MIDI items become `.mid` files.
- **Copy playing cells here** (**Cmd+Page Up**, or a scene's right-click menu) copies whatever is playing into the selected scene.

## MIDI controller

Open **Controller** in the control bar and turn on *Use a MIDI controller*. Then pick a layout, an input and an output (the output lights the pads).

- **Launchpad** (X, Mini MK3, Pro MK3): ReaSession switches it to Programmer mode and back when you close the grid. The 8×8 pads play cells, the side buttons play scenes, the arrows move the view and the top-right button stops everything. Pads show the clip colours. Playing cells pulse and queued cells flash.
- **Notes layouts** (top row first, or bottom row first like the APC mini): 64 notes in a row from a first note you choose, then 8 scene notes, then stop all.
- *Tracks in rows, like the Live Loops grid* turns the pad grid to match the Live Loops layout. The side buttons then stop tracks, and the arrows move the view in the direction they point on screen.
- An outline on the grid shows which part the controller covers.

In *Preferences → MIDI Devices*, enable the controller's input "for control messages", so the pads don't also play into armed tracks.

## Keys

These are Logic Pro 13's Live Loops keys, the same ones ReaPertino uses. On Windows and Linux, read Ctrl for Cmd. The keys work while the ReaSession window has the focus.

| Key | Action |
|---|---|
| Return | Play the selected cells |
| Alt+Return | Queue the selected cells |
| Alt+Cmd+Return | Play the selected scene |
| Ctrl+Cmd+Return | Restart the selected cells |
| Space | Play / stop the transport |
| Arrows | Move the selection (Shift: extend it) |
| Alt+Left / Alt+Right | Select the previous / next scene |
| Shift+P | Select the playing cells |
| Cmd+A | Select every cell that holds a clip |
| Cmd+C / Cmd+X / Cmd+V | Copy / cut / paste cells (this works between projects too) |
| Delete | Delete the selected cells |
| Cmd+Z / Shift+Cmd+Z | Undo / redo (ReaSession's own, separate from REAPER's) |
| Cmd+Page Down | Insert an empty scene |
| Cmd+Page Up | Copy the playing cells into the selected scene |
| Cmd+Home | Copy the selected arrangement items into a new scene |
| Ctrl+P | Performance recording on / off |
| Ctrl+Alt+Z | Wide cells |
| I / E / X | Inspector / editor / mixer (Session layout) |
| L | Hide the grid (see the helper action above) |
| Esc | Clear the queue; press again to select only the focused cell |

## Options

Under **Options** in the control bar:

- Stop clips when the transport stops
- Sample-accurate starts on bar lines (SWS)
- Play a clip right after recording it
- Copy imported files into the project folder
- New clips take the colour of their track

If REAPER's *Stop playback at end of project* is on, the transport stops as soon as it passes the last item, and so do the clips. In a project that's still empty, they stop straight away. ReaSession warns you when this happens, and *Options* has a button to turn the preference off.

The grid is saved in the project file. Layout, zoom and panel choices apply to all projects.

## How it works

- Clips play through SWS `CF_Preview` objects sent to their track. MIDI clips reach the track's instrument this way too.
- With bar quantization, clips start exactly on the bar line (`D_MEASUREALIGN`). With other quantize values ReaSession corrects the start offset so the clip stays in time.
- Follow tempo changes the playback rate to project tempo ÷ clip tempo and keeps the pitch.
- MIDI editing uses a temporary item after the end of the project, which is removed afterwards.

## Known limitations

- Without bar quantization, a launch can be up to one screen frame (~30 ms) late. The start offset is corrected so the clip stays in time.
- Loop and repeat jumps in REAPER's transport move queued launches, but clips that are already playing keep running.
- Recording leaves the raw take next to the finished file in the project's media folder. *File → Clean current project directory* removes it.
- Undo covers ReaSession's own data, not track changes made from the mixer (those are REAPER's).
- Clip warp markers, MIDI overdub and "capture" are not there yet. See [ROADMAP.md](ROADMAP.md).

## Tests

`python3 tests/smoke.py` (macOS) starts a separate REAPER with its own settings folder in `tests/.sandbox`, runs ReaSession in it and checks playback, queueing, scene follow, every view, editing, undo, the arrangement functions, MIDI editing, MIDI recording and hiding. It needs ReaImGui and SWS installed in your REAPER, which it copies. It never changes your REAPER settings or projects. The master is muted, and clicking, typing and the look of the window still need a person.

## Releasing

Raise `@version` and `@changelog` in the header of `ReaSession.lua`, then run `python3 tools/make_index.py` to rewrite `index.xml`. For the Mac installer, run `tools/build_pkg.sh`, which writes `dist/ReaSession-<version>.pkg`. Commit, tag the commit `v<version>` (for example `v0.5.0`) and push both, because the index links the files at that tag.
