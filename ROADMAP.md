# ReaSession roadmap

Status: `[x]` done · `[~]` partly done · `[ ]` planned

## Phase 0: core session view (v0.1)

- [x] Grid of tracks and scenes
- [x] Clip playback through SWS `CF_Preview`, routed to each track
- [x] Launch quantization (none, 1/16 up to 8 bars), with bar-accurate starts via `D_MEASUREALIGN`
- [x] Follow tempo with preserved pitch, plus a clip tempo guess from the file name or length
- [x] Scene launch, track stop, stop all
- [x] Drag and drop of files, importing the selected timeline item, moving and copying clips
- [x] Mixer per track (fader, meter, mute, solo, pan)
- [x] Grid saved in the project file (`.rpp`)
- [x] Keyboard control

## Phase 1: performance features (v0.2)

- [x] Launch modes per clip: Trigger, Toggle, Gate (mouse and controller)
- [x] Quantize per clip, overriding the global setting
- [x] Follow actions (Stop, Again, Next, Previous, First, Last, Random, Other) after N bars
- [x] Undo and redo for ReaSession edits, separate from REAPER's undo
- [x] MIDI controller: Launchpad (Programmer mode) and plain note layouts, LED feedback, on-screen outline

## Phase 2: recording (v0.3)

- [x] Record into a cell at the next quantize point, fixed length or open, with a bar of count-in when stopped
- [x] The new clip plays as soon as recording ends
- [x] Arm and input-monitoring buttons per track; input picker in the track menu
- [x] MIDI recording (v0.5): the take is saved as a `.mid` file and plays through the instrument
- [ ] Check that switching from recording to playing is seamless on every setup (see known limitations)
- [ ] "Capture": put whatever played in the last N bars on a track into a cell
- [ ] Overdub on loop (MIDI)

## Phase 3: clip editing (v0.4)

- [x] Clip start, end and loop section (SWS section sources)
- [x] Reverse, transpose, "Fit tempo" and "Snap to bars"
- [x] Editor panel with draggable start and end markers that snap to beats
- [x] Editing a playing clip restarts it in time on the new section
- [x] Fade-in and fade-out per clip, when it starts and stops (v0.5)
- [x] Waveforms and notes in the cells (v0.5)
- [ ] Warp markers (non-linear stretching)

## Phase 4: MIDI clips (v0.5)

- [x] Checked: MIDI files played through `CF_Preview` reach the track's instrument
- [x] New empty MIDI clips (1 to 8 bars), editing in REAPER's MIDI editor, saved to `.mid` when the editor closes
- [x] MIDI items from the arrangement become MIDI clips

## Phase 5: arrangement integration

- [x] Performance recording: what plays is written to the arrangement, including cells already playing when it's turned on
- [x] Export scenes to the arrangement in order (all scenes, or one)
- [x] Scene tempo, from the inspector or the scene name (e.g. "Chorus 128 BPM")
- [x] Scene time signature, from the inspector or the name (e.g. "7/8") (v0.5)
- [x] Scene follow actions (v0.5)
- [x] Copy selected arrangement items to a new scene, named after the region (v0.5, Logic's "Copy to Live Loops Scene")
- [x] Copy the playing cells to a scene (v0.5)

## Phase 6: Logic Pro and ReaPertino (v0.5)

- [x] Live Loops layout: tracks in rows, scenes in columns, square cells with a centre trigger
- [x] ReaPertino colours (Dark 13 or Classic), with a built-in copy when ReaPertino is not installed
- [x] Inspector for cells, scenes and tracks; several cells edited at once
- [x] Logic 13 keys (Return, Alt+Return, Cmd+Page Down/Up, Cmd+Home, Shift+P, Ctrl+P, L and others)
- [x] Queued cells that start together
- [x] Show or hide the grid while it keeps playing (helper action, for the L key)
- [ ] Bind the helper actions in ReaPertino's keymap (needs a change in ReaPertino, or a note in its manual)
- [ ] A cell-level look check on Windows and Linux

## Phase 7: polish

- [x] Split into modules under `reasession/` (the single file had reached Lua's 200-local limit)
- [x] Zoom and wide cells
- [x] Clipboard between projects (ExtState)
- [x] Option to copy imported files into the project media folder
- [x] Launchpad Programmer mode switched by SysEx
- [x] ReaPack package (`index.xml`)
- [x] Test in a separate REAPER (`tests/smoke.py`)
- [ ] Column groups (summing groups / folder tracks)
- [ ] Resizable rows and columns one by one

## Known limitations

- Without bar quantization, a launch can be up to one screen frame (~30 ms) late; the start offset is corrected so the clip stays in time.
- Loop and repeat jumps in REAPER's transport move queued launches, but clips that are already playing keep running.
- Recording: with REAPER's "Prompt to save/delete/rename new files" on, a dialog appears after each recording.
- Recording leaves the raw take next to the finished file in the project's media folder.
- Undo covers ReaSession's own data, not track changes made from the mixer.
- With REAPER's "Stop playback at end of project" on, clips stop when the transport passes the last item (ReaSession warns and offers to turn it off).
