#!/usr/bin/env python3
"""Runs ReaSession in a REAPER of its own and goes through its features (macOS).

  python3 tests/smoke.py            set up, start REAPER, test, stop REAPER
  python3 tests/smoke.py --keep     leave REAPER running afterwards

Every step runs Lua inside ReaSession and then lets it draw for a moment; a step fails when the
Lua fails or when ReaSession reports an error while drawing. Nothing is heard: the master is muted.
What it cannot do: press keys, click, or look at the pictures. Those need a person.
"""
import array
import math
import os
import shutil
import struct
import sys
import time
import wave

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import sandbox  # noqa: E402

FILES = os.path.join(sandbox.WORK, "files")
MEDIA = os.path.join(sandbox.WORK, "media")
failed = []


def step(name, code, wait=0.6):
    status, answer = sandbox.rs(code)
    time.sleep(wait)
    errors = sandbox.rs_errors()
    good = status == "OK" and not errors
    print(("  ok   " if good else "  FAIL ") + name + ": " + answer.strip()[:200], flush=True)
    if not good:
        failed.append(name)
        print(errors[-2000:])
        raise SystemExit(1)
    return answer.strip()


def wait_for(name, code, expected, timeout=8.0):
    """polls until the Lua returns what is expected"""
    end, answer = time.time() + timeout, None
    while time.time() < end:
        status, answer = sandbox.rs(code)
        answer = answer.strip()
        if status == "OK" and answer == expected:
            break
        time.sleep(0.1)
    check(name, answer, expected)


def check(name, value, expected):
    good = value == expected
    print(("  ok   " if good else "  FAIL ") + f"{name}: {value!r}" + ("" if good else f" (expected {expected!r})"))
    if not good:
        failed.append(name)


def make_files():
    shutil.rmtree(MEDIA, ignore_errors=True)
    os.makedirs(FILES, exist_ok=True)
    os.makedirs(MEDIA, exist_ok=True)
    rate = 48000
    sound = array.array("h", (int(8000 * math.sin(2 * math.pi * 220 * i / rate)) for i in range(rate * 4)))
    with wave.open(os.path.join(FILES, "loop 120bpm.wav"), "wb") as w:  # 2 bars at 120 BPM
        w.setparams((1, 2, rate, 0, "NONE", ""))
        w.writeframes(sound.tobytes())

    def vlq(n):
        out = [n & 0x7F]
        n >>= 7
        while n:
            out.insert(0, (n & 0x7F) | 0x80)
            n >>= 7
        return bytes(out)
    events = b""
    for i in range(4):  # four quarter notes, one bar
        events += vlq(0 if i == 0 else 60) + bytes([0x90, 60 + i, 100]) + vlq(900) + bytes([0x80, 60 + i, 0])
    events += vlq(60) + b"\xff\x2f\x00"
    with open(os.path.join(FILES, "notes.mid"), "wb") as f:
        f.write(b"MThd" + struct.pack(">IHHH", 6, 0, 1, 960) + b"MTrk" + struct.pack(">I", len(events)) + events)


def start_reasession():
    status, answer = sandbox.lua(f'''
reaper.Main_OnCommand(40859, 0) -- new project tab
reaper.SetMediaTrackInfo_Value(reaper.GetMasterTrack(0), "B_MUTE", 1)
reaper.GetSetProjectInfo_String(0, "RECORD_PATH", [[{MEDIA}]], true)
reaper.SetCurrentBPM(0, 120, false)
local path = reaper.GetResourcePath() .. "/Scripts/ReaSession/ReaSession.lua"
reaper.Main_OnCommand(reaper.AddRemoveReaScript(true, 0, path, true), 0)
return reaper.GetProjectPathEx(0)''')
    print("  project media folder:", answer)
    time.sleep(2)
    step("running", 'A.debug_force_window = true return A.look_name')


def main():
    make_files()
    sandbox.setup()
    print("starting REAPER ...")
    if not sandbox.start():
        sys.exit("REAPER did not answer")
    try:
        start_reasession()
        wav, mid = os.path.join(FILES, "loop 120bpm.wav"), os.path.join(FILES, "notes.mid")

        print("clips")
        step("three tracks", 'for i = 1, 3 do A.add_column_new_track() end return #A.state.columns')
        info = step("load audio and MIDI", f'''
A.load_files_into(1, 1, {{ [[{wav}]] }})
A.load_files_into(2, 1, {{ [[{mid}]] }})
A.load_files_into(1, 2, {{ [[{wav}]] }})
local a, m = A.state.columns[1].slots[1], A.state.columns[2].slots[1]
return string.format("%.2f %s %s %.2f %s %.2f", a.bpm, tostring(a.loop), tostring(a.warp), A.clip_bars(a), tostring(m.midi), A.clip_bars(m))''', 1.5)
        check("audio: 120 BPM, loops, follows tempo, 2 bars; MIDI: 1 bar", info, "120.00 true true 2.00 true 1.00")
        check("MIDI notes read", step("notes", 'return #A.clip_notes(A.state.columns[2].slots[1]).list'), "4")
        check("waveform peaks", step("peaks", 'return A.state.columns[1].slots[1]._peaks and A.state.columns[1].slots[1]._peaks.n or 0', 1.0), "1024")

        print("playing")
        slots = 'local a, b = A.state.columns[1]._play, A.state.columns[2]._play return tostring(a and a.slot) .. " " .. tostring(b and b.slot)'
        step("play scene 1", 'A.launch_scene(1) return "ok"', 0.1)
        wait_for("both clips play", slots, "1 1")
        step("queue cell 1/2, then retrigger cell 2/1", 'A.toggle_queue(1, 2) A.trigger_clip(2, 1, true) return "ok"', 0.1)
        wait_for("the queued cell started with it", slots, "2 1")
        step("scene 1 follows on to the next after a bar", 'A.state.scenes[1].follow = 2 A.state.scenes[1].follow_bars = 1 A.launch_scene(1) return "ok"', 0.1)
        wait_for("scene 1 first", slots, "1 1")
        wait_for("then scene 2", slots, "2 nil")
        step("stop all", 'A.state.scenes[1].follow = 1 A.stop_all_clips() return "ok"', 0.1)
        wait_for("stopped at the bar", slots, "nil nil")
        step("stop transport", 'reaper.OnStopButton() return "ok"')

        print("drawing every view")
        for layout in ("loops", "session"):
            for footer in ("none", "editor", "mixer"):
                for zoom in (1, 3, 5):
                    step(f"{layout}, {footer}, zoom {zoom}",
                         f'A.prefs.layout = "{layout}" A.prefs.footer = "{footer}" A.prefs.zoom = {zoom} '
                         f'A.prefs.wide = {str(zoom == 3).lower()} A.prefs.inspector = {str(zoom != 5).lower()} '
                         f'A.sel_cell(1, 1) return "ok"', 0.25)
        step("inspector: scene", 'A.prefs.zoom = 2 A.prefs.wide = false A.prefs.inspector = true A.sel_scene(2) return "ok"', 0.3)
        step("inspector: track", 'A.sel_track(1) return "ok"', 0.3)
        step("inspector: several cells", 'A.sel_cell(1, 1) A.sel_cell(2, 2, "extend") return #A.sel_cells()', 0.3)
        step("controller area, both ways", 'A.state.ctl.enabled = true A.state.ctl.rows_are_tracks = true return "ok"', 0.4)
        step("controller off", 'A.state.ctl.rows_are_tracks = false A.state.ctl.enabled = false A.prefs.layout = "loops" A.prefs.footer = "none" return "ok"', 0.3)

        print("editing")
        check("copy, paste, move", step("cells", '''
A.sel_cell(1, 1) A.copy_cells(A.sel_cells()) A.paste_cells(3, 3) A.move_cells({{3, 3}}, 0, 1, false)
return tostring(A.state.columns[3].slots[4] ~= nil) .. " " .. tostring(A.state.columns[3].slots[3] ~= nil)'''), "true false")
        step("wait for the undo step", 'return "ok"', 0.7)
        check("undo", step("undo", 'A.undo() return tostring(A.state.columns[3].slots[4] ~= nil)'), "false")
        check("redo", step("redo", 'A.redo() return tostring(A.state.columns[3].slots[4] ~= nil)'), "true")
        check("scenes: duplicate, move, delete, insert", step("scenes", 'A.duplicate_scene(1) A.move_scene(2, 1) A.delete_scene(3) A.insert_scene(1) return #A.state.scenes'), "9")
        check("scene time signature", step("7/8", 'A.state.scenes[3].sig_num = 7 A.state.scenes[3].sig_denom = 8 A.launch_scene(3) local n, d = reaper.TimeMap_GetTimeSigAtTime(0, reaper.GetCursorPosition() + 0.01) return n .. "/" .. d', 1.0), "7/8")
        step("take the 7/8 out again", 'A.stop_all_now() reaper.OnStopButton() A.state.scenes[3].sig_num = nil '
             'for i = reaper.CountTempoTimeSigMarkers(0) - 1, 0, -1 do reaper.DeleteTempoTimeSigMarker(0, i) end '
             'reaper.SetCurrentBPM(0, 120, false) return "ok"', 0.5)

        print("arrangement")
        # s = the first cell of column 1 that holds the whole 2-bar loop
        whole_loop = ('local s for k, c in pairs(A.state.columns[1].slots) do '
                      'if (c.start or 0) == 0 and (not s or k < s) then s = k end end ')
        info = step("selected items -> new scene", f'''
reaper.SelectAllMediaItems(0, false)
reaper.SetOnlyTrackSelected(A.column_track(A.state.columns[1]))
reaper.SetEditCurPos(0, false, false)
reaper.InsertMedia([[{wav}]], 0)
local it = reaper.GetSelectedMediaItem(0, 0)
reaper.SetMediaItemInfo_Value(it, "D_POSITION", 8)
reaper.SetMediaItemInfo_Value(it, "D_LENGTH", 2)
reaper.SetMediaItemTakeInfo_Value(reaper.GetActiveTake(it), "D_STARTOFFS", 1)
reaper.InsertTrackAtIndex(reaper.CountTracks(0), true)
local mi = reaper.CreateNewMIDIItemInProj(reaper.GetTrack(0, reaper.CountTracks(0) - 1), 8, 10, false)
local mt = reaper.GetActiveTake(mi)
reaper.MIDI_InsertNote(mt, false, false, 0, 480, 0, 67, 100, false)
reaper.MIDI_Sort(mt)
reaper.SetMediaItemSelected(it, true)
reaper.SetMediaItemSelected(mi, true)
reaper.AddProjectMarker2(0, true, 7.5, 12, "Chorus", -1, 0)
local at, err = A.copy_selection_to_scene()
local a, m = A.state.columns[1].slots[at], A.state.columns[#A.state.columns].slots[at]
return string.format("%s %d %.2f %.2f %s", A.state.scenes[at].name, #A.state.columns, a.start, a.length, tostring(m and m.midi))''', 1.0)
        check("scene named after the region, new row for the MIDI track, audio keeps its part", info, "Chorus 4 1.00 2.00 true")
        check("one pass into the arrangement", step("clip", whole_loop + 'reaper.SetEditCurPos(20, false, false) local it = A.clip_to_arrangement(1, s) return string.format("%.2f", reaper.GetMediaItemInfo_Value(it, "D_LENGTH"))'), "4.00")
        step("performance recording", whole_loop + 'reaper.SetEditCurPos(0, false, false) A.set_arr_rec(true) A.launch_scene(s) return "ok"', 3.5)
        check("items written when it stops", step("stop it", 'local n = reaper.CountMediaItems(0) A.set_arr_rec(false) local d = reaper.CountMediaItems(0) - n A.stop_all_now() reaper.OnStopButton() return tostring(d > 0)'), "true")

        print("MIDI editing and recording")
        step("new MIDI clip opens the MIDI editor", 'A.new_midi_clip(3, 1, 2) return tostring(reaper.MIDIEditor_GetActive() ~= nil)', 1.5)
        check("notes written back", step("done", '''
local take = reaper.GetActiveTake(A.midi_edit.item)
reaper.MIDI_InsertNote(take, false, false, 0, 240, 0, 48, 90, false)
reaper.MIDI_InsertNote(take, false, false, 1920, 2400, 0, 55, 90, false)
reaper.MIDI_Sort(take)
A.finish_midi_edit()
return #A.clip_notes(A.state.columns[3].slots[1]).list'''), "2")
        step("edit it again", 'A.edit_midi_clip(3, 1) return "ok"', 1.5)
        step("add a note, close the MIDI editor", '''
local ed = reaper.MIDIEditor_GetActive()
reaper.MIDI_InsertNote(reaper.MIDIEditor_GetTake(ed), false, false, 960, 1200, 0, 60, 90, false)
reaper.MIDIEditor_OnCommand(ed, 2)
return "ok"''', 2.0)
        check("closing the editor finished the edit", step("state", 'return tostring(A.midi_edit) .. " " .. #A.clip_notes(A.state.columns[3].slots[1]).list'), "nil 3")
        step("record 1 bar of MIDI into a cell", '''
local tr = A.column_track(A.state.columns[3])
reaper.SetMediaTrackInfo_Value(tr, "I_RECINPUT", 4096 + 63 * 32)
reaper.SetMediaTrackInfo_Value(tr, "I_RECMODE", 0)
A._t_items = reaper.CountTrackMediaItems(tr)
A.state.rec_len = 2 -- 1 bar
reaper.SetEditCurPos(0, false, false)
A.start_record(3, 6)
return "ok"''', 5.5)
        check("recorded clip plays, items removed, arm restored", step("state", '''
local col = A.state.columns[3]
return tostring(col.slots[6] and col.slots[6].midi) .. " " .. tostring(col._play and col._play.slot) .. " " ..
  tostring(reaper.CountTrackMediaItems(A.column_track(col)) == A._t_items) .. " " ..
  reaper.GetMediaTrackInfo_Value(A.column_track(col), "I_RECARM")'''), "true 6 true 0.0")
        step("stop", 'A.stop_all_now() reaper.OnStopButton() return "ok"')

        print("hiding")
        step("hide (as the helper action does)", '''
local helper = reaper.GetResourcePath() .. "/Scripts/ReaSession/ReaSession - Show or hide the grid.lua"
reaper.SetExtState("ReaSession", "toggle_cmd", tostring(reaper.AddRemoveReaScript(true, 0, helper, true)), false)
A.hide()
return tostring(A.hidden)''', 1.0)
        check("still running while hidden", step("state", 'return tostring(A.hidden)'), "true")
        step("show", 'A.show() A.debug_force_window = true return tostring(A.hidden)', 1.0)
    finally:
        if "--keep" not in sys.argv:
            sandbox.stop()
    print()
    print("FAILED: " + ", ".join(failed) if failed else "all good")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
