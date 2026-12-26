.pragma library

// Terminal theme adapters for Theme.applyTerms().
// Each entry renders a self-contained config snippet from the shared spec object
// built in Theme.qml and defines how (if at all) to reload or link it.

const HEADER = "glyph: written by Theme.applyTerms(), do not edit by hand";
const ANSI_NAMES = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"];

function hex(v) {
    const s = (typeof v === "string" ? v : v.toString()).trim();
    return (s.startsWith("#") ? s : "#" + s).slice(0, 7).toUpperCase();
}
function bare(v) { return hex(v).slice(1); }
function rgb(v) {
    const h = bare(v);
    return [0, 2, 4].map(i => parseInt(h.slice(i, i + 2), 16)).join(",");
}
function tomlFloat(v) {
    const s = String(v);
    return s.includes(".") ? s : s + ".0";
}
function q(s) { return JSON.stringify(String(s)); }

function renderKitty(s) {
    return `# ${HEADER}\n` + [
        ["font_family", s.fontFamily],
        ["window_padding_width", `${s.paddingY} ${s.paddingX}`],
        ["cursor_trail", String(s.cursorTrail)],
        ["dynamic_background_opacity", "yes"],
        ["background_opacity", s.opacity],
        ["foreground", s.fg],
        ["background", s.bg],
        ["cursor", s.cursor],
        ["cursor_text_color", s.cursorText],
        ["selection_foreground", s.selectionFg],
        ["selection_background", s.selectionBg],
        ["url_color", s.url],
        ["active_border_color", s.activeBorder],
        ["inactive_border_color", s.inactiveBorder],
        ["active_tab_foreground", s.activeTabFg],
        ["active_tab_background", s.activeTabBg],
        ["inactive_tab_foreground", s.inactiveTabFg],
        ["inactive_tab_background", s.inactiveTabBg],
        ["tab_bar_background", s.tabBarBg]
    ].concat(s.ansi.map((c, i) => ["color" + i, c]))
        .map(([k, v]) => `${k} ${v}`).join("\n") + "\n";
}

function renderGhostty(s) {
    const pairs = [
        ["font-family", s.fontFamily],
        ["window-padding-x", s.paddingX],
        ["window-padding-y", s.paddingY],
        ["cursor-style", s.cursorShape],
        ["cursor-style-blink", s.cursorBlink ? "true" : "false"],
        ["window-theme", s.light ? "light" : "dark"],
        ["background-opacity", s.opacity],
        ["foreground", s.fg],
        ["background", s.bg],
        ["cursor-color", s.cursor],
        ["cursor-text", s.cursorText],
        ["selection-foreground", s.selectionFg],
        ["selection-background", s.selectionBg],
        ["split-divider-color", s.inactiveBorder],
        ["unfocused-split-fill", s.tabBarBg]
    ];
    if (s.greet) pairs.unshift(["command", /\s/.test(s.greet) ? `direct:${s.greet}` : s.greet]);
    return `# ${HEADER}\n` + pairs
        .concat(s.ansi.map((c, i) => ["palette", `${i}=${c}`]))
        .map(([k, v]) => `${k} = ${v}`).join("\n") + "\n";
}

function renderAlacritty(s) {
    const shape = s.cursorShape[0].toUpperCase() + s.cursorShape.slice(1);
    const blinking = s.cursorBlink ? "On" : "Off";
    const block = (head, pairs) => `[${head}]\n` + pairs.map(([k, v]) => `${k} = ${v}`).join("\n");
    const sections = [];
    if (s.greet) sections.push(block("terminal.shell", [["program", q(s.greet)]]));
    sections.push(
        block("font.normal", [["family", q(s.fontFamily)]]),
        block("window", [["opacity", tomlFloat(s.opacity)]]),
        block("window.padding", [["x", s.paddingX], ["y", s.paddingY]]),
        block("cursor.style", [["shape", q(shape)], ["blinking", q(blinking)]]),
        block("colors.primary", [["foreground", q(s.fg)], ["background", q(s.bg)]]),
        block("colors.cursor", [["text", q(s.cursorText)], ["cursor", q(s.cursor)]]),
        block("colors.selection", [["text", q(s.selectionFg)], ["background", q(s.selectionBg)]]),
        block("colors.normal", ANSI_NAMES.map((n, i) => [n, q(s.ansi[i])])),
        block("colors.bright", ANSI_NAMES.map((n, i) => [n, q(s.ansi[i + 8])]))
    );
    return `# ${HEADER}\n` + sections.join("\n\n") + "\n";
}

function renderFoot(s) {
    const colors = [
        `alpha=${s.opacity}`,
        `foreground=${bare(s.fg)}`,
        `background=${bare(s.bg)}`,
        `cursor=${bare(s.cursorText)} ${bare(s.cursor)}`,
        `selection-foreground=${bare(s.selectionFg)}`,
        `selection-background=${bare(s.selectionBg)}`,
        `urls=${bare(s.url)}`
    ].concat(
        s.ansi.slice(0, 8).map((c, i) => `regular${i}=${bare(c)}`),
        s.ansi.slice(8, 16).map((c, i) => `bright${i}=${bare(c)}`)
    ).join("\n");
    const main = [
        s.greet ? `shell=${s.greet}` : "",
        `font=${s.fontFamily}`,
        `pad=${s.paddingX}x${s.paddingY}`,
        `initial-color-theme=${s.light ? "light" : "dark"}`
    ].filter(Boolean).join("\n");
    return `# ${HEADER}\n`
        + `[main]\n${main}\n\n`
        + `[cursor]\nstyle=${s.cursorShape}\nblink=${s.cursorBlink ? "yes" : "no"}\n\n`
        + `[colors-dark]\n${colors}\n\n`
        + `[colors-light]\n${colors}\n`;
}

function renderWezterm(s) {
    const style = (s.cursorBlink ? "Blinking" : "Steady") + s.cursorShape[0].toUpperCase() + s.cursorShape.slice(1);
    const list = arr => `{ ${arr.map(q).join(", ")} }`;
    const prog = s.greet
        ? `    if not config.default_prog then config.default_prog = { ${q(s.greet)} } end\n`
        : "";
    return `-- ${HEADER}\n`
        + `local wezterm = require("wezterm")\n`
        + `return function(config)\n`
        + prog
        + `    config.font = wezterm.font(${q(s.fontFamily)})\n`
        + `    config.window_padding = { left = ${s.paddingX}, right = ${s.paddingX}, top = ${s.paddingY}, bottom = ${s.paddingY} }\n`
        + `    config.default_cursor_style = ${q(style)}\n`
        + `    config.cursor_blink_rate = ${s.cursorBlink ? 500 : 0}\n`
        + `    config.window_background_opacity = ${s.opacity}\n`
        + `    config.colors = {\n`
        + `        foreground = ${q(s.fg)},\n`
        + `        background = ${q(s.bg)},\n`
        + `        cursor_fg = ${q(s.cursorText)},\n`
        + `        cursor_bg = ${q(s.cursor)},\n`
        + `        cursor_border = ${q(s.cursor)},\n`
        + `        selection_fg = ${q(s.selectionFg)},\n`
        + `        selection_bg = ${q(s.selectionBg)},\n`
        + `        split = ${q(s.inactiveBorder)},\n`
        + `        ansi = ${list(s.ansi.slice(0, 8))},\n`
        + `        brights = ${list(s.ansi.slice(8, 16))},\n`
        + `        tab_bar = {\n`
        + `            background = ${q(s.tabBarBg)},\n`
        + `            active_tab = { bg_color = ${q(s.activeTabBg)}, fg_color = ${q(s.activeTabFg)} },\n`
        + `            inactive_tab = { bg_color = ${q(s.inactiveTabBg)}, fg_color = ${q(s.inactiveTabFg)} },\n`
        + `        },\n`
        + `    }\n`
        + `    return config\n`
        + `end\n`;
}

function renderRio(s) {
    return `# ${HEADER}\n[colors]\n` + [
        ["background", q(s.bg)],
        ["foreground", q(s.fg)],
        ["cursor", q(s.cursor)],
        ["selection-foreground", q(s.selectionFg)],
        ["selection-background", q(s.selectionBg)]
    ].concat(
        ANSI_NAMES.map((n, i) => [n, q(s.ansi[i])]),
        ANSI_NAMES.map((n, i) => ["light-" + n, q(s.ansi[i + 8])])
    ).map(([k, v]) => `${k} = ${v}`).join("\n") + "\n";
}

function renderKonsole(s) {
    const sections = [
        `[General]\nDescription=Glyph\nOpacity=${s.opacity}`,
        `[Background]\nColor=${rgb(s.bg)}`,
        `[BackgroundIntense]\nColor=${rgb(s.bg)}`,
        `[Foreground]\nColor=${rgb(s.fg)}`,
        `[ForegroundIntense]\nColor=${rgb(s.fg)}`
    ];
    for (let i = 0; i < 8; i++) {
        sections.push(`[Color${i}]\nColor=${rgb(s.ansi[i])}`);
        sections.push(`[Color${i}Intense]\nColor=${rgb(s.ansi[i + 8])}`);
    }
    return `# ${HEADER}\n` + sections.join("\n\n") + "\n";
}

// Registered terminal targets. Adding a terminal is one entry here plus its render function.
// `link` (optional): native theme path under $HOME, symlinked only if its parent dir already exists and the slot is ours.
const TERMINALS = [
    { id: "kitty", file: "kitty.conf", render: renderKitty, reload: ["pkill", "-USR1", "-x", "kitty"] },
    { id: "ghostty", file: "ghostty.conf", render: renderGhostty, reload: ["pkill", "-USR2", "-x", "ghostty"] },
    { id: "alacritty", file: "alacritty.toml", render: renderAlacritty,
      reload: ["sh", "-c", 'pgrep -x alacritty >/dev/null && [ -f "$HOME/.config/alacritty/alacritty.toml" ] && touch "$HOME/.config/alacritty/alacritty.toml" || true'] },
    { id: "foot", file: "foot.ini", render: renderFoot, reload: null },
    { id: "wezterm", file: "wezterm.lua", render: renderWezterm, reload: null },
    { id: "rio", file: "rio.toml", render: renderRio, reload: null,
      link: ".config/rio/themes/glyph.toml", linkBase: ".config/rio" },
    { id: "konsole", file: "konsole.colorscheme", render: renderKonsole, reload: null,
      link: ".local/share/konsole/Glyph.colorscheme", linkBase: ".local/share/konsole" }
];

function render(id, spec) {
    const t = TERMINALS.find(x => x.id === id);
    return t ? t.render(spec) : "";
}
