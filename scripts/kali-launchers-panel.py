#!/usr/bin/env python3
"""Plan or apply the XFCE panel launcher pin for the Kali launchers.

usage: kali-launchers-panel.py PANEL_XML GUEST_HOME plan|apply

Makes "kali-terminal.desktop" the first item and
"android-root-terminal.desktop" the second item of an xfce4-panel launcher
plugin. Uses an existing launcher plugin when there is one; otherwise adds a
new launcher plugin at the start of panel 1. Existing launcher items are kept
after the two new ones. Prints PANEL_CHANGED=yes|no.
"""
import os
import shutil
import sys
import xml.etree.ElementTree as ET

KALI = "kali-terminal.desktop"
ROOT = "android-root-terminal.desktop"

LAUNCHER_ENTRY = """[Desktop Entry]
Version=1.0
Type=Application
Name={name}
Comment={comment}
Exec={exec_}
Icon={icon}
Terminal=false
StartupNotify=true
"""

ENTRIES = {
    KALI: LAUNCHER_ENTRY.format(
        name="Kali Terminal",
        comment="Open an interactive Kali login shell in xfce4-terminal",
        exec_="/root/.local/bin/kali-terminal-launch",
        icon="utilities-terminal",
    ),
    ROOT: LAUNCHER_ENTRY.format(
        name="Android Root Terminal (not Kali)",
        comment="Open a real Android root shell through KernelSU or DISU",
        exec_="/root/.local/bin/android-root-terminal",
        icon="dialog-warning",
    ),
}


def prop(parent, name):
    for child in parent.findall("property"):
        if child.get("name") == name:
            return child
    return None


def ensure_prop(parent, name, ptype):
    found = prop(parent, name)
    if found is None:
        found = ET.SubElement(parent, "property", {"name": name, "type": ptype})
    return found


def main():
    if len(sys.argv) != 4 or sys.argv[3] not in ("plan", "apply"):
        print(__doc__, file=sys.stderr)
        return 64
    xml_path, ghome, mode = sys.argv[1], sys.argv[2], sys.argv[3]
    changed = False
    notes = []

    if not os.path.exists(xml_path):
        # Do not invent a panel layout: a fresh file holding only a launcher
        # would replace XFCE's default panel (menu, window buttons, clock).
        print("panel: no panel config at " + xml_path)
        print("panel: start the desktop once in the 'full' profile so XFCE writes its default panel, then re-run")
        print("PANEL_CHANGED=skipped")
        return 0
    tree = ET.parse(xml_path)
    root = tree.getroot()

    plugins = ensure_prop(root, "plugins", "empty")
    launcher = None
    used_ids = []
    for p in plugins.findall("property"):
        name = p.get("name", "")
        if name.startswith("plugin-") and name[7:].isdigit():
            used_ids.append(int(name[7:]))
            if p.get("value") == "launcher" and launcher is None:
                launcher = p

    if launcher is None:
        new_id = max(used_ids + [0]) + 1
        launcher = ET.SubElement(
            plugins, "property",
            {"name": "plugin-%d" % new_id, "type": "string", "value": "launcher"},
        )
        panels = ensure_prop(root, "panels", "array")
        panel1 = ensure_prop(panels, "panel-1", "empty")
        ids = ensure_prop(panel1, "plugin-ids", "array")
        first = ET.Element("value", {"type": "int", "value": str(new_id)})
        ids.insert(0, first)
        changed = True
        notes.append("no launcher plugin found; will add plugin-%d at the start of panel 1" % new_id)
    plugin_id = int(launcher.get("name")[7:])

    items = ensure_prop(launcher, "items", "array")
    current = [v.get("value") for v in items.findall("value")]
    rest = [v for v in current if v not in (KALI, ROOT) and v]
    wanted = [KALI, ROOT] + rest
    if current != wanted:
        for v in list(items.findall("value")):
            items.remove(v)
        for name in wanted:
            ET.SubElement(items, "value", {"type": "string", "value": name})
        changed = True
        notes.append("launcher plugin-%d items: %s -> %s" % (plugin_id, current, wanted))
    else:
        notes.append("launcher plugin-%d items already pinned: %s" % (plugin_id, current))

    launcher_dir = os.path.join(ghome, ".config", "xfce4", "panel", "launcher-%d" % plugin_id)
    file_writes = []
    for name, content in ENTRIES.items():
        path = os.path.join(launcher_dir, name)
        old = None
        if os.path.exists(path):
            with open(path, encoding="utf-8") as fh:
                old = fh.read()
        if old != content:
            file_writes.append((path, content))
    if file_writes:
        changed = True
        for path, _ in file_writes:
            notes.append("will write " + path)

    for n in notes:
        print("panel: " + n)

    if mode == "apply" and changed:
        os.makedirs(os.path.dirname(xml_path), exist_ok=True)
        tmp = xml_path + ".kali-launchers.tmp"
        tree.write(tmp, encoding="UTF-8", xml_declaration=True)
        os.replace(tmp, xml_path)
        os.makedirs(launcher_dir, exist_ok=True)
        for path, content in file_writes:
            with open(path, "w", encoding="utf-8") as fh:
                fh.write(content)
    print("PANEL_CHANGED=" + ("yes" if changed else "no"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
