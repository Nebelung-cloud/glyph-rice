// Resolution's choices (config/quickshell/glyph/settings/sizes.js): node tests/test_sizes.mjs
import fs from "fs"; import assert from "assert";
const src = fs.readFileSync(new URL("../config/quickshell/glyph/settings/sizes.js", import.meta.url), "utf8").replace(".pragma library", "");
const sizes = new Function(src + "; return sizes;")();
const hs = (w, h) => sizes(w, h).map(s => s.h);
assert.deepStrictEqual(hs(1920, 1080), [1080, 900, 810, 720, 540]);
assert.deepStrictEqual(hs(2560, 1440), [1440, 1152, 1080, 900, 720]);
assert.deepStrictEqual(hs(3840, 2160), [2160, 1800, 1620, 1440, 1080]);
assert.deepStrictEqual(hs(1366, 768), [768, 384]); // 683 is prime: only half fits
// every choice is one hypr takes: full is scale 0 (off); the rest a multiple of 1/120 leaving whole pixels, smaller than the screen
for (const [w, h] of [[1920, 1080], [2560, 1600], [3440, 1440], [2256, 1504], [2944, 1840], [1280, 800], [5120, 1440]]) {
    const [full, ...rest] = sizes(w, h);
    assert.deepStrictEqual(full, { w, h, scale: 0 });
    assert.ok(rest.length >= 2, `${w}x${h} has choices`);
    for (const s of rest) {
        assert.ok(Number.isInteger(Math.round(s.scale * 120 * 1e6) / 1e6) && s.scale > 1, `${w}x${h} scale ${s.scale}`);
        assert.ok(Math.abs(w / s.scale - s.w) < 1e-6 && Math.abs(h / s.scale - s.h) < 1e-6, `${w}x${h} → ${s.w}x${s.h}`);
        assert.ok(Number.isInteger(s.w) && Number.isInteger(s.h) && s.h < h);
    }
}
console.log("sizes ok");
