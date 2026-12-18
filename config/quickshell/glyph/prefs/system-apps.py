"""Read and change the desktop's MIME defaults through GIO."""

import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys

from gi.repository import Gio, GLib


# The first type is the one a linked Glyph shortcut follows.
TYPES = {
    "browser": ("x-scheme-handler/https", "x-scheme-handler/http", "text/html", "application/xhtml+xml"),
    "files": ("inode/directory",),
    "editor": ("text/plain",),
    "mail": ("x-scheme-handler/mailto",),
    "pdf": ("application/pdf",),
    "images": ("image/jpeg", "image/png", "image/gif", "image/webp"),
    "video": ("video/mp4", "video/x-matroska", "video/webm"),
    "mediaAudio": ("audio/mpeg", "audio/flac", "audio/x-wav"),
}


def candidates(types):
    """Offer apps that can open every type in a group."""
    groups = [
        {app.get_id(): app for app in Gio.AppInfo.get_recommended_for_type(mime) if app.get_id()}
        for mime in types
    ]
    shared = set(groups[0]).intersection(*groups[1:])
    return {app_id: groups[0][app_id] for app_id in shared}


def describe(app):
    icon = app.get_icon()
    if isinstance(icon, Gio.ThemedIcon):
        icon_name = next(iter(icon.get_names()), "")
    elif isinstance(icon, Gio.FileIcon):
        icon_name = icon.get_file().get_path() or ""
    else:
        icon_name = ""
    return {
        "id": app.get_id(),
        "name": app.get_display_name(),
        "icon": icon_name,
    }


def defaults(types):
    return [Gio.AppInfo.get_default_for_type(mime, False) for mime in types]


def snapshot():
    roles = {}
    for role, types in TYPES.items():
        current = defaults(types)
        current_ids = {app.get_id() if app else None for app in current}
        roles[role] = {
            "primary": describe(current[0]) if current[0] else None,
            "mixed": len(current_ids) > 1,
            "choices": [
                describe(app) for app_id, app in candidates(types).items()
                if app.should_show() or app_id in current_ids
            ],
        }
    return roles


def set_default(role, app_id):
    types = TYPES[role]
    app = candidates(types).get(app_id)
    if not app:
        return "This app can't open every file type in this group."
    for mime in types:
        app.set_as_default_for_type(mime)
    matched = sum(current is not None and current.get_id() == app_id for current in defaults(types))
    if matched != len(types):
        return f"Desktop overrides · {matched}/{len(types)} types applied"
    return ""


def terminal_command():
    state = os.environ.get("XDG_STATE_HOME") or str(Path.home() / ".local/state")
    choice = Path(state) / "rice" / "glyph-apps" / "terminal"
    try:
        term_id = choice.read_text(encoding="utf-8").splitlines()[0].strip()
    except (OSError, IndexError):
        term_id = ""
    if term_id and term_id != "/system":
        info = Gio.DesktopAppInfo.new(term_id if term_id.endswith(".desktop") else term_id + ".desktop")
        if info:
            exe = info.get_executable()
            if exe:
                return [exe, "-e"]
    if shutil.which("xdg-terminal-exec"):
        return ["xdg-terminal-exec"]
    for candidate in (os.environ.get("TERMINAL"), "kitty", "alacritty", "foot", "wezterm", "ghostty", "xterm"):
        if candidate and shutil.which(candidate):
            return [candidate, "-e"]
    return None


def launch_in_terminal(app, files):
    term = terminal_command()
    cmdline = app.get_commandline()
    if not term or not cmdline:
        return False
    paths = [f.get_path() or f.get_uri() for f in files]
    argv = []
    used_files = False
    for token in shlex.split(cmdline):
        if token in ("%f", "%u"):
            used_files = True
            if paths:
                argv.append(paths[0])
        elif token in ("%F", "%U"):
            used_files = True
            argv.extend(paths)
        elif token == "%c":
            argv.append(app.get_display_name())
        elif token == "%k":
            filename = app.get_filename()
            if filename:
                argv.append(filename)
        elif token in ("%i", "%d", "%D", "%n", "%N", "%v", "%m"):
            continue
        else:
            argv.append(token.replace("%%", "%"))
    if paths and not used_files:
        argv.extend(paths)
    if not argv:
        return False
    cwd = app.get_string("Path") or None
    subprocess.Popen(term + argv, cwd=cwd, start_new_session=True)
    return True


def launch_app_info(app, files=None):
    if app is None:
        return 1
    files = files or []
    if isinstance(app, Gio.DesktopAppInfo) and app.get_boolean("Terminal"):
        try:
            if launch_in_terminal(app, files):
                return 0
        except (OSError, ValueError) as error:
            print(error, file=sys.stderr)
    return 0 if app.launch(files, None) else 1


def launch(role):
    app = Gio.AppInfo.get_default_for_type(TYPES[role][0], False)
    files = [Gio.File.new_for_path(GLib.get_home_dir())] if role == "files" else []
    return launch_app_info(app, files)


def launch_id(app_id):
    desktop_id = app_id if app_id.endswith(".desktop") else app_id + ".desktop"
    return launch_app_info(Gio.DesktopAppInfo.new(desktop_id))


def main(args):
    if args[:1] == ["launch"] and len(args) == 2:
        try:
            return launch(args[1])
        except (KeyError, GLib.Error) as error:
            print(error, file=sys.stderr)
            return 1
    if args[:1] == ["launch-id"] and len(args) == 2:
        try:
            return launch_id(args[1])
        except GLib.Error as error:
            print(error, file=sys.stderr)
            return 1

    error = ""
    if args[:1] == ["set"] and len(args) == 3:
        try:
            error = set_default(args[1], args[2])
        except (KeyError, GLib.Error) as failure:
            print(failure, file=sys.stderr)
            error = "Couldn't save all system defaults."
    elif args != ["read"]:
        return 2
    print(json.dumps({"roles": snapshot(), "error": error}))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
