pragma Singleton

import Quickshell
import Quickshell.Io
import QtQuick
import qs

// Погода Open-Meteo раз в 30 мин. Место из настроек, DEMONSHOT_LATLON или по IP.
Singleton {
    id: root

    readonly property var place: Theme.state.weatherPlace
    readonly property string manualLoc: coordinates(place?.lat, place?.lon)
    readonly property string envLoc: parseCoordinates(Quickshell.env("DEMONSHOT_LATLON"))
    property string detectedLoc: ""
    readonly property string loc: manualLoc || envLoc || detectedLoc
    property var now: null     // { temp, feels, code, wind, windDir, gusts, humidity, pressure, rain, day }
    property var days: []      // [{ date, code, max, min, rain }]
    property var sun: null     // { rise, set } — Date сегодня
    readonly property bool ok: now !== null
    property int retryStep: 0
    function coordinates(lat, lon) {
        return Number.isFinite(lat) && Number.isFinite(lon) && Math.abs(lat) <= 90 && Math.abs(lon) <= 180
            ? `${lat},${lon}` : "";
    }
    function parseCoordinates(value) {
        if (!value) return "";
        const parts = value.trim().split(",");
        if (parts.length !== 2) return "";
        const [lat, lon] = parts.map(s => Number(s.trim()));
        return coordinates(lat, lon);
    }
    function scheduleRetry() {
        const delays = [120000, 300000, 900000, 1800000];
        retry.interval = delays[Math.min(retryStep++, delays.length - 1)];
        retry.restart();
    }

    readonly property var names: ({ 0: "clear", 1: "mostly clear", 2: "cloudy", 3: "overcast", 45: "fog", 48: "fog",
        51: "drizzle", 53: "drizzle", 55: "drizzle", 56: "ice drizzle", 57: "ice drizzle", 61: "rain", 63: "rain", 65: "heavy rain",
        66: "ice rain", 67: "ice rain", 71: "snow", 73: "snow", 75: "heavy snow", 77: "snow grains", 80: "showers", 81: "showers",
        82: "storm showers", 85: "snow showers", 86: "snow showers", 95: "thunder", 96: "thunder", 99: "thunder" })

    function glyph(code, day) {
        if (code <= 1) return day === false ? "\u{F0594}" : "\u{F0599}";
        if (code === 2) return "\u{F0595}";
        if (code === 3) return "\u{F0590}";
        if (code < 50) return "\u{F0591}";
        if (code >= 95) return "\u{F0593}";
        if (code >= 71 && code <= 77 || code === 85 || code === 86) return "\u{F0598}";
        return "\u{F0597}";
    }
    function name(code) { return names[code] ?? "omens"; }
    function compass(deg) { return ["n", "ne", "e", "se", "s", "sw", "w", "nw"][Math.round(deg / 45) % 8]; }

    // фаза луны: 0 — новолуние, 0.5 — полнолуние
    function moonPhase(d) {
        const p = ((d.getTime() / 86400000 - 10962.76) / 29.530588) % 1; // от новолуния 2000-01-06 18:14 UTC
        return p < 0 ? p + 1 : p;
    }

    // место — из refresh(): сети на старте ещё может не быть, тогда повтор, как у погоды
    Process {
        id: where
        command: ["curl", "-sf", "--max-time", "10", "https://ipinfo.io/loc"]
        onExited: if (!root.loc) root.scheduleRetry()
        stdout: StdioCollector {
            onStreamFinished: {
                if (!/^-?[\d.]+,-?[\d.]+$/.test(text.trim())) return;
                const [lat, lon] = text.trim().split(",").map(Number);
                root.detectedLoc = root.coordinates(lat, lon);
            }
        }
    }

    // open-meteo бывает перегружен — тогда повтор с экспоненциальной паузой (2 → 5 → 15 → 30 мин)
    function refresh() {
        if (!loc) {
            if (!where.running) where.running = true;
            return;
        }
        if (fetch.running && fetch.location === loc) return;
        const [lat, lon] = loc.split(",").map(encodeURIComponent);
        fetch.location = loc;
        fetch.exec(["curl", "-sf", "--max-time", "15", `https://api.open-meteo.com/v1/forecast?latitude=${lat}&longitude=${lon}`
            + "&current=temperature_2m,apparent_temperature,weather_code,wind_speed_10m,wind_direction_10m,wind_gusts_10m,relative_humidity_2m,surface_pressure,precipitation_probability,is_day"
            + "&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,precipitation_probability_max"
            + "&wind_speed_unit=ms&timezone=auto&forecast_days=5"]);
    }

    Timer { id: retry; interval: 120000; onTriggered: root.refresh() }

    Process {
        id: fetch
        property string location
        onExited: code => {
            if (location !== root.loc) Qt.callLater(root.refresh);
            else if (code !== 0) root.scheduleRetry();
        }
        stdout: StdioCollector {
            onStreamFinished: {
                if (fetch.location !== root.loc || !text.trim()) return;
                let j;
                try { j = JSON.parse(text); } catch (e) { root.scheduleRetry(); return; }
                const c = j?.current, d = j?.daily;
                if (!c || !d?.time?.length) { root.scheduleRetry(); return; }
                root.retryStep = 0;
                root.now = { temp: c.temperature_2m, feels: c.apparent_temperature, code: c.weather_code, wind: c.wind_speed_10m,
                    windDir: c.wind_direction_10m, gusts: c.wind_gusts_10m, humidity: c.relative_humidity_2m,
                    pressure: c.surface_pressure, rain: c.precipitation_probability, day: c.is_day === 1 };
                root.days = d.time.map((t, i) => ({ date: new Date(t), code: d.weather_code[i], max: d.temperature_2m_max[i],
                    min: d.temperature_2m_min[i], rain: d.precipitation_probability_max[i] }));
                // Open-Meteo возвращает местные строки без смещения в самих датах.
                const offset = j.utc_offset_seconds * 1000;
                const rise = Date.parse(d.sunrise?.[0] + "Z") - offset;
                const set = Date.parse(d.sunset?.[0] + "Z") - offset;
                root.sun = rise < set ? { rise: new Date(rise), set: new Date(set) } : null;
            }
        }
    }

    onLocChanged: {
        now = null;
        days = [];
        sun = null;
        retryStep = 0;
        retry.stop();
        Qt.callLater(refresh);
    }
    Component.onCompleted: refresh()

    Timer {
        interval: 30 * 60 * 1000
        running: root.loc !== ""
        repeat: true
        onTriggered: root.refresh()
    }
}
