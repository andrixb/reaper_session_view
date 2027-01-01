#!/usr/bin/env python3
"""Writes index.xml, the ReaPack index of this repo, from the header of ReaSession.lua.

  python3 tools/make_index.py

The files are linked at the tag v<version> (e.g. v0.5.0), so push that tag along with the commit.
Only the current version is listed, as ReaPack needs no more to install or update.
"""
import datetime
import glob
import os
import re
import urllib.parse
from xml.sax.saxutils import escape

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
URL = "https://github.com/andrixb/reaper_session_view/raw/{tag}/{path}"


def header(text, tag):
    """the value of @tag: on its line, or the indented lines under it"""
    m = re.search(r"^-- @" + tag + r"[ \t]*(.*)\n((?:--   .*\n|--\n)*)", text, re.M)
    if not m:
        return ""
    if m.group(1).strip():
        return m.group(1).strip()
    return "\n".join(line[5:] if line.startswith("--   ") else "" for line in m.group(2).splitlines()).strip()


def main():
    text = open(os.path.join(REPO, "ReaSession.lua")).read()
    version, author = header(text, "version"), header(text, "author")
    tag = "v" + version
    files = [("ReaSession.lua", True)]
    files += [(os.path.basename(f), True) for f in sorted(glob.glob(os.path.join(REPO, "ReaSession - *.lua")))]
    files += [("reasession/" + os.path.basename(f), False) for f in sorted(glob.glob(os.path.join(REPO, "reasession", "*.lua")))]

    sources = []
    for path, main_action in files:
        url = escape(URL.format(tag=tag, path=urllib.parse.quote(path)))
        main_attr = ' main="main"' if main_action else ""
        sources.append(f'        <source file="{escape(path)}"{main_attr}>{url}</source>')
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    xml = f'''<?xml version="1.0" encoding="utf-8"?>
<index version="1" name="ReaSession">
  <category name="Various">
    <reapack name="ReaSession.lua" type="script" desc="{escape(header(text, 'description'))}">
      <metadata>
        <description><![CDATA[{header(text, 'about')}]]></description>
        <link rel="website">https://github.com/andrixb/reaper_session_view</link>
      </metadata>
      <version name="{version}" author="{escape(author)}" time="{now}">
        <changelog><![CDATA[{header(text, 'changelog')}]]></changelog>
{chr(10).join(sources)}
      </version>
    </reapack>
  </category>
</index>
'''
    with open(os.path.join(REPO, "index.xml"), "w") as f:
        f.write(xml)
    print(f"index.xml: version {version}, {len(files)} files, linked at tag {tag}")


if __name__ == "__main__":
    main()
