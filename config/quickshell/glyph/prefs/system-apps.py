"""Read and change the desktop's MIME defaults through GIO."""

import json
import sys

import gi

gi.require_version("GioUnix", "2.0")
from gi.repository import Gio, GioUnix, GLib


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


def launch(role):
    app = Gio.AppInfo.get_default_for_type(TYPES[role][0], False)
    if app is None:
        return 1
    files = [Gio.File.new_for_path(GLib.get_home_dir())] if role == "files" else []
    return 0 if app.launch(files, None) else 1


def main(args):
    if args[:1] == ["launch"] and len(args) == 2:
        try:
            return launch(args[1])
        except (KeyError, GLib.Error) as error:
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
