"""Validate generated terminal theme configs from config/quickshell/glyph/terms.js."""
import configparser
import json
import os
from pathlib import Path
import pty
import re
import select
import shutil
import subprocess
import tempfile
import tomllib
import unittest


REPO = Path(__file__).resolve().parents[1]
TERMS_JS = REPO / "config/quickshell/glyph/terms.js"
TERM_GREET = REPO / "config/quickshell/glyph/term-greet"

DARK_SPEC = {
    "light": False,
    "greet": str(TERM_GREET),
    "fontFamily": "Space Mono",
    "paddingX": 30,
    "paddingY": 26,
    "cursorShape": "block",
    "cursorBlink": False,
    "cursorTrail": 0,
    "opacity": "1",
    "fg": "#F2F2F2",
    "bg": "#0E0E0E",
    "cursor": "#F2F2F2",
    "cursorText": "#0E0E0E",
    "selectionFg": "#F2F2F2",
    "selectionBg": "#2A2A2A",
    "url": "#8C8C8C",
    "activeBorder": "#F2F2F2",
    "inactiveBorder": "#2A2A2A",
    "activeTabFg": "#000000",
    "activeTabBg": "#F2F2F2",
    "inactiveTabFg": "#8C8C8C",
    "inactiveTabBg": "#0E0E0E",
    "tabBarBg": "#000000",
    "ansi": [
        "#0E0E0E", "#D71921", "#9BB59A", "#D9C38A",
        "#8EA3C2", "#B79BC2", "#8FB8B8", "#C9C9C9",
        "#4A4A4A", "#F0434B", "#B5CCB4", "#E8D6A8",
        "#AABBD4", "#CDB6D6", "#ABCDCD", "#F2F2F2",
    ],
}

LIGHT_GLASS_SPEC = {
    **DARK_SPEC,
    "light": True,
    "opacity": "0.62",
    "fg": "#0B0B0B",
    "bg": "#FFFFFF",
    "cursor": "#0B0B0B",
    "cursorText": "#FFFFFF",
    "selectionFg": "#0B0B0B",
    "selectionBg": "#D9D9D9",
    "url": "#6E6E6E",
    "activeBorder": "#0B0B0B",
    "inactiveBorder": "#D9D9D9",
    "activeTabFg": "#FFFFFF",
    "activeTabBg": "#0B0B0B",
    "inactiveTabFg": "#6E6E6E",
    "inactiveTabBg": "#FFFFFF",
    "tabBarBg": "#E9E9E9",
}


def render_all(spec):
    src = TERMS_JS.read_text(encoding="utf-8").replace(".pragma library", "", 1)
    script = (
        src
        + "\nconst spec = "
        + json.dumps(spec)
        + ";\nconst out = {};\n"
        + "for (const t of TERMINALS) out[t.id] = { file: t.file, link: t.link || null, linkBase: t.linkBase || null, text: t.render(spec) };\n"
        + "console.log(JSON.stringify(out));\n"
    )
    res = subprocess.run(["node", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(res.stdout)


class TermsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.dark = render_all(DARK_SPEC)
        cls.light = render_all(LIGHT_GLASS_SPEC)

    def test_expected_terminals_registered(self):
        self.assertEqual(
            set(self.dark.keys()),
            {"kitty", "ghostty", "alacritty", "foot", "wezterm", "rio", "konsole"},
        )

    def test_kitty_output(self):
        for spec, rendered in ((DARK_SPEC, self.dark["kitty"]["text"]), (LIGHT_GLASS_SPEC, self.light["kitty"]["text"])):
            lines = dict(line.split(" ", 1) for line in rendered.splitlines() if not line.startswith("#"))
            self.assertEqual(lines["font_family"], "Space Mono")
            self.assertEqual(lines["window_padding_width"], "26 30")
            self.assertEqual(lines["background_opacity"], spec["opacity"])
            self.assertEqual(lines["foreground"], spec["fg"])
            self.assertEqual(lines["background"], spec["bg"])
            for i, col in enumerate(spec["ansi"]):
                self.assertEqual(lines[f"color{i}"], col)

    def test_ghostty_output_validates(self):
        for spec, rendered in ((DARK_SPEC, self.dark["ghostty"]["text"]), (LIGHT_GLASS_SPEC, self.light["ghostty"]["text"])):
            self.assertIn(f"command = {spec['greet']}", rendered)
            self.assertIn("font-family = Space Mono", rendered)
            self.assertIn("window-padding-x = 30", rendered)
            self.assertIn("window-padding-y = 26", rendered)
            self.assertIn("cursor-style = block", rendered)
            self.assertIn("cursor-style-blink = false", rendered)
            self.assertIn(f"background-opacity = {spec['opacity']}", rendered)
            self.assertIn(f"window-theme = {'light' if spec['light'] else 'dark'}", rendered)
            if shutil.which("ghostty"):
                with tempfile.NamedTemporaryFile("w", suffix=".conf", delete=False) as tf:
                    tf.write(rendered)
                    path = Path(tf.name)
                try:
                    res = subprocess.run(
                        ["ghostty", "+validate-config", f"--config-file={path}"],
                        capture_output=True, text=True,
                    )
                    self.assertEqual(res.returncode, 0, f"ghostty rejected config:\n{res.stdout}\n{res.stderr}")
                finally:
                    path.unlink(missing_ok=True)

    def test_alacritty_output_parses_toml(self):
        for spec, rendered in ((DARK_SPEC, self.dark["alacritty"]["text"]), (LIGHT_GLASS_SPEC, self.light["alacritty"]["text"])):
            data = tomllib.loads(rendered)
            self.assertEqual(data["terminal"]["shell"]["program"], spec["greet"])
            self.assertEqual(data["font"]["normal"]["family"], "Space Mono")
            self.assertEqual(data["window"]["padding"], {"x": 30, "y": 26})
            self.assertEqual(data["window"]["opacity"], float(spec["opacity"]))
            self.assertEqual(data["cursor"]["style"], {"shape": "Block", "blinking": "Off"})
            self.assertEqual(data["colors"]["primary"]["foreground"], spec["fg"])
            self.assertEqual(data["colors"]["primary"]["background"], spec["bg"])
            self.assertEqual(data["colors"]["normal"]["red"], spec["ansi"][1])
            self.assertEqual(data["colors"]["bright"]["white"], spec["ansi"][15])

    def test_foot_output_validates(self):
        for spec, rendered in ((DARK_SPEC, self.dark["foot"]["text"]), (LIGHT_GLASS_SPEC, self.light["foot"]["text"])):
            self.assertIn(f"shell={spec['greet']}", rendered)
            self.assertIn("font=Space Mono", rendered)
            self.assertIn("pad=30x26", rendered)
            self.assertIn(f"initial-color-theme={'light' if spec['light'] else 'dark'}", rendered)
            self.assertIn("[colors-dark]", rendered)
            self.assertIn("[colors-light]", rendered)
            if shutil.which("foot"):
                with tempfile.NamedTemporaryFile("w", suffix=".ini", delete=False) as tf:
                    tf.write(rendered)
                    path = Path(tf.name)
                try:
                    res = subprocess.run(
                        ["foot", "--check-config", "-c", str(path)],
                        capture_output=True, text=True,
                    )
                    self.assertEqual(res.returncode, 0, f"foot rejected config:\n{res.stdout}\n{res.stderr}")
                finally:
                    path.unlink(missing_ok=True)

    def test_wezterm_output(self):
        for spec, rendered in ((DARK_SPEC, self.dark["wezterm"]["text"]), (LIGHT_GLASS_SPEC, self.light["wezterm"]["text"])):
            self.assertIn(f'config.default_prog = {{ "{spec["greet"]}" }}', rendered)
            self.assertIn('wezterm.font("Space Mono")', rendered)
            self.assertIn("{ left = 30, right = 30, top = 26, bottom = 26 }", rendered)
            self.assertIn('default_cursor_style = "SteadyBlock"', rendered)
            self.assertIn(f"window_background_opacity = {spec['opacity']}", rendered)
            self.assertIn(f'foreground = "{spec["fg"]}"', rendered)
            self.assertIn(f'background = "{spec["bg"]}"', rendered)
            luac = shutil.which("luac")
            if luac:
                with tempfile.NamedTemporaryFile("w", suffix=".lua", delete=False) as tf:
                    tf.write(rendered)
                    path = Path(tf.name)
                try:
                    res = subprocess.run([luac, "-p", str(path)], capture_output=True, text=True)
                    self.assertEqual(res.returncode, 0, f"luac rejected wezterm.lua:\n{res.stderr}")
                finally:
                    path.unlink(missing_ok=True)

    def test_rio_output_parses_toml(self):
        for spec, rendered in ((DARK_SPEC, self.dark["rio"]["text"]), (LIGHT_GLASS_SPEC, self.light["rio"]["text"])):
            data = tomllib.loads(rendered)
            colors = data["colors"]
            self.assertEqual(colors["foreground"], spec["fg"])
            self.assertEqual(colors["background"], spec["bg"])
            self.assertEqual(colors["black"], spec["ansi"][0])
            self.assertEqual(colors["light-white"], spec["ansi"][15])
        self.assertEqual(self.dark["rio"]["link"], ".config/rio/themes/glyph.toml")
        self.assertEqual(self.dark["rio"]["linkBase"], ".config/rio")

    def test_konsole_output_parses_ini(self):
        for spec, rendered in ((DARK_SPEC, self.dark["konsole"]["text"]), (LIGHT_GLASS_SPEC, self.light["konsole"]["text"])):
            cfg = configparser.ConfigParser()
            cfg.optionxform = str
            cfg.read_string(rendered)
            self.assertEqual(cfg["General"]["Description"], "Glyph")
            self.assertEqual(cfg["General"]["Opacity"], spec["opacity"])
            for sec in ("Background", "BackgroundIntense", "Foreground", "ForegroundIntense", "Color0", "Color0Intense", "Color7", "Color7Intense"):
                self.assertRegex(cfg[sec]["Color"], r"^\d{1,3},\d{1,3},\d{1,3}$")
                for part in cfg[sec]["Color"].split(","):
                    self.assertTrue(0 <= int(part) <= 255)
        self.assertEqual(self.dark["konsole"]["link"], ".local/share/konsole/Glyph.colorscheme")
        self.assertEqual(self.dark["konsole"]["linkBase"], ".local/share/konsole")

    def _run_greet_pty(self, env):
        master, slave = pty.openpty()
        try:
            proc = subprocess.Popen([str(TERM_GREET)], stdin=slave, stdout=slave, stderr=slave, env=env, close_fds=True)
            os.close(slave)
            chunks = []
            while True:
                rlist, _, _ = select.select([master], [], [], 2.0)
                if not rlist:
                    break
                try:
                    data = os.read(master, 4096)
                except OSError:
                    break
                if not data:
                    break
                chunks.append(data)
            proc.wait(timeout=5)
            return proc.returncode, b"".join(chunks).decode("utf-8", errors="replace")
        finally:
            os.close(master)

    def test_term_greet_runs_fastfetch_for_non_fish_only(self):
        with tempfile.TemporaryDirectory() as d:
            bin_dir = Path(d)
            ff_log = bin_dir / "ff.log"
            fake_ff = bin_dir / "fastfetch"
            fake_ff.write_text(f'#!/bin/sh\necho "$@" > "{ff_log}"\n')
            fake_ff.chmod(0o755)
            fake_zsh = bin_dir / "zsh"
            fake_zsh.write_text('#!/bin/sh\necho "SHELL_OK:$*"\n')
            fake_zsh.chmod(0o755)
            fake_fish = bin_dir / "fish"
            fake_fish.write_text('#!/bin/sh\necho "FISH_OK"\n')
            fake_fish.chmod(0o755)

            base_env = {"PATH": f"{bin_dir}:{os.environ['PATH']}"}

            # zsh on a PTY invokes Glyph's fastfetch config and logo before exec'ing zsh
            rc, out = self._run_greet_pty({**base_env, "SHELL": str(fake_zsh)})
            self.assertEqual(rc, 0)
            self.assertIn("SHELL_OK:", out)
            args = ff_log.read_text().strip()
            self.assertIn("term/fastfetch/config.jsonc", args)
            self.assertIn("term/fastfetch/logo.txt", args)
            self.assertIn("--key-padding-left 5", args)

            # fish skips wrapper fastfetch (fish_greeting runs it)
            ff_log.unlink()
            rc, out = self._run_greet_pty({**base_env, "SHELL": str(fake_fish)})
            self.assertEqual(rc, 0)
            self.assertIn("FISH_OK", out)
            self.assertFalse(ff_log.exists())

            # non-TTY skips fastfetch
            res = subprocess.run([str(TERM_GREET)], env={**base_env, "SHELL": str(fake_zsh)}, capture_output=True, text=True)
            self.assertEqual(res.returncode, 0)
            self.assertIn("SHELL_OK:", res.stdout)
            self.assertFalse(ff_log.exists())

            # -c invocation skips fastfetch
            res = subprocess.run([str(TERM_GREET), "-c", "ignored"], env={**base_env, "SHELL": str(fake_zsh)}, capture_output=True, text=True)
            self.assertEqual(res.returncode, 0)
            self.assertIn("SHELL_OK:-c ignored", res.stdout)
            self.assertFalse(ff_log.exists())


if __name__ == "__main__":
    unittest.main()
