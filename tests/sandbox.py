#!/usr/bin/env python3
"""A REAPER of its own for testing ReaSession (macOS). Your REAPER settings are never touched.

  python3 tests/sandbox.py setup     make tests/.sandbox/resource (copies SWS, ReaImGui, and
                                     ReaPertino if you have it, from your REAPER)
  python3 tests/sandbox.py start     start REAPER with that folder
  python3 tests/sandbox.py lua CODE  run Lua inside REAPER and print what it returns
  python3 tests/sandbox.py stop

tests/smoke.py uses it. How it talks to REAPER: Scripts/__startup.lua in the sandbox runs Lua
files it finds (cmd.lua). ReaSession itself runs Lua files too (rs_cmd.lua) when it is started
with REASESSION_DEBUG set, which start does; errors of ReaSession go to rs_err.txt.
"""
import glob
import os
import shutil
import signal
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
WORK = os.path.join(HERE, ".sandbox")
RES = os.path.join(WORK, "resource")
REAL = os.environ.get("REAPER_RESOURCE", os.path.expanduser("~/Library/Application Support/REAPER"))
PROGRAM = os.environ.get("REAPER_APP", "/Applications/REAPER.app/Contents/MacOS/REAPER")
PIDFILE = os.path.join(WORK, "reaper.pid")
LOG = os.path.join(WORK, "log.txt")

BRIDGE = r'''
local out = os.getenv("RP_OUT")
local function answer(ok, result)
  local file = io.open(out .. "/res.tmp", "w")
  file:write(ok and "OK\n" or "ERR\n", tostring(result))
  file:close()
  os.rename(out .. "/res.tmp", out .. "/res.txt")
end
local function loop()
  local file = io.open(out .. "/cmd.lua")
  if file then
    local code = file:read("a")
    file:close()
    os.remove(out .. "/cmd.lua")
    local run, message = load(code, "cmd")
    if run then answer(xpcall(run, debug.traceback)) else answer(false, message) end
  end
  reaper.defer(loop)
end
loop()
'''

INI = """[REAPER]
loadlastproj=19
newprojdo=0
splash=0
verchk=0
wnd_x=40
wnd_y=40
wnd_w=1500
wnd_h=950
wnd_state=0
promptendrec=0
stopprojlen=0
{theme}
{audio}
"""


def audio_settings():
    """the audio device of your REAPER: without one REAPER stops at a message box on start"""
    try:
        lines = open(REAL + "/reaper.ini", errors="replace").read().splitlines()
    except OSError:
        return ""
    return "\n".join(line for line in lines if line.startswith("coreaudio"))


def setup():
    shutil.rmtree(RES, ignore_errors=True)
    for sub in ("Scripts", "UserPlugins", "ColorThemes"):
        os.makedirs(os.path.join(RES, sub), exist_ok=True)
    plugins = glob.glob(REAL + "/UserPlugins/reaper_imgui*") + glob.glob(REAL + "/UserPlugins/reaper_sws*")
    if len(plugins) < 2:
        sys.exit("ReaImGui and SWS must be installed in your REAPER first")
    for f in plugins:
        shutil.copy(f, RES + "/UserPlugins/")
    api = REAL + "/Scripts/ReaTeam Extensions/API"
    if os.path.isdir(api):
        shutil.copytree(api, RES + "/Scripts/ReaTeam Extensions/API")
    # plugin lists, so REAPER does not scan every plug-in on its first start
    for f in glob.glob(REAL + "/reaper-vstplugins*.ini") + glob.glob(REAL + "/reaper-auplugins*.ini") + \
            glob.glob(REAL + "/reaper-clap*.ini"):
        shutil.copy(f, RES)
    theme = ""
    if os.path.isdir(REAL + "/Scripts/ReaPertino"):
        shutil.copytree(REAL + "/Scripts/ReaPertino", RES + "/Scripts/ReaPertino")
        for t in glob.glob(REAL + "/ColorThemes/ReaPertino*.ReaperThemeZip"):
            shutil.copy(t, RES + "/ColorThemes/")
            theme = "lastthemefn5=" + RES + "/ColorThemes/" + os.path.basename(t)
    with open(RES + "/reaper.ini", "w") as f:
        f.write(INI.format(theme=theme, audio=audio_settings()))
    with open(RES + "/Scripts/__startup.lua", "w") as f:
        f.write(BRIDGE)
    # the scripts only: a link to the whole repo would loop, as the sandbox is inside it
    os.makedirs(RES + "/Scripts/ReaSession")
    for name in ["reasession"] + [f for f in os.listdir(REPO) if f.endswith(".lua")]:
        os.symlink(os.path.join(REPO, name), os.path.join(RES, "Scripts/ReaSession", name))
    print("ready:", RES)


def start():
    env = dict(os.environ, RP_OUT=RES, REASESSION_DEBUG=RES)
    p = subprocess.Popen([PROGRAM, "-newinst", "-cfgfile", RES + "/reaper.ini", "-nosplash"], cwd=RES, env=env,
                         stdout=open(LOG, "ab"), stderr=subprocess.STDOUT, start_new_session=True)
    with open(PIDFILE, "w") as f:
        f.write(str(p.pid))
    # wait until the bridge answers
    for _ in range(120):
        time.sleep(0.5)
        status, _ = lua("return 1", 1)
        if status == "OK":
            return True
    return False


def _ask(cmd_name, res_name, code, timeout):
    res = os.path.join(RES, res_name)
    if os.path.exists(res):
        os.remove(res)
    tmp = os.path.join(RES, cmd_name + ".tmp")
    with open(tmp, "w") as f:
        f.write(code)
    os.replace(tmp, os.path.join(RES, cmd_name))
    end = time.time() + timeout
    while time.time() < end:
        if os.path.exists(res):
            time.sleep(0.05)
            status, _, answer = open(res).read().partition("\n")
            return status, answer
        time.sleep(0.05)
    return "TIMEOUT", ""


def lua(code, timeout=30):
    """Lua inside REAPER"""
    return _ask("cmd.lua", "res.txt", code, timeout)


def rs(code, timeout=15):
    """Lua inside the running ReaSession, with its table as `A`"""
    return _ask("rs_cmd.lua", "rs_res.txt", code, timeout)


def rs_errors():
    path = os.path.join(RES, "rs_err.txt")
    return open(path).read() if os.path.exists(path) else ""


def stop():
    try:
        pid = int(open(PIDFILE).read())
    except (OSError, ValueError):
        return
    try:
        os.kill(pid, signal.SIGTERM)
        time.sleep(2)
        os.kill(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass


if __name__ == "__main__":
    what = sys.argv[1] if len(sys.argv) > 1 else ""
    if what == "setup":
        setup()
    elif what == "start":
        print("started" if start() else "no answer from REAPER")
    elif what == "lua":
        print(*lua(sys.argv[2]), sep="\n")
    elif what == "stop":
        stop()
    else:
        print(__doc__)
