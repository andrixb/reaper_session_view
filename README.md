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
- Keys: Space plays and stops, the arrow keys move the selection, Enter launches, Delete removes a clip, Ctrl+C/V copy and paste.

The layout is saved in the project file (`.rpp`).

## How it works

- Clips play through SWS `CF_Preview` objects routed to each column's track.
- With bar quantization, the script uses `D_MEASUREALIGN` so clips start exactly on the bar line. Other quantize values poll the play position and correct the start offset so the clip stays in phase.
- Warp changes the playback rate to `project BPM / clip BPM` and preserves pitch.

## Roadmap

- Record into slots
- MIDI clips
- MIDI or OSC controller support (e.g. a Launchpad-style grid)
- Clip start and end points, and loop sections
- Follow actions
