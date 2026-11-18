# ReaSession roadmap

Status: `[x]` done · `[~]` in progress / partial · `[ ]` planned

## Phase 0: core session view (v0.1)
- [x] Grid of columns (REAPER tracks) and scenes (rows)
- [x] Clip playback through SWS `CF_Preview`, routed to each column's track
- [x] Launch quantization (none, 1/16 up to 8 bars), with bar-accurate starts via `D_MEASUREALIGN`
- [x] Warp to project tempo with preserved pitch, plus a clip tempo guess from the file name or length
- [x] Scene launch, column stop, Stop All Clips
- [x] Drag and drop of files from Finder, importing the selected timeline item, moving and copying clips
- [x] Per-column mixer (fader, meter, mute, solo, pan)
- [x] Layout saved in the project file (`.rpp`)
- [x] Keyboard control (Space, arrows, Enter, Delete, Ctrl+C/V)

## Phase 1: performance features (v0.2)
- [x] Launch modes per clip: Trigger, Toggle, Gate (mouse and controller)
- [x] Quantize per clip, overriding the global setting
- [x] Follow actions (Stop, Again, Next, Previous, First, Last, Random, Other) after N bars
- [x] Undo and redo for ReaSession edits (Ctrl+Z, Ctrl+Shift+Z), separate from REAPER's undo
- [x] MIDI controller support
  - [x] Launchpad (Programmer mode) layout: 8x8 pads, scene buttons, arrow keys to move the view
  - [x] Plain note layouts (top row first, or bottom row first like the APC mini)
  - [x] LED feedback with clip colours, playing and queued states
  - [x] On-screen box showing which part of the grid the controller covers

## Phase 2: recording (v0.3)
- [x] Record into a slot, starting at the next quantize point (arm the column; empty slots show ●)
  - Planned approach: record-arm the column's track, set REAPER to time-selection auto-punch, and set the
    time selection to [launch point, launch point + N bars]. When recording finishes, move the new item's
    file into the slot and delete the item. Restore the record mode, arm state and time selection afterwards.
  - [x] Fixed-length recording (1 to 16 bars) or open-ended recording that a second click ends at the next quantize point
  - [x] One bar of pre-roll when recording starts with the transport stopped
  - [x] The new clip starts playing as soon as recording ends
  - [x] Arm and input-monitoring buttons per column; input picker in the column header menu
  - [ ] Check that switching from record back to play is seamless on every setup (see known limitations)
- [ ] "Capture": send whatever played in the last N bars on a track to a slot
- [ ] Overdub on loop (MIDI)

## Phase 3: clip editing
- [ ] Clip start, end and loop section (needs a section source; options: glue to a new file,
      or play through hidden items instead of `CF_Preview`)
- [ ] Fades per clip
- [ ] Clip editor view: waveform, start/end markers, transpose (`D_PITCH`)
- [ ] Waveform thumbnails in slots

## Phase 4: MIDI clips
- [ ] Check how `CF_Preview` handles MIDI sources (does MIDI reach the column track's instrument?)
- [ ] If not: play MIDI clips through looping hidden items on the column track
- [ ] Create empty MIDI clips and edit them in REAPER's MIDI editor

## Phase 5: arrangement integration
- [ ] Record what is launched into the arrangement (on the timeline, like Ableton's arrangement record)
- [ ] Export scenes to the arrangement in order
- [ ] Scene tempo and time signature (scene names like "120 BPM 4/4")
- [ ] Scene follow actions

## Phase 6: polish
- [ ] Resizable columns and rows, zoom
- [ ] Column groups
- [ ] Copying clips between projects (clipboard in ExtState)
- [ ] Option to copy imported files into the project media folder
- [ ] Launchpad SysEx to switch it into Programmer mode automatically
- [ ] Package for ReaPack (index.xml in this repo)

## Known limitations
- Without bar quantization, launches can start up to ~30 ms late (one UI frame); the start offset is corrected so the clip stays in phase.
- Repeat/loop jumps in REAPER's transport reschedule queued launches, but clips that are already playing keep running.
- Recording: if REAPER's "Prompt to save/delete/rename new files" preference is on, a dialog appears after each recording. Turn it off for seamless recording.
- Recording leaves the raw take file next to the glued file in the project's media folder (Clean current project directory removes it).
- Undo only covers ReaSession's own data, not track changes made from the mixer strip (those are REAPER's).
