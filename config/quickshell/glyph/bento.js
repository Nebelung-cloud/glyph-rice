.pragma library

// 2D-раскладка бенто 3×3 для Home и Prefs → HOME.
// Формат хранения в Theme.state.widgets остаётся string[]: id виджетов и "" для пустой ячейки шириной 1.
// Старые списки без "" раскладываются точно как раньше; новые правки сохраняют координаты (row, col) остальных виджетов.

function pack(ids, kinds) {
    const cells = [], placed = [], off = [], seen = {};
    let row = 0, col = 0;
    for (const raw of ids ?? []) {
        if (raw === "") {
            if (row < 3) {
                col++;
                if (col >= 3) { row++; col = 0; }
            }
            continue;
        }
        const span = kinds[raw];
        if (!span || seen[raw]) continue;
        seen[raw] = true;
        if (row < 3 && col + span > 3) { row++; col = 0; }
        const fits = row < 3;
        const item = { id: raw, row: fits ? row : -1, col: fits ? col : -1, span, fits };
        cells.push(item);
        if (fits) {
            placed.push(item);
            col += span;
            if (col >= 3) { row++; col = 0; }
        } else {
            off.push(item);
        }
    }
    return { cells, placed, off };
}

function serialize(placed, off) {
    const starts = [[null, null, null], [null, null, null], [null, null, null]];
    for (const it of placed) {
        if (it.row >= 0 && it.row < 3 && it.col >= 0 && it.col < 3) starts[it.row][it.col] = it;
    }
    const out = [];
    for (let r = 0; r < 3; r++) {
        let c = 0;
        while (c < 3) {
            const it = starts[r][c];
            if (it) {
                out.push(it.id);
                c += it.span;
            } else {
                out.push("");
                c += 1;
            }
        }
    }
    if (!off || off.length === 0) {
        while (out.length > 0 && out[out.length - 1] === "") out.pop();
    } else {
        for (const o of off) out.push(o.id);
    }
    return out;
}

function makeOcc(items) {
    const occ = [[null, null, null], [null, null, null], [null, null, null]];
    for (const it of items) {
        for (let c = it.col; c < it.col + it.span; c++) occ[it.row][c] = it.id;
    }
    return occ;
}

function canPlace(occ, r, c, span) {
    if (r < 0 || r >= 3 || c < 0 || c + span > 3) return false;
    for (let k = c; k < c + span; k++) if (occ[r][k] !== null) return false;
    return true;
}

function mark(occ, r, c, span, id) {
    for (let k = c; k < c + span; k++) occ[r][k] = id;
}

function findSlotInRow(occ, r, span, prefCol) {
    let best = -1, bestDist = 99;
    for (let c = 0; c <= 3 - span; c++) {
        if (!canPlace(occ, r, c, span)) continue;
        const d = Math.abs(c - (prefCol ?? 0));
        if (d < bestDist) { bestDist = d; best = c; }
    }
    return best;
}

function findSlotAny(occ, span, prefRow, prefCol) {
    const rows = [0, 1, 2].sort((a, b) => Math.abs(a - (prefRow ?? 0)) - Math.abs(b - (prefRow ?? 0)) || a - b);
    for (const r of rows) {
        const c = findSlotInRow(occ, r, span, prefCol);
        if (c >= 0) return { row: r, col: c };
    }
    return null;
}

// Пробует уложить список items в ряд r вокруг занятого отрезка [tCol .. tCol + tSpan - 1],
// сохраняя порядок слева направо. Возвращает массив новых объектов или null, если не влезли.
function reflowRow(rowItems, r, tCol, tSpan) {
    const segs = [];
    if (tCol > 0) segs.push({ start: 0, len: tCol });
    if (tCol + tSpan < 3) segs.push({ start: tCol + tSpan, len: 3 - (tCol + tSpan) });
    const sorted = rowItems.slice().sort((a, b) => a.col - b.col);
    const placed = [];
    let sIdx = 0, cursor = segs.length ? segs[0].start : 3;
    for (const it of sorted) {
        while (sIdx < segs.length && cursor + it.span > segs[sIdx].start + segs[sIdx].len) {
            sIdx++;
            if (sIdx < segs.length) cursor = segs[sIdx].start;
        }
        if (sIdx >= segs.length) return null;
        placed.push({ id: it.id, row: r, col: cursor, span: it.span, fits: true });
        cursor += it.span;
    }
    return placed;
}

function sortPlaced(list) {
    return list.slice().sort((a, b) => a.row - b.row || a.col - b.col);
}

// Размещает dragId (с сетки, из off или из лотка) в (targetRow, targetCol) без разрушения остальных рядов.
function place(ids, kinds, dragId, targetRow, targetCol) {
    const cur = pack(ids, kinds);
    const span = kinds[dragId];
    if (!span) return { placed: cur.placed, off: cur.off, displaced: [], moved: [], ids: (ids ?? []).slice(), label: "", row: 0, col: 0, span: 1 };

    const tRow = Math.max(0, Math.min(2, targetRow));
    const tCol = Math.max(0, Math.min(3 - span, targetCol));
    const src = cur.placed.find(x => x.id === dragId) || null;
    const baseOff = cur.off.filter(x => x.id !== dragId);

    if (src && src.row === tRow && src.col === tCol) {
        return { placed: cur.placed, off: cur.off, displaced: [], moved: [], ids: serialize(cur.placed, cur.off), label: "", row: tRow, col: tCol, span };
    }

    // 1. Виджет на всю строку (span 3) со строкой-источником — обмен целых рядов
    if (src && span === 3 && tRow !== src.row) {
        const nextPlaced = [];
        const moved = [];
        for (const it of cur.placed) {
            if (it.id === dragId) continue;
            if (it.row === tRow) {
                nextPlaced.push({ id: it.id, row: src.row, col: it.col, span: it.span, fits: true });
                moved.push(it.id);
            } else {
                nextPlaced.push(it);
            }
        }
        nextPlaced.push({ id: dragId, row: tRow, col: 0, span: 3, fits: true });
        const sp = sortPlaced(nextPlaced);
        return { placed: sp, off: baseOff, displaced: [], moved, ids: serialize(sp, baseOff), label: "swap rows", row: tRow, col: 0, span };
    }

    const others = cur.placed.filter(x => x.id !== dragId);
    const victims = others.filter(x => x.row === tRow && !(x.col + x.span <= tCol || x.col >= tCol + span));
    const stay = others.filter(x => !victims.includes(x));

    // 2. Целевые клетки свободны
    if (victims.length === 0) {
        const sp = sortPlaced(stay.concat([{ id: dragId, row: tRow, col: tCol, span, fits: true }]));
        return { placed: sp, off: baseOff, displaced: [], moved: [], ids: serialize(sp, baseOff), label: src ? "move" : "place", row: tRow, col: tCol, span };
    }

    // 3. Точный 1-на-1 обмен с виджетом той же ширины (1↔1, 2↔2, 3↔3)
    if (src && victims.length === 1 && victims[0].span === span) {
        const v = victims[0];
        const occCheck = makeOcc(stay);
        mark(occCheck, tRow, tCol, span, dragId);
        if (canPlace(occCheck, src.row, src.col, v.span)) {
            const sp = sortPlaced(stay.concat([
                { id: dragId, row: tRow, col: tCol, span, fits: true },
                { id: v.id, row: src.row, col: src.col, span: v.span, fits: true }
            ]));
            return { placed: sp, off: baseOff, displaced: [], moved: [v.id], ids: serialize(sp, baseOff), label: "swap · " + v.id, row: tRow, col: tCol, span };
        }
    }

    // 4. Мягкий сдвиг внутри целевого ряда, если все его виджеты умещаются вокруг dragId
    const rowOthers = others.filter(x => x.row === tRow);
    const rowSum = rowOthers.reduce((s, x) => s + x.span, 0);
    if (rowSum + span <= 3) {
        const reflowed = reflowRow(rowOthers, tRow, tCol, span);
        if (reflowed) {
            const otherRows = others.filter(x => x.row !== tRow);
            const moved = reflowed.filter(n => {
                const o = rowOthers.find(x => x.id === n.id);
                return o && o.col !== n.col;
            }).map(n => n.id);
            const sp = sortPlaced(otherRows.concat(reflowed, [{ id: dragId, row: tRow, col: tCol, span, fits: true }]));
            return {
                placed: sp, off: baseOff, displaced: [], moved,
                ids: serialize(sp, baseOff),
                label: moved.length ? "shift · " + moved.join(", ") : "place",
                row: tRow, col: tCol, span
            };
        }
    }

    // 5. Умное переразмещение только вытесненных victims: целевой ряд → ряд источника → любая свободная дыра → off-grid
    const occ = makeOcc(stay);
    mark(occ, tRow, tCol, span, dragId);
    const nextPlaced = stay.concat([{ id: dragId, row: tRow, col: tCol, span, fits: true }]);
    const displaced = [];
    const moved = [];

    // При равной ширине сначала пристраиваем жертву, ближайшую к свободной клетке в целевом ряду (естественный «толчок»)
    const freeColsInRow = [];
    for (let c = 0; c < 3; c++) if (occ[tRow][c] === null) freeColsInRow.push(c);
    const distToFree = v => freeColsInRow.length ? Math.min(...freeColsInRow.map(c => Math.abs(v.col - c))) : 9;
    const orderedVictims = victims.slice().sort((a, b) => b.span - a.span || distToFree(a) - distToFree(b) || a.col - b.col);
    for (const v of orderedVictims) {
        let slot = null;
        const cSame = findSlotInRow(occ, tRow, v.span, v.col);
        if (cSame >= 0) slot = { row: tRow, col: cSame };
        if (!slot && src && src.row !== tRow) {
            const cSrc = findSlotInRow(occ, src.row, v.span, src.col);
            if (cSrc >= 0) slot = { row: src.row, col: cSrc };
        }
        if (!slot) slot = findSlotAny(occ, v.span, src ? src.row : tRow, v.col);

        if (slot) {
            mark(occ, slot.row, slot.col, v.span, v.id);
            nextPlaced.push({ id: v.id, row: slot.row, col: slot.col, span: v.span, fits: true });
            moved.push(v.id);
        } else {
            displaced.push({ id: v.id, row: -1, col: -1, span: v.span, fits: false });
        }
    }

    const sp = sortPlaced(nextPlaced);
    const nextOff = displaced.concat(baseOff);
    let label = "";
    if (displaced.length > 0) label = "off grid · " + displaced.map(x => x.id).join(", ");
    else if (moved.length > 0) label = "moves · " + moved.join(", ");
    else label = src ? "move" : "place";

    return {
        placed: sp, off: nextOff, displaced: displaced.map(x => x.id), moved,
        ids: serialize(sp, nextOff), label, row: tRow, col: tCol, span
    };
}

// Добавить виджет: ищем первую подходящую свободную дыру на 3×3, не двигая остальных; не влез — в off-grid
function add(ids, kinds, id) {
    const span = kinds[id];
    const cur = pack(ids, kinds);
    if (!span || cur.cells.some(c => c.id === id)) {
        return { placed: cur.placed, off: cur.off, ids: serialize(cur.placed, cur.off), fits: cur.placed.some(c => c.id === id) };
    }
    const occ = makeOcc(cur.placed);
    for (let r = 0; r < 3; r++) {
        for (let c = 0; c <= 3 - span; c++) {
            if (canPlace(occ, r, c, span)) {
                const sp = sortPlaced(cur.placed.concat([{ id, row: r, col: c, span, fits: true }]));
                return { placed: sp, off: cur.off, ids: serialize(sp, cur.off), fits: true };
            }
        }
    }
    const nextOff = cur.off.concat([{ id, row: -1, col: -1, span, fits: false }]);
    return { placed: cur.placed, off: nextOff, ids: serialize(cur.placed, nextOff), fits: false };
}

// Убрать виджет полностью, оставив остальных ровно на своих местах
function remove(ids, kinds, id) {
    const cur = pack(ids, kinds);
    const nextPlaced = cur.placed.filter(c => c.id !== id);
    const nextOff = cur.off.filter(c => c.id !== id);
    return { placed: nextPlaced, off: nextOff, ids: serialize(nextPlaced, nextOff) };
}

// Перенести виджет с сетки в off-grid (отложить, не удаляя из списка и не сдвигая остальных)
function moveToOff(ids, kinds, id) {
    const cur = pack(ids, kinds);
    const it = cur.placed.find(c => c.id === id);
    if (!it) return { placed: cur.placed, off: cur.off, ids: serialize(cur.placed, cur.off) };
    const nextPlaced = cur.placed.filter(c => c.id !== id);
    const nextOff = [{ id: it.id, row: -1, col: -1, span: it.span, fits: false }].concat(cur.off.filter(c => c.id !== id));
    return { placed: nextPlaced, off: nextOff, ids: serialize(nextPlaced, nextOff) };
}

// Сдвиг клавиатурой (Shift + стрелки) на одну клетку
function moveStep(ids, kinds, id, dr, dc) {
    const cur = pack(ids, kinds);
    const it = cur.placed.find(c => c.id === id);
    if (!it) {
        if (dc < 0 || dr < 0) return add(remove(ids, kinds, id).ids, kinds, id);
        return { placed: cur.placed, off: cur.off, ids: serialize(cur.placed, cur.off) };
    }
    const nr = it.row + dr;
    const nc = it.col + dc;
    if (nr < 0 || nr > 2 || nc < 0 || nc + it.span > 3) {
        return { placed: cur.placed, off: cur.off, ids: serialize(cur.placed, cur.off) };
    }
    return place(ids, kinds, id, nr, nc);
}

// Заменить вид выбранного виджета (↵ / пробел) на следующий неиспользуемый из allIds
function swapKind(ids, kinds, id, allIds) {
    const cur = pack(ids, kinds);
    const used = {};
    for (const c of cur.cells) used[c.id] = true;
    const free = allIds.filter(k => !used[k]);
    if (free.length === 0) return { ids: serialize(cur.placed, cur.off), nextId: id };
    const curIdx = allIds.indexOf(id);
    let nextId = free[0];
    for (let step = 1; step <= allIds.length; step++) {
        const cand = allIds[(curIdx + step) % allIds.length];
        if (!used[cand]) { nextId = cand; break; }
    }
    const it = cur.placed.find(c => c.id === id);
    if (!it) {
        const nextOff = cur.off.map(o => o.id === id ? { id: nextId, row: -1, col: -1, span: kinds[nextId], fits: false } : o);
        return { ids: serialize(cur.placed, nextOff), nextId };
    }
    const without = remove(ids, kinds, id).ids;
    const res = place(without, kinds, nextId, it.row, it.col);
    return { ids: res.ids, nextId };
}
