# ReaSession

A session-view clip launcher for REAPER, written as a Lua ReaScript. Columns are REAPER tracks and rows are scenes. Clips launch in time with the project, stretch to its tempo, and play through their column's track.

## Requirements

- REAPER 6.x or 7.x
- [ReaImGui](https://github.com/cfillion/reaimgui) 0.9 or newer (install with ReaPack)
- [SWS extension](https://www.sws-extension.org) 2.13 or newer (install with ReaPack)

## Install

1. Copy `ReaSession.lua` into your REAPER `Scripts` folder, or clone this repo there.
2. In REAPER, open **Actions → Show action list → New action → Load ReaScript…** and select `ReaSession.lua`.
3. Run the action. You can dock the window like any other.

## Usage

- **+ Track** adds a column with a new track. **+ From selected** adds a column for each selected track.
- Drag audio files from Finder onto slots, or right-click a slot to load a file or import the selected timeline item.
- Click a clip's ▶ or double-click the clip to launch it. Launches wait for the next quantize point.
- Click ▶ on a scene to launch its whole row. Columns with no clip in that row stop.
- To stop a column, click its ■ in an empty slot or its **Stop** button. **Stop All Clips** stops every column.
- Right-click a clip to set its name, colour, loop, warp, original tempo and gain, or to insert it into the arrangement.
- Drag clips between slots to move them. Hold Alt or Ctrl while dragging to copy.
- Clip options include a launch mode (Trigger, Toggle or Gate), a quantize value that overrides the global one, and a follow action (Next, Random and others) that fires after N bars.
- Keys: Space plays and stops, the arrow keys move the selection, Enter launches, Delete removes a clip, Ctrl+C/V copy and paste, Ctrl+Z / Ctrl+Shift+Z undo and redo.

### Clip editor

Click **Clip** in the second toolbar row (or choose *Edit clip* in a clip's right-click menu) to swap the mixer for the clip editor. It shows the selected clip's waveform:
- Drag the green (start) and red (end) markers. They snap to beats; hold Shift for free positioning.
- Set start and length numerically, transpose in semitones, and toggle reverse, loop and warp.
- *Fit tempo* sets the clip tempo so the section is a whole number of bars. *Snap to bars* rounds the section length to whole bars.

Changes to a playing clip apply straight away, and the clip stays in time.

### Arrangement

- **Arrangement Rec:** while it's on, every clip you launch is also written to its track on the REAPER timeline, so a live performance becomes an arrangement.
- **Export scenes:** lays all scenes, or a single scene from its right-click menu, one after another on the timeline, starting at the bar of the edit cursor. Each scene lasts as long as its longest clip.
- **Scene tempo:** a scene whose name contains a tempo, such as "Drop 140 BPM", sets the project tempo when launched.

### Recording

1. Arm a column with its **R** button. Pick the input in the column header's right-click menu (Record input), and turn on monitoring with **I** if you want to hear the input.
2. Choose a length in the toolbar's **Rec** box (Open, or 1 to 16 bars).
3. Click the ● in an empty slot. Recording starts at the next quantize point; if the transport is stopped, it starts after one bar of pre-roll.
4. Fixed-length recordings end by themselves. Open recordings end at the next quantize point after you click the slot again.
5. The take is trimmed, glued to a new file, loaded into the slot and starts looping straight away. The temporary item is removed from the arrangement.

Turn off *Preferences → Recording → Prompt to save/delete/rename new files*, or REAPER shows a dialog after every recording.

### MIDI controller

Click **Controller** in the toolbar, enable it, then pick a layout, an input and an output (the output drives the LEDs).

- **Launchpad (Programmer mode):** an 8x8 grid of clips, the right column launches scenes, the top arrows move the view, and the top-right button stops all clips. LEDs show clip colours; playing clips pulse green and queued clips flash.
- **Notes layouts** (top row first, or bottom row first like the APC mini): 64 consecutive notes from a first note you choose, then 8 scene notes, then Stop All.
- An orange box on the grid shows which part the controller covers.
- In REAPER's Preferences → MIDI Devices, enable the controller's input "for control messages", so the pads don't also play armed tracks.

The layout is saved in the project file (`.rpp`).

## How it works

- Clips play through SWS `CF_Preview` objects routed to each column's track.
- With bar quantization, the script uses `D_MEASUREALIGN` so clips start exactly on the bar line. Other quantize values poll the play position and correct the start offset so the clip stays in phase.
- Warp changes the playback rate to `project BPM / clip BPM` and preserves pitch.

## Roadmap

See [ROADMAP.md](ROADMAP.md).
