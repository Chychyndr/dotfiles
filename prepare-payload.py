"""Rebuild the reviewed local payload from the two original December 3 backups.

No backup contents are sent to GitHub. All 114 output files must match the
reviewed package's aggregate SHA-256 before the destination is created.
Python standard library only.
"""
import argparse
import hashlib
import json
import ntpath
import os
from pathlib import Path
import tempfile
import zipfile
import shutil
import fnmatch
from contextlib import ExitStack

NAMES = ("20261203-211135-a46f4e79", "20261203-213929-cc9aee35")
EXPECTED = "8b0205941983188a3c7bed6acb4e24b0779f03679fb0980d928afc790f81de03"
JOBS = """
apps/audacity/audacity.cfg|T|0:341
apps/audacity/pluginsettings.cfg|T|0:1
apps/betterdiscord/data/stable/settings.json|J|0:57
apps/discord/settings.json|J|0:27
apps/everything/Everything.ini|T|0:84,85:567,568:584,585:586,587:889,890:934,935:987,993:1002,1004:1032,1033:1042,1044:1053,1055:1092,1111:1400,1406:1408,1472:1526,1529:2767,2768:2780,2781:2817,2818:2835,2839:2897,2898:2957,2958:3014,3015:3064,3074:3079,3080:3104,3106:3148,3149:3237,3238:3646
apps/fork/persistence/settings.json|J|0:1,2:4,5:6,7:10,11:13
apps/keeweb/Preferences|J|0:8
apps/keeweb/window-position.json|J|0:8
apps/liner/Preferences|J|0:1,6:13
apps/liner/overlay-settings.json|J|0:10
apps/losslesscut/Preferences|J|0:8
apps/losslesscut/config.json|J|0:5,8:346
apps/nvidia/overrides.json|J|0:5
apps/nvidia/storage.json|J|0:11
apps/obs/basic/scenes/Untitled.json|J|0:388,390:412
apps/obs/global.ini|T|0:25
apps/obs/profiles/Untitled/basic.ini|T|0:111
apps/obs/profiles/Untitled/streamEncoder.json|J|0:1
apps/obs/user.ini|T|0:74
apps/opencode-desktop/Preferences|J|0:8
apps/opencode-desktop/opencode.settings|J|0:2,5:8
apps/powertoys/AdvancedPaste/settings.json|J|0:134
apps/powertoys/AlwaysOnTop/settings.json|J|0:66
apps/powertoys/Awake/settings.json|J|0:12
apps/powertoys/ColorPicker/settings.json|J|0:26,28:101
apps/powertoys/FancyZones/settings.json|J|0:42,45:126
apps/powertoys/File Locksmith/file-locksmith-settings.json|J|0:3
apps/powertoys/Image Resizer/image-resizer-settings.json|J|0:1
apps/powertoys/Keyboard Manager/settings.json|J|0:31
apps/powertoys/Peek/settings.json|J|0:37
apps/powertoys/PowerRename/power-rename-settings.json|J|0:8
apps/powertoys/PowerToys Run/settings.json|J|0:45,46:85
apps/powertoys/Shortcut Guide/settings.json|J|0:34
apps/powertoys/TextExtractor/settings.json|J|0:23
apps/powertoys/settings.json|J|0:1,2:69
apps/prism/prismlauncher.cfg|T|0:49,50:87,93:114
apps/qbittorrent/categories.json|J|0:1
apps/qbittorrent/qBittorrent.ini|T|0:39,40:41,42:44,45:48
apps/qbittorrent/watched_folders.json|J|0:1
apps/sharex/HotkeysConfig.json|J|0:137
apps/tgwsproxy/config.json|J|0:1,5:6,7:11,14:17,21:23
apps/vlc/vlc-qt-interface.ini|T|0:24
apps/vlc/vlcrc|T|0:1180,1181:1528,1529:1547,1548:1568,1569:1647,1648:1650,1651:1680,1681:3354,3355:3489,3490:3714,3715:3980,3981:4354,4355:4357,4358:4540,4541:5316
apps/windhawk/UIData/user-data/User/settings.json|J|0:1,2:12,13:35
browsers/firefox/user.js|T|106:107,108:109,110:111,118:129,433:435
browsers/zen/user.js|T|83:85,87:95,349:350,381:382
windhawk/settings.reg|R|0:1,17:20,29:34,43:45,54:61,70:75,84:93,102:113,122:128,137:152,161:175,184:195,204:210,219:229,238:247,307:312,371:373,385:389,391:393,395:418
"""
MODS = """
alt-tab-delayer 1.2.0
dark-menus 1.4.2
explorer-context-menu-classic 1.0.2
explorer-details-better-file-sizes 1.6
file-explorer-remove-suffixes 1.1.1
icon-resource-redirect 1.3
slick-window-arrangement 1.0.2
taskbar-auto-hide-when-maximized 1.2.6
taskbar-dock-animation 1.9.2
taskbar-tray-system-icon-tweaks 1.3.2
windows-11-file-explorer-styler 1.7.2
windows-11-notification-center-styler 1.8
windows-11-start-menu-styler 1.8
windows-11-taskbar-styler 1.11.2
"""
ROOTS = {
    "audacity": ("Audacity", r"%APPDATA%\audacity"),
    "betterdiscord": ("BetterDiscord", r"%APPDATA%\BetterDiscord"),
    "discord": ("Discord", r"%APPDATA%\discord"),
    "everything": ("Everything", r"%APPDATA%\Everything"),
    "fork": ("Fork", r"%APPDATA%\Fork"),
    "helium": ("Helium", r"%LOCALAPPDATA%\imput\Helium\User Data"),
    "keeweb": ("KeeWeb", r"%APPDATA%\KeeWeb"),
    "liner": ("Liner", r"%APPDATA%\@liner\client"),
    "losslesscut": ("LosslessCut", r"%APPDATA%\LosslessCut"),
    "nvidia": ("NVIDIA App / Control Panel", r"%LOCALAPPDATA%\NVIDIA Corporation\NVIDIA App"),
    "obs": ("OBS Studio", r"%APPDATA%\obs-studio"),
    "opencode-desktop": ("OpenCode", r"%APPDATA%\ai.opencode.desktop"),
    "powertoys": ("PowerToys", r"%LOCALAPPDATA%\Microsoft\PowerToys"),
    "prism": ("Prism Launcher", r"%APPDATA%\PrismLauncher"),
    "qbittorrent": ("qBittorrent", r"%APPDATA%\qBittorrent"),
    "sharex": ("ShareX", r"%DOCUMENTS%\ShareX"),
    "terminal": ("Windows Terminal", r"%LOCALAPPDATA%\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState"),
    "tgwsproxy": ("TgWsProxy", r"%APPDATA%\TgWsProxy"),
    "vlc": ("VLC", r"%APPDATA%\vlc"),
    "vscode": ("VS Code", r"%APPDATA%\Code\User"),
    "windhawk": ("Windhawk", r"%PROGRAMDATA%\Windhawk"),
}
def dump(obj):
    return (json.dumps(obj, ensure_ascii=False, indent=2) + "\n").encode("utf-8")

def sha(data):
    return hashlib.sha256(data).hexdigest()

def select(data, mode, operations):
    text = data.decode("utf-16" if mode == "R" else "utf-8-sig")
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    if mode == "J":
        text = dump(json.loads(text)).decode("utf-8")
    lines = text.splitlines(keepends=True)
    parts = []
    for op in operations:
        if isinstance(op, str):
            parts.append(op)
        else:
            start, end = op
            if end > len(lines):
                raise ValueError("Original backup does not match the reviewed snapshot")
            parts.append("".join(lines[start:end]))
    result = "".join(parts)
    if mode == "R":
        return result.replace("\n", "\r\n").encode("utf-16")
    return result.encode("utf-8")

def ranges(text):
    return [tuple(map(int, x.split(":"))) for x in text.split(",")]

def aggregate(data):
    h = hashlib.sha256()
    for path, content in sorted(data.items()):
        h.update(path.encode("utf-8"))
        h.update(b"\0")
        h.update(hashlib.sha256(content).digest())
    return h.hexdigest()

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--input", type=Path, nargs=2, metavar=("ORIGINAL", "SUPPLEMENT"))
    parser.add_argument("--output", type=Path, default=Path(os.environ.get("LOCALAPPDATA", ".")) / "dotfiles-payload")
    args = parser.parse_args()
    base = Path(os.environ.get("LOCALAPPDATA", ".")) / "dotfiles-backup"
    search = (base, Path.home() / "Downloads", Path.home() / "Desktop", Path.home())
    inputs = args.input
    if not inputs:
        inputs = []
        for name in NAMES:
            found = next((p for parent in search for p in (parent / name, parent / (name + ".zip")) if p.exists()), None)
            if found is None:
                parser.error("Backup not found: " + name + ". Use --input with the two folders or ZIPs.")
            inputs.append(found)
    output = args.output.resolve()
    # Do not overwrite any existing payload or original backup.
    if any(output == p.resolve() or output in p.resolve().parents or p.resolve() in output.parents for p in inputs):
        parser.error("Output must be outside original backups.")
    with ExitStack() as stack:
        sources = {}
        for path in inputs:
            print("Reading", path)
            if path.is_dir():
                for p in path.rglob("*"):
                    if p.is_file():
                        sources[p.relative_to(path).as_posix()] = (p.read_bytes, ())
            else:
                z = stack.enter_context(zipfile.ZipFile(path))
                for n in z.namelist():
                    n2 = n.replace("\\", "/")
                    if n2.endswith("/"):
                        continue
                    first, _, tail = n2.partition("/")
                    relative = tail if first in NAMES else n2
                    sources[relative] = (z.read, (n,))
        def read(pattern):
            if pattern in sources:
                keys = [pattern]
            else:
                keys = [k for k in sources if fnmatch.fnmatchcase(k, pattern)]
            if len(keys) != 1:
                raise ValueError("Missing or ambiguous source: " + pattern)
            fn, params = sources[keys[0]]
            return fn(*params)

        data = {}
        for line in JOBS.strip().splitlines():
            dest, mode, spans = line.split("|")
            source = dest
            if dest.startswith("browsers/"):
                browser = dest.split("/")[1]
                source = f"apps/{browser}/profiles/*/prefs.js"
            elif dest == "windhawk/settings.reg":
                source = "apps/windhawk/HKLM.reg"
            data[dest] = select(read(source), mode, ranges(spans))

        for path in (
            "apps/betterdiscord/data/stable/custom.css",
            "apps/terminal/settings.json",
            "apps/uv/tools.json",
            "apps/vscode/extensions.json",
            "apps/vscode/settings.json",
            "windows/audio-devices.json",
            "windows/default-apps.json",
            "windows/display.json",
            "windows/fonts.json",
        ):
            data[path] = read(path)
        data["apps/vscode/keybindings.json"] = read("apps/vscode/profiles/*/keybindings.json")
        data["apps/uv/python.json"] = dump(["3.13.13", "3.12.10", "3.11.15"])
        data["apps/helium/Default/Preferences"] = select(
            read("apps/helium/Default/Preferences"), "J",
            [(0, 1), (119, 126),
             '  "vertical_tabs": {\n    "collapsed_state": false,\n    "uncollapsed_width": 200\n  },\n  "toolbar": {\n    "pinned_cast_migration_complete": true,\n    "pinned_chrome_labs_migration_complete": true\n',
             (134, 137), (289, 296),
             '  "accessibility": {\n    "captions": {\n      "headless_caption_enabled": false\n    }\n',
             (381, 383)])
        data["apps/sharex/ApplicationConfig.json"] = select(
            read("apps/sharex/ApplicationConfig.json"), "J",
            [(0,343), '      "ColorPickerOptions": {},\n', *ranges("346:456,457:461,462:463,464:466,468:721,724:912,950:966,973:986,987:990,991:992,993:1023")])
        for browser in ("firefox", "zen"):
            raw = json.loads(read(f"apps/{browser}/profiles/*/extensions.json").decode("utf-8-sig"))
            data[f"browsers/{browser}/extensions.json"] = dump([
                {k: a.get(k) for k in ("id", "version", "active")}
                for a in raw["addons"] if a.get("type") == "extension" and a.get("location") == "app-profile"
            ])
        mods = [dict(id=id_, version=version, disabled=False) for id_, version in (line.split() for line in MODS.strip().splitlines())]
        data["windhawk/mods.json"] = dump(mods)
        for mod in mods:
            path = "apps/windhawk/ModsSource/" + mod["id"] + ".wh.cpp"
            data[path] = read(path)
        prefix = "apps/windhawk/Engine/ModsWritable/mod-storage/"
        for theme in ("All White Icons", "Big Sur DarkMode", "Blanked DarkMode"):
            for name in ("imageres.dll", "imagesp1.dll", "shell32.dll", "zipfldr.dll"):
                path = prefix + "icon-resource-redirect/" + theme + "/Windhawk Resources/" + name
                data[path] = read(path)
            path = prefix + "icon-resource-redirect/" + theme + "/theme.ini"
            data[path] = read(path)
        for path in (
            prefix + "icon-resource-redirect/Big Sur DarkMode/Extra/Preview.png",
            prefix + "windows-11-start-menu-styler/images/1624356fa7ce6c3e.png",
        ):
            data[path] = read(path)
        cursor_map = json.loads(read("windows/cursor-map.json").decode("utf-8-sig"))
        cursors = [dict(role=v["role"], file=ntpath.basename(v["backup"])) for v in cursor_map]
        data["windows/cursor-map.json"] = dump(cursors)
        for cursor in cursors:
            path = f'assets/cursors/{cursor["role"]}/{cursor["file"]}'
            data[path] = read(path)

        manifest = []
        for path, content in sorted(data.items()):
            if path.startswith("assets/cursors/"):
                app, section = "Windows", "Windows"
                dest = r"%LOCALAPPDATA%\dotfiles-assets\cursors" + "\\" + path.rsplit("/", 1)[-1]
                mode = "copy"
            elif path.startswith("apps/"):
                _, slug, tail = path.split("/", 2)
                if slug not in ROOTS or path == "apps/vscode/extensions.json":
                    continue
                app, root = ROOTS[slug]
                section = "WindhawkSources" if slug == "windhawk" and tail.startswith("ModsSource/") else "Windhawk" if slug == "windhawk" else "Apps"
                if slug == "obs" and tail.startswith("profiles/"):
                    tail = "basic/" + tail
                dest = root + "\\" + tail.replace("/", "\\")
                mode = "merge-json" if path.endswith((".json", "/Preferences", "opencode.settings")) and path not in (
                    "apps/terminal/settings.json", "apps/vscode/settings.json", "apps/vscode/keybindings.json"
                ) else "copy"
            else:
                continue
            manifest.append(dict(app=app, section=section, source=path, destination=dest, mode=mode, sha256=sha(content)))
        data["manifest.json"] = dump(dict(schemaVersion=1, files=manifest))
        data["processing.json"] = dump({
            "sourceFiles": 447, "payloadFiles": 114, "copyActions": 98,
            "redactedKeysOrLines": {"Everything": 136, "Fork": 4, "LosslessCut": 1, "OBS Studio": 3, "OpenCode": 1, "PowerToys": 5, "Prism Launcher": 7, "qBittorrent": 3, "ShareX": 23, "VLC": 14, "Windhawk": 2},
            "explicitlyOmitted": {"Git": 1, "GitHub CLI": 1, "PowerShell 7": 1, "Windhawk": 1, "Windows": 73},
            "note": "Local-only. Original archives retained. Automatic filtering cannot establish absence of all private data. No fonts, auth databases, session data, raw browser profiles, executable extension packages, Steam account config or unreviewed registry exports included."
        })
        digest = aggregate(data)
        if len(data) != 114 or len(manifest) != 98 or digest != EXPECTED:
            raise ValueError(f"Payload mismatch: {len(data)} files, {len(manifest)} entries, SHA-256 {digest}. Nothing written.")
        # Stage verified files before touching the destination. Never replace a nonempty directory.
        if output.exists() and (not output.is_dir() or any(output.iterdir())):
            raise FileExistsError(f"Output already exists and is not empty: {output}. Choose --output.")
        output.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
            stage = Path(tmp) / "payload"
            stage.mkdir()
            for relative, content in data.items():
                file = stage / relative
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(content)
            if output.exists():
                output.rmdir()
            shutil.move(str(stage), str(output))
    print("Verified 114 files:", output)
    print("No settings changed. No files uploaded.")

if __name__ == "__main__":
    main()
