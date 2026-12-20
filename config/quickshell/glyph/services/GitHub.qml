pragma Singleton

import Quickshell
import Quickshell.Io
import QtQuick

// GitHub contributions for the home widget: the last year as 53 weeks × 7 days, public and
// private. Private counts only appear when the profile setting "Include private contributions
// on my profile" is on (GitHub decides that, not us). Token from GITHUB_TOKEN or
// ~/.config/glyph/github-token, sent to curl through the environment, never argv: ps would show
// it. Prefs can save or remove that file (mode 600). One request an hour, exponential retry.
Singleton {
    id: root

    readonly property string tokenPath: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/glyph/github-token"
    readonly property string envToken: (Quickshell.env("GITHUB_TOKEN") || "").trim().split(/\s+/)[0] || ""
    readonly property bool fromEnv: envToken !== ""
    readonly property string fileToken: (tokenFile.text() || "").trim().split(/\s+/)[0] || ""
    readonly property string token: fromEnv ? envToken : fileToken
    property string pendingToken: ""

    // nested [week][day] = { date, count, level 0…4, future }; [] until the first good reply.
    // level follows GitHub: 1…4 by quarter of the year's busiest day.
    property var weeks: []
    property int total: 0          // cal.totalContributions: private ones included if the profile setting is on
    property int privateCount: 0   // restrictedContributionsCount, shown nowhere: it may already be in total
    property int todayCount: 0
    property int streak: 0         // consecutive days with a contribution, today (or yesterday) backwards
    property string login: ""
    property string today: ""
    property string note: "add token" // add token · loading · offline · check token · bad reply
    readonly property bool ready: weeks.length > 0

    FileView {
        id: tokenFile
        path: root.tokenPath
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
    }

    // ---- token file ----
    function saveToken(t) {
        const s = (t || "").trim().split(/\s+/)[0] || "";
        if (!s) { root.note = "add token"; return; }
        if (store.running) return;
        root.pendingToken = s;
        root.note = "saving";
        store.running = true;
    }

    function clearToken() {
        if (erase.running) return;
        root.note = "removing";
        erase.running = true;
    }

    Process {
        id: store
        // token travels in the environment, never argv; umask/chmod keep the file private
        command: ["sh", "-c", 'umask 077; d=$(dirname "$TOKEN_FILE"); mkdir -p "$d"; chmod 700 "$d"; printf "%s\n" "$TOKEN" > "$TOKEN_FILE"; chmod 600 "$TOKEN_FILE"']
        environment: ({ TOKEN: root.pendingToken, TOKEN_FILE: root.tokenPath })
        onExited: code => {
            root.pendingToken = "";
            if (code !== 0) { root.note = "save failed"; return; }
            tokenFile.reload();
            Qt.callLater(root.reset);
        }
    }

    Process {
        id: erase
        command: ["rm", "-f", root.tokenPath]
        onExited: {
            tokenFile.reload();
            Qt.callLater(root.reset);
        }
    }

    // ---- fetch ----
    readonly property string body: JSON.stringify({ query: "query { viewer { login contributionsCollection { contributionCalendar { totalContributions weeks { contributionDays { date contributionCount } } } restrictedContributionsCount } } }" })

    // $GITHUB_TOKEN comes from environment; the heredoc keeps the query out of argv too.
    readonly property string script: `exec curl -sf --proto '=https' --max-time 20 https://api.github.com/graphql -H "Authorization: bearer $GITHUB_TOKEN" -H "Content-Type: application/json" -H "User-Agent: glyph-rice" --data-binary @- <<'JSON'
${body}
JSON
`

    Timer {
        interval: 3600000
        repeat: true
        running: root.token !== ""
        onTriggered: root.refresh()
    }

    // 2 → 5 → 15 → 30 min, like Weather
    Timer { id: retry; onTriggered: root.refresh() }
    property int retryStep: 0

    function scheduleRetry() {
        if (!root.token) return;
        const delays = [120000, 300000, 900000, 1800000];
        retry.interval = delays[Math.min(root.retryStep++, delays.length - 1)];
        retry.restart();
    }

    function refresh() {
        if (!root.token) { root.note = "add token"; return; }
        if (fetch.running) return;
        root.note = "loading";
        fetch.running = true;
    }

    function reset() {
        retry.stop();
        root.retryStep = 0;
        fetch.running = false;
        if (!root.token) {
            root.weeks = [];
            root.total = 0;
            root.privateCount = 0;
            root.todayCount = 0;
            root.streak = 0;
            root.note = "add token";
        } else {
            root.weeks = [];
            root.total = 0;
            root.privateCount = 0;
            root.todayCount = 0;
            root.streak = 0;
            root.login = "";
            root.note = "loading";
            Qt.callLater(root.refresh);
        }
    }
    onTokenChanged: Qt.callLater(root.reset)
    // singletons have no owner to start us: the hourly timer may fire before the token binding is
    // ready, so ask once more when the object exists
    Component.onCompleted: Qt.callLater(root.reset)

    Process {
        id: fetch
        command: ["sh", "-c", root.script]
        environment: ({ GITHUB_TOKEN: root.token })
        onExited: code => {
            if (code === 0) return;
            root.note = code === 22 ? "check token" : "offline";
            root.scheduleRetry();
        }
        stdout: StdioCollector {
            onStreamFinished: root.ingest(text)
        }
    }

    function ingest(text) {
        const s = (text || "").trim();
        if (!s) return; // exited handles the failure
        let j;
        try { j = JSON.parse(s); } catch (e) { root.note = "bad reply"; root.scheduleRetry(); return; }
        if (j.errors?.length) { root.note = "api error"; root.scheduleRetry(); return; }
        const v = j?.data?.viewer;
        const cal = v?.contributionsCollection?.contributionCalendar;
        if (!v || !cal?.weeks?.length) { root.note = "no data"; root.scheduleRetry(); return; }

        root.login = v.login ?? "";
        root.privateCount = v.contributionsCollection.restrictedContributionsCount ?? 0;
        root.total = cal.totalContributions ?? 0;
        root.today = new Date().toISOString().slice(0, 10);
        // flatMap/flat are missing from Qt's JS engine: flatten by hand
        let max = 1;
        for (const w of cal.weeks)
            for (const d of w.contributionDays)
                if (d.contributionCount > max) max = d.contributionCount;
        root.weeks = cal.weeks.map(w => w.contributionDays.map(d => ({
            date: d.date, count: d.contributionCount,
            level: d.contributionCount === 0 ? 0 : Math.max(1, Math.min(4, Math.ceil(4 * d.contributionCount / max))),
            future: d.date > root.today
        })));

        // today 0 doesn't break yesterday's streak
        const days = [];
        for (const w of root.weeks) for (const d of w) days.push(d);
        let i = days.length - 1;
        while (i >= 0 && days[i].future) i--;
        root.todayCount = i >= 0 ? days[i].count : 0;
        if (i >= 0 && days[i].count === 0 && days[i].date === root.today) i--;
        let st = 0;
        while (i >= 0 && days[i].count > 0) { st++; i--; }
        root.streak = st;

        root.note = "";
        retry.stop();
        root.retryStep = 0;
    }
}
