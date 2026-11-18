.pragma library

// Resolution's choices for a screen of w × h pixels (System → Display). Hypr only takes a scale that is a multiple of 1/120 (wayland's
// fractional scale) and leaves whole logical pixels, so those are the candidates, scale 1–4. For each target (5/6, 3/4, 2/3, 1/2 of
// the height) the nearest one, a usual height (1080p…) when one is within 6 %. Full first, scale 0 — off
const usual = [2160, 1800, 1620, 1440, 1200, 1080, 1050, 960, 900, 864, 810, 800, 768, 720, 600, 576, 540, 480, 450, 432, 360];

function sizes(w, h) {
    const all = [];
    for (let k = 121; k <= 480; k++) {
        const s = k / 120; // checked the way hypr does, in floating point: on paper 2944 / 1.15 is whole, hypr's 1840 / 1.15 isn't
        if (Number.isInteger(w / s) && Number.isInteger(h / s)) all.push({ w: w / s, h: h / s, scale: s });
    }
    const near = (list, t) => list.reduce((a, b) => !a || Math.abs(b.h - t) < Math.abs(a.h - t) ? b : a, null);
    const out = [{ w, h, scale: 0 }];
    for (const f of [5 / 6, 3 / 4, 2 / 3, 1 / 2]) {
        const t = h * f, known = near(all.filter(s => usual.includes(s.h)), t);
        const best = known && Math.abs(known.h - t) <= 0.06 * t ? known : near(all, t);
        if (best && !out.some(s => s.h === best.h)) out.push(best);
    }
    return out;
}
