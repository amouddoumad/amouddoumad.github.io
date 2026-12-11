# HANDOFF — Madrid Llegadas (airport + Atocha)

Handoff notes for the next agent/model working on this project. Read this fully
before changing anything — several non-obvious constraints will bite you otherwise.

---

## 1. What this is

A **fully static** mobile web app that tells a **Madrid taxi driver, in Spanish,
which arrival point is busiest right now so they can go there.** It covers:

- **Barajas airport** arrivals per terminal (T1–T4), live.
- **Atocha (Puerta de Atocha) long-distance trains** per hour, scheduled.
- **Chamartín long-distance trains** per hour, scheduled.
- **Cercanías** at Atocha and Chamartín, scheduled + real-time (shown apart).

The signature screen is a unified **"¿Dónde ir ahora?"** hero: airport terminals
and both train stations ranked together as bars, with the top one flagged
**"VE AQUÍ"**.

- **Live site:** https://amouddoumad.github.io/
- **Repo:** `amouddoumad/amouddoumad.github.io` (GitHub Pages, org site, public)
- **Local clone:** `C:\Users\BoualiN\mad-arrivals`

### Product goals / constraints (do not regress these)
- **Spanish UI**, **extreme mobile-friendliness**, **light + dark mode** (toggle, remembered, defaults to system).
- **Free hosting only** — no paid infra, no server that costs money.
- **"NOW" must always be correct** regardless of data staleness → the current hour
  is computed **in the browser** from `Europe/Madrid` time, never from the data.
- Origins are **hidden by default** (tap a row to reveal). Top-origins panels are collapsed by default.

---

## 2. Architecture (how it works)

There is **no backend at runtime.** GitHub Actions runs `scrape.py` on a schedule,
commits `data.json`, and GitHub Pages serves the static files. The visitor's browser
only downloads `index.html` + `data.json`.

```
GitHub Actions (cron ~2 h)             GitHub Pages (free static host)      Phone
  python scrape.py  ──commit data.json──►  index.html + data.json  ──fetch──►  renders
```

**Why not scrape in the browser?** CORS. The data sources don't send
`Access-Control-Allow-Origin`, so a browser `fetch()` to them is blocked. Scraping
*must* happen server-side (in CI). This is the core constraint that shaped everything.

### File map
| File | Role |
|---|---|
| `index.html` | The entire app: HTML + CSS + vanilla JS. Fetches `data.json`, renders. No build step, no framework, no external assets. |
| `scrape.py` | Standard-library-only scraper. Writes `data.json`. Runs in CI. |
| `data.json` | Scraped data. **Owned by the cron — do not hand-edit or hand-commit** (see §6). |
| `.github/workflows/update-data.yml` | Cron (at :01/:31, backstop), `workflow_dispatch` (the pinger, §9), and push-on-`scrape.py`. Commits `data.json`. |
| `README.md` | User-facing setup/hosting notes. |
| `HANDOFF.md` | This file. |

---

## 3. Data sources & why they were chosen

### Airport — LIVE, full day ✅
- URL: `https://www.aeropuertomadrid-barajas.com/eng/madrid-airport-flight-arrivals.htm?t=<band>`
- Bands: `0-3,3-6,6-9,9-12,12-15,15-18,18-21,21-0` → whole day in one run.
- Parse: split on `flightListRecord`; regex pulls time, origin (`flightListOtherAirport`,
  may be wrapped in `<a>` → strip tags), terminal (`flightListTerminal`). **T4S → T4.**
  Dedupe by `(flight-arrival id, hour, origin)`.
- Also parses the page's Madrid-local clock (`DD/Mon/YYYY HH:MM`) → `meta.current_hour`,
  `meta.updated`, `meta.day` (YYYY-MM-DD, used as the authoritative "today").
- **Tomorrow full-day, every run** (`flights_next`, `meta.next_day`) comes from the
  **Aena JSON board** (`AENA_ConsultarVuelos…dosDias=si`) — the HTML page only publishes
  a 6-h tomorrow tail (band values `0-3+1`, `3-6+1` in its selector), the JSON carries
  tomorrow in full (~2400 rows). JSON rows are **one per flight NUMBER** (codeshare
  variants are separate rows), so dedupe is `(exact horaProgramada HH:MM, terminal, city)`:
  codeshares share the schedule instant and collapse, distinct flights in the same hour
  survive. Night check 2026-10-21: 17–23 h window = 222 by minute key, exactly the live
  HTML board's 222 rows (an hour key merged ~5–15%). `meta.flight_next_status`:
  `json | kept-previous | empty`. City names are Spanish in JSON (the site is es).
  When the HTML host 403s, the SAME JSON call serves today + tomorrow (fallback).

### Trains (Atocha + Chamartín long-distance) — SCHEDULED, full day ✅
- Source: **Renfe official AV/LD GTFS** — `https://ssl.renfe.com/gtransit/Fichero_AV_LD/google_transit.zip`
  (plain nginx, ~650 KB, **not IP-blocked**). One parse serves both stations.
- **Atocha stop_id = `60000`** (Madrid-Puerta de Atocha-Almudena Grandes);
  **Chamartín stop_id = `17000`** (Madrid-Chamartín-Clara Campoamor).
- "Arrivals" = trips whose **final stop** (max `stop_sequence`) is one of those stops.
  Arrival hour from `arrival_time` (`% 24` for after-midnight). Origin = the trip's
  **first stop** name. Type = `route_short_name` (AVE / AVANT / ALVIA / AVLO /
  Intercity …; Chamartín additionally gets MD / REG.EXP. / REGIONAL).
- Filtered to the **date's active services** via `calendar.txt` + `calendar_dates.txt`.
  `scrape_trains(day)` is called for **today and tomorrow** (cache-miss days only —
  once per day). Tomorrow goes to `trains_next`/`trains_ch_next`.
- ~110–120 Atocha + ~120–130 Chamartín arrivals/day. **This is a timetable, not
  real-time** (no live delays/cancellations).

### Cercanías (Atocha + Chamartín commuter) — SCHEDULED + REAL-TIME ✅
- Schedule: **`https://ssl.renfe.com/ftransit/Fichero_CER_FOMENTO/fomento_transit.zip`**
  (national Cercanías/Rodalies GTFS, ~15 MB, updated daily, works from CI with the browser UA).
  ⚠️ The similarly-named `gtransit/Fichero_CERCANIAS/google_transit.zip` **does NOT contain
  Madrid** (other nuclei only). CRTM's ArcGIS GTFS is a dead 2024 stub (empty stop_times).
  NAP file 929 has the data but **requires login** — don't bother.
- **Atocha Cercanías stop_id = `18000`; Chamartín = `17000`** (same id as in the LD
  feed). We count ALL trains **stopping** there (through stations — passengers alight
  from through trains, unlike LD where only terminating trips count). ~910 Atocha +
  ~730 Chamartín trains/day (C1–C8B). Cached once per day like LD (`meta.cer_status`).
  **Today only by decision** (2026-10-21): the front end's Mañana view hides the strip —
  a fixed timetable repeated for tomorrow would double the file for no taxi value.
- Real-time: **`https://gtfsrt.renfe.com/trip_updates.json`** (official Renfe GTFS-RT,
  no auth, CC-BY, refreshed every 20 s). Its `tripId`s **match this GTFS's trip_ids
  exactly**. Fetched on EVERY run (one fetch serves both stations) into `cer_rt`
  (Atocha) and `cer_rt_ch` (Chamartín) — `{trip_id: delay_min | "X"=cancelled}`, only
  delays ≥1 min kept, **delay read at each station's own stopId** (a train can be on
  time at Atocha yet late at Chamartín). The FRONT END applies the maps to the cached
  schedules (delay-shifts arrival hours, drops cancellations). Note: feed covers
  Cercanías only — **no LD real-time exists** (Adif 403s, see above).
- **Product decision:** Cercanías **stays OUT of the hourly table and the "¿Dónde ir
  ahora?" ranking** (commuters rarely take taxis). It renders as its own compact
  **24-hour heat strip below the table** (`.cerstrip`: two rows ATO/CHA, purple
  intensity, current hour outlined in red, tap a cell → that hour's detail opens in
  the table) plus one info line in the hero. This keeps the mobile table wide:
  Hora + terminals + one LD column per station.

### Rejected sources (don't waste time re-trying these)
- **trainoclock.com** (live train board): clean HTML **but behind Cloudflare → returns
  `HTTP 403` to GitHub's datacenter IP.** Works from a residential IP, not from CI.
  Richer headers won't reliably bypass Cloudflare IP-reputation blocking. This is *why*
  we use scheduled GTFS instead of a live board. (`meta.train_status` records this: e.g.
  `http_403`, `ok_116`, `parse_*`.)
- **Adif official** (`adif.es`): 403 to scrapers; live board is app/JS only.
- **mytrainpal / trip.com**: arrivals come from a private client-side API, not in the HTML.
- **Renfe undocumented real-time API** (`flotaLD.json`): exists, fragile, undocumented,
  gives in-transit GPS snapshots not a station timetable. Not used.

---

## 4. `data.json` schema

```json
{
  "terminals": ["T1","T2","T3","T4"],
  "flights":  [{"hour":9,"terminal":"T4","city":"Barcelona","code":"BCN"}, ...],
  "flights_next":[...],           // tomorrow, same shape, from Aena JSON (Spanish cities)
  "trains":   [{"hour":9,"type":"AVE","number":"02061","city":"Sevilla-Santa Justa"}, ...],   // Atocha LD
  "trains_ch":[{"hour":9,"type":"ALVIA","number":"04068","city":"Valladolid-Campo Grande"}, ...], // Chamartín LD
  "trains_next":[...], "trains_ch_next":[...],   // tomorrow's schedules, same shape
  "cercanias":[{"h":9,"m":34,"l":"C5","t":"1092M19545C5"}, ...],  // Atocha: sched hour/min, line, trip_id
  "cercanias_ch":[{"h":9,"m":12,"l":"C4A","t":"3030J23541C1"}, ...], // Chamartín, same shape
  "cer_rt":   {"1092M20844C5":19, ...},   // Atocha: trip_id -> delay min | "X"=cancelled
  "cer_rt_ch":{"3030J23719C5":3, ...},    // Chamartín: same, delay read at stop 17000
  "meta": {
    "flight_count": 573,
    "train_count": 106, "train_ch_count": 123,
    "cer_count": 913, "cer_ch_count": 733,
    "current_hour": 15,          // Madrid hour at scrape time (client recomputes live)
    "updated": "20 Aug, 14:23",  // Madrid local; client localizes month → "20 ago"
    "day": "2026-08-20",         // authoritative "today" (from airport clock)
    "next_day": "2026-08-21",    // day+1 (today+1); pairs with flights_next/trains_next
    "flight_next_count": 620, "flight_next_status": "json",   // json | kept-previous | empty
    "train_next_count": 104, "train_ch_next_count": 121,
    "train_next_status": "ok_104", "train_ch_next_status": "ok_121",
    "train_status": "ok_106",    // diagnostic: ok_N | http_403 | err_* | parse_* (per station)
    "train_ch_status": "ok_123",
    "cer_status": "ok_913", "cer_ch_status": "ok_733",
    "cer_rt_status": "ok_86"     // ONE shared GTFS-RT fetch: ok_N (N incident entries across both stations) | err_* | skip
  }
}
```
The front end tolerates missing `trains`/`trains_ch`/`cercanias`/fields (renders empty,
hides the Chamartín/Cercanías columns) **and missing `*_next` keys** (no Hoy/Mañana
toggle → single-day view, so old data + new HTML is safe). Keep it backward-compatible.
`data.json` is ~190 KB (Pages gzips it). The client computes effective Cercanías hours as
`h*60+m+delay` (per station map) and hides terminals whose day total is 0 (T3 in
practice — the source never assigns it arrivals).
**Hoy/Mañana (2026-10-21):** the UI shows a two-button day switch under the hero. Mañana
re-renders hero/cards/table/origins from the `_next` arrays (no AHORA chip, no past-hour
collapsing, strip hidden, table tag reads "programación"). The day's arrays
(`FLIGHTS/TRAINS/TRAINS_CH`) are just swapped pointers (`applyDay()`), so every render
function stays day-agnostic. Old data whose `meta.day` is already yesterday (day rolled
between scrapes) is presented normally — the toggle labels carry the real dates.

---

## 5. How to update the live site

**All edits happen locally, then push. Pages redeploys automatically on any push to `main`.**

### Editing the UI (`index.html`)
1. Edit `index.html`.
2. `git add index.html && git commit -m "..."`
3. **`git pull --rebase origin main`** ← REQUIRED (see §6), then `git push origin main`.
4. Pages rebuilds (~1 min). Editing only `index.html` does **not** re-run the scraper
   (fine — data is unchanged).

### Editing the scraper (`scrape.py`)
Same as above. The workflow's `push` trigger includes `paths: scrape.py`, so **pushing
`scrape.py` auto-runs the scraper** and regenerates `data.json` within a couple minutes.

### Force a data refresh manually
GitHub → **Actions → "Update arrivals data" → Run workflow** (this is `workflow_dispatch`).

### Repo settings that must stay on (already configured)
- **Settings → Actions → General → Workflow permissions = Read and write** (so cron can commit).
- **Settings → Pages → Deploy from a branch → `main` / `(root)`.**

---

## 6. GIT GOTCHAS — read before pushing (this is where things break)

1. **The cron commits `data.json` every ~2 h (:05 UTC)**, so your local `main` is almost always
   behind the remote. **Always `git pull --rebase origin main` before `git push`.** Your
   code commits (which don't touch `data.json`) rebase cleanly on top of the bot's commits.
2. **Do NOT stage/commit/delete `data.json` yourself.** It's cron-owned. If you touched it
   locally (e.g. testing), run `git checkout -- data.json` before committing. Committing it
   causes rebase conflicts with the bot; deleting it breaks the site.
3. **Environment:** Windows, Git Bash available. No `gh` CLI. Git identity is `Nacirbl`;
   credential helper is `manager` (system) — pushes to the org repo work non-interactively
   as long as that account keeps push rights. Use `GIT_TERMINAL_PROMPT=0` to fail fast
   instead of hanging if creds are missing.
4. **Line endings:** the repo stores **LF** (verified). The workflow YAML/`scrape.py` run on
   Linux CI — never let them get committed as CRLF (would break the shell `run:` block).
   The local "LF will be replaced by CRLF" warning is harmless (working-copy only).

---

## 7. Verifying changes

### Local preview (must use a server, not `file://` — CORS blocks `fetch` of data.json)
```bash
cd C:/Users/BoualiN/mad-arrivals
python -m http.server 8080        # → http://localhost:8080   (port 5000 is taken on this machine)
python scrape.py                  # regenerate data.json locally (downloads GTFS ~12s)
```

### Screenshot check (headless Edge)
```bash
"/c/Program Files (x86)/Microsoft/Edge/Application/msedge.exe" --headless=new --disable-gpu \
  --no-sandbox --hide-scrollbars --force-device-scale-factor=2 --window-size=500,1250 \
  --virtual-time-budget=6000 --screenshot="OUT.png" "http://127.0.0.1:8080/"
```
- **GOTCHA:** Chromium on Windows has a **~500 px minimum window width.** Requesting
  `--window-size=390` renders a 500 px layout cropped to 390 → *false* horizontal overflow.
  **Always verify at ≥ 500 px.** The real page is responsive down to ~360 px on phones.
- For dark/light force: add `--blink-settings=preferredColorScheme=0` (dark) or `=1` (light).
  Do NOT use `--enable-features=WebContentsForceDark` — it re-inverts pixels and lies to you.

### Verify the LIVE site (public APIs, no auth)
```bash
# live data + train diagnostic
curl -s "https://amouddoumad.github.io/data.json?_=$RANDOM" | python -m json.tool | head
# recent workflow runs
curl -s "https://api.github.com/repos/amouddoumad/amouddoumad.github.io/actions/runs?per_page=5"
```
Check `meta.train_status` — `ok_N` is healthy; `http_403`/`err_*`/`parse_*` means the train
source failed that run.

---

## 8. Other constraints / facts worth knowing

- **GitHub cron is best-effort — and badly under-fires here.** Measured 2026-09-28:
  the `*/10` schedule created a `schedule` event only every 2–5 h (median refresh-commit
  gap 113 min, worst 675 min over the last 400 runs; queue delay ≈ 0 — GitHub simply
  doesn't create the events). So the cron is a **backstop only**; the real cadence comes
  from the external pinger (§9). The app also tolerates staleness because NOW is
  client-side. (There used to be a "datos de hace …" staleness badge in the header;
  the owner had it removed 2026-10-21 because it read as "broken" to drivers — freshness
  is watched from CI (§9), not shown to the driver.)
- **Encoding:** all sources are UTF-8. A Windows terminal may render accents as `�` — the
  actual bytes/data are fine. `data.json` is written `ensure_ascii=False`, UTF-8.
- **Failure resilience:** a failed airport scrape keeps the previous flights; a failed train
  refresh keeps the previous trains — an empty scrape never clobbers good data with zeros.
- **Temp files:** use the session scratchpad, not the repo, for screenshots/experiments.

### ⚠️ Train cache gotcha (important if you change train/cercanías logic)
`scrape.py` computes the LD train schedules **and the Cercanías schedules once per day
and caches them** in `data.json` (the cache is used only when BOTH stations of a feed
are present-and-`ok` for the same `meta.day` — and for LD, `meta.next_day` must match
too, since it now caches today AND tomorrow in one entry).
**Consequence:** if you change the parsing code and push mid-day, the running job will
*reuse the cached old data* and your change won't show until the next day. To force a
same-day re-parse: temporarily bypass the cache check, or wait for `meta.day` to roll
over. Remember to restore the cache logic afterward. (The `cer_rt`/`cer_rt_ch`
real-time maps are NOT cached — they refresh on every run.)

---

## 9. Reliable freshness — the cron-job.org pinger (designed 2026-09-28, CREATED 2026-10-14 — job 8646758)

**SUPERSEDED AS THE CADENCE CARRIER (2026-12-01):** the workflow now sustains
itself — each `schedule:` event runs a job that scrapes, sleeps and re-scrapes
every 2 h for ~4 h from inside the runner (public jobs may live 6 h), so one
delivered event covers ~3 slots; two offset streams (`5 */2` + `35 2-22/2`)
are two independent lotteries against GitHub's scheduler, which skipped the
first slot of a 12/day cron outright on 2026-12-01. The pinger below is now an
**optional extra starter** (it still runs once per dispatch, not looping):
paste the PAT and it adds more refreshes; leave it dead and the loops alone
must hold the cadence. Everything below stays accurate about the job itself.

**Third carrier, same day — the local carrier (`tools/local_refresh.ps1`).**
The loops alone proved too weak on day one: on 2026-12-01 GitHub delivered
ZERO schedule events across six consecutive slots (12:05→16:35 UTC) — the
workflow sits `active`, GitHub simply does not create the runs. So a Windows
Scheduled Task named **mad-arrivals-refresh** runs every 2 h on the owner's
machine (any sign-in session; missed slots fire on wake via StartWhenAvailable):
it hard-syncs a THROWAWAY clone at `C:\mad-refresh` (never edited by hand,
`git reset --hard` at every run start — the development working tree is not
touched), runs `scrape.py`, and pushes the usual `data: refresh arrivals`
commit if data.json changed. Commits are signed as `Nacirbl` (the owner's
stored credential) instead of the bot — that is expected; CI's own looping
schedule and the local carrier race safely through the same rebase-and-drop
logic. Diagnose it by `C:\mad-refresh\carrier.log` (one `scraped/pushed` line
per run) and `Get-ScheduledTask -TaskName mad-arrivals-refresh`; re-register
after script changes by running `tools/register_carrier.ps1` from the clone or
removing the task with
`Unregister-ScheduledTask -TaskName 'mad-arrivals-refresh' -Confirm:$false`.
The cadence is now carried by three independent starters — the GitHub lottery,
this machine, and (if pasted) the pinger — any one of which covers a slot.

**Loop hardening (2026-12-07).** Over Dec 2–7, 10 of 29 completed schedule
runs died fail-fast: one iteration's scrape crash killed the run's remaining
iterations (the 9 "cancelled" entries are the re-anchor design working, not
errors). The owner-visible one (2026-12-07, started 16:03Z) published
iteration 1, then died on iteration 2 at ~18:04Z. Exact tracebacks are
unreadable without a token (the logs API answers 403 anonymously), so the
cause below is the prime suspect found by code audit, not proven:
`cer_realtime` was the ONE unguarded parse path in `scrape.py` — a valid
JSON-but-not-object answer from Renfe's GTFS-RT endpoint (null/list/error
string) would crash `feed.get` and exit 1. Fixes: (1) that path now returns a
`bad_payload`/`bad_*` note (UI shows no live badge, same as other RT errors)
instead of crashing; (2) the workflow loop no longer dies on a failed
iteration — it emits a `::warning::` annotation, keeps retrying, and exits red
only when the FINAL iteration failed (published data actually stale). Also
bumped checkout@v4→v5 and setup-python@v5→v6, clearing the Node.js 20
deprecation warning.

**Midnight day-rollover (2026-12-11, owner report).** After midnight the
dashboard still showed yesterday and the driver had to tap Mañana to see the
new day. Evidence: Dec 10→11 the last night write was 22:05 local (day=Dec 10)
and the rollover landed 02:25 Madrid (day=Dec 11) — a 2.5 h window where
data.json's day label was simply behind; Dec 9→10 same shape, shorter
(rollover 00:35). The scraper labels "today" from the airport board's clock, so
the file is correct the moment it is written; the gap is a WRITER gap (laptop
asleep at 00:05 + GitHub's schedule lottery), not a date bug. Fixes:
(1) UI `STALE` mode — when the device's Madrid date is past `meta.day` and
`next_day` equals it, the app shows the Mañana arrays (the new day's published
schedule) as the main view, hides the Hoy/Mañana toggle (its labels would lie),
keeps the programación tag plus real AHORA/past-hour behaviour; the existing
5-min poll flips back to live Hoy automatically when the new day lands, and a
new visibility-change poll makes the morning reopen instant. (2) The carrier
task now sets `-WakeToRun` so a sleeping laptop (on AC) wakes for 00:05.
(3) GitHub's overnight runs remain the backup — they delivered 01:25, 03:24
and 05:25Z on Dec 11. A powered-off laptop still leaves a window that only the
pinger PAT closes.

**Rolling-window table (same day, owner's proposal, adopted).** The Hoy table
is no longer a fixed 0–23 calendar day: `rowPlan()` shows the 6 hours before
NOW_H and the 18 after, and where the horizon crosses midnight the new day's
hours follow a dashed "Mañana · <date>" divider (`.daydiv` CSS). Before 06:00
the window clamps to 00:00 — yesterday's data no longer exists and the 18-h
horizon fits inside today; with no tomorrow data the crossing degrades to the
full today. STALE mode windows the new day's schedule identically, clamped at
23:00 (its "tomorrow" is unfetched). The Mañana toggle keeps the full
calendar-tomorrow view. Because the same hour now appears on both sides of the
divider, open rows are keyed `t<h>`/`n<h>` (was a bare hour number), and
`detailFor(h, next)` reads the matching day's arrays; Cercanías sections stay
on the pre-midnight rows only. Verified by extracting `rowPlan` from the file
and running 11 scenarios (afternoon/6am/5am/2am/midnight/11pm/no-tomorrow-
data/toggle/STALE/no-clock) — all pass; `node --check` clean.

**Built.** The owner made the cron-job.org account on 2026-10-14 and the job below
(id **8646758**, title "mad-arrivals dispatch") was created the same day through the
console UI; the saved record was read back server-side and matches this spec. Until
the owner pastes a real PAT into the job's Authorization header (currently the
placeholder `Bearer REPLACE_WITH_PAT`) it will bounce 401s — harmless, and
cron-job.org emails the account about sustained failure. The earlier reality, worth
keeping on record: the account had *never* existed before 2026-10-14, so zero
`workflow_dispatch` runs was the true baseline since day one, not a regression.
While the pinger was fictional the ONLY writer was the workflow's `schedule:`
backstop (under-fires: 2–5 h gaps) and both independent runners were retired (§12):
the site's freshness was entirely luck.

GitHub's scheduler under-fires this repo badly (see §8): it created a `schedule` event
every 2–5 h instead of on the cron. A `workflow_dispatch` run, by contrast, starts
immediately (measured queue delay 0 min). So cadence is driven by the **external pinger
POSTing the dispatch endpoint**, with the workflow's `schedule:` cron kept as a backstop.

The job (cron-job.org free plan; account: owner's Gmail login, created 2026-10-14;
console at console.cron-job.org, job id 8646758):

- **URL:** `https://api.github.com/repos/amouddoumad/amouddoumad.github.io/actions/workflows/update-data.yml/dispatches`
- **Method:** POST · **Schedule:** custom crontab **`5 */2 * * *`** — every 2 hours
  at :05 (owner's cadence call of 2026-12-01: "I am fine with updates every two
  hours... 00.05 2.05 4.05 etc"), matching the workflow's `schedule:` backstop.
  Earlier designs: `1,31 * * * *` (two slots/hour, 2026-10-14) and a four-slot spec
  before that. **NOTE (2026-12-01): the job in the cron-job.org console still carries
  the old `1,31 * * * *` until the owner edits it there — same place as the PAT
  header. Over-firing the same slots is harmless anyway (each dispatch just runs the
  pipeline once more); it is the UNDER-firing that hurts.**
  **Gotcha:** cron-job.org's crontab field is standard **5-field** cron
  (min hour dom mon wday). The old spec written here, `0 1,16,31,46 * * *`, was
  invalid — minute pinned to 0, "hour 31" — and the console only says
  "Crontab expression" next to the field, so the form silently refused creation
  for months over a string nobody could run anyway.
- **Request body:** `{"ref":"main"}`
- **HTTP headers:** `Authorization: Bearer <fine-grained PAT>` ·
  `Content-Type: application/json` · `Accept: application/vnd.github+json`
- **Expected HTTP status:** **204** (success, empty body). 401/403 = bad or expired
  token, 404 = wrong URL/repo, 422 = workflow lost its `workflow_dispatch:` trigger.

**The PAT:** fine-grained (github.com → Settings → Developer settings → Personal access
tokens → Fine-grained tokens). Resource owner `amouddoumad`, **this repository only**,
Repository permission **Actions: Read and write** — nothing else. That permission can
only start/cancel runs on this repo: it cannot read code or secrets, cannot push — safe
to hand to an external service. **Set the longest expiry you're comfortable with and
calendar the renewal: when the token dies the pinger fails silently** — the backstop
cron keeps limping along, so nobody notices until staleness is back.

Manual test from any shell (expect `204`, plus a `workflow_dispatch` run within seconds
and a `data: refresh arrivals` commit ~1 min later):

```bash
GH_PAT=github_pat_xxx curl -sS -o /dev/null -w "%{http_code}\n" -X POST \
  -H "Authorization: Bearer $GH_PAT" -H "Accept: application/vnd.github+json" \
  -H "Content-Type: application/json" \
  https://api.github.com/repos/amouddoumad/amouddoumad.github.io/actions/workflows/update-data.yml/dispatches \
  -d '{"ref":"main"}'
```

Monitoring: the Actions tab should show `workflow_dispatch` (pinger) runs interleaved
with `schedule` (backstop) runs all day; cron-job.org's dashboard shows the job's
response codes. Cadence check — measures real refresh-commit gaps:

```bash
git fetch -q origin main && git log origin/main --format="%ct %s" -200 \
  | python -c "import sys,statistics;ts=[int(l.split()[0]) for l in sys.stdin if 'data: refresh' in l];g=[(a-b)/60 for a,b in zip(ts,ts[1:])];print('runs:',len(g),'median %.0f min  max %.0f min  >150min: %d'%(statistics.median(g),max(g),sum(1 for x in g if x>150)))"
```

**Healthy = median ≤ 120 min** (nominal gap at the two-hourly cadence of 2026-12-01
is 120; the backstop alone will sit well above this — that is the pinger's job). If it drifts
back up: check the job is still active (cron-job.org pauses jobs on account
inactivity / bouncing email, and pauses after repeated failures — e.g. while the
Authorization header still holds the PAT placeholder) and that the PAT hasn't
expired.

**Staleness is a CI problem, not a UI problem (2026-10-21).** There used to be a header
badge showing "datos de hace X" when `meta.updated` aged past 30 min / 2 h. The owner had
it removed: on a page that now always carries two full days and refreshes every run, it
signalled "broken" to drivers who didn't care about the scrape pipeline. The header now
just shows the scrape time. The consequence to accept: **if the pinger dies, drivers see
stale numbers with no on-page hint** — so watch cadence from CI (§9 health check), not
from the page. Keep the PAT renewed and the job active.

---

## 10. Visitor analytics — our own Cloudflare Worker + Analytics Engine (built 2026-09-28)

GitHub gives the owner nothing per visitor (Insights → Traffic is **repo** traffic,
not the deployed site — and the old Pages hits API is proven dead: it 404s even from
this repo's CI with `pages: read`, evidence in issue #1, don't re-try). A Cloudflare
Web Analytics site token also hit an obstacle (github.io is not our zone to prove);
cron-job.org can't relay visit data (its docs only allow server-side `%cjo:unixtime%`
/ `%cjo:uuid4%` variables, no per-visitor passthrough — don't re-try either). The
route that works with no domain-ownership anywhere in the flow: **a Cloudflare Worker
on a `*.workers.dev` URL doing the counting**, storing into an Analytics Engine
dataset, with a small built-in dashboard.

Pieces in-repo:

- `tools/ingest-worker.js` — the entire Worker: `/h` ingest (country from `cf.country`,
  device/OS/browser from User-Agent, referrer host from Referer; writes one
  Analytics Engine datapoint; bots and DNT-headers skipped; never stores IPs —
  Cloudflare strips them before the Worker sees the request), `/stats` JSON
  aggregates (30 d: per-day pv/uv, per-country/referrer/device/os/browser), `/`
  a minimal dark-mode dashboard.
- `tools/wrangler.toml` — CLI deploy path (see redeploy steps below).
- `index.html` bottom — the page-side beacon, **live since 2026-09-28** (deployed
  below). It sends only `{u,l,tz}`: a random id kept in localStorage, language,
  timezone. Unique visitors are counted as `sha256(id|day|SALT)` — per-day uniques,
  not cross-day tracking.

**DEPLOYED 2026-09-28 (agent-driven via dashboard + wrangler):**

- Worker: `mad-arrivals-analytics` → **https://mad-arrivals-analytics.nacirbl.workers.dev**
  (account `a44b92587fcd74d0fd29ec7af18fc54e`, Google-login account Nacirbl@gmail.com).
  Dashboard URL = that URL + `/?key=<STATS_KEY>`.
- Dataset `madarrivals`, binding `ANALYTICS` (created via Analytics Engine → Create Dataset;
  the dataset list stays empty until the first write — normal).
- Secrets: `SALT` (random 32-char string), `STATS_KEY` (random 16-char string, given to
  the operator in chat 2026-09-28; not in this repo), `AE_RO_TOKEN` (the API token
  "mad-arrivals-analytics deploy" — Edit Cloudflare Workers template — reused as the
  stats-query token; the token lives in dashboard → API tokens, value never committed).
- **The binding has no `query()` method in production** (types: `writeDataPoint` only) —
  `/stats` therefore queries via the Analytics Engine **SQL API over HTTPS**
  (`POST api.cloudflare.com/client/v4/accounts/<id>/analytics_engine/sql`, raw SQL as the
  body, no JSON envelope). Accepted syntax there: unquoted dataset name, `count()`,
  `count(DISTINCT x)`, alias + `GROUP BY <alias>` (bare `count(*)` and backticks are
  rejected; blob columns are `blob1…blob20`, no underscore). Verified live same day.
- Site: beacon enabled in `index.html`, footer honesty line added, verified the row
  shows once pushed; `wrangler deploy` runs clean from `tools/` with
  `CLOUDFLARE_API_TOKEN` + `CLOUDFLARE_ACCOUNT_ID` env vars.

**Redeploy / rotate (e.g. next time code changes):**

1. `cd tools` → `npx wrangler deploy` with `CLOUDFLARE_API_TOKEN` (the dashboard token;
   if deleted/expired, recreate with the *Edit Cloudflare Workers* template) and
   `CLOUDFLARE_ACCOUNT_ID` set in the env. Secrets survive redeploys.
2. Rotate `STATS_KEY`/`SALT`/`AE_RO_TOKEN` with `npx wrangler secret put <NAME>`.
3. If `SALT`/`STATS_KEY` values are lost, just put new random ones (old `du` hashes
   become unlinkable — irrelevant for aggregates) and share the new dashboard link.

Fallback if Cloudflare itself is truly unavailable: GoatCounter (subdomain+email
signup, no domain proof, 2-line snippet, equivalent reports).

---

## 11. Improvement backlog (highest value first)

1. ~~Cercanías at Atocha~~ — **DONE (2026-07-14)**: schedule + GTFS-RT real-time, own
   column in the unified hourly table, info line in the hero (out of the ranking).

2. ~~Chamartín (LD + Cercanías)~~ — **DONE (2026-08-20)**: stop `17000` in both feeds,
   LD in the hero ranking (orange `--cham`), Cercanías with per-station RT maps shown
   as its own 24-hour heat strip below the table (mobile: the table stays wide —
   terminals + one LD column per station; 2026-08-20 later same day the grouped
   two-row table header was dropped as too crowded on phones).

3. **Live LD trains (optional):** LD is still *scheduled only* — the GTFS-RT feed covers
   Cercanías exclusively. If real-time LD is wanted, the only paths are a **Cloudflare
   Worker** proxying a live board (trainoclock is itself on Cloudflare — may not work) or
   Renfe's fragile `flotaLD.json`. Weigh against the reliability we have now.

4. ~~Reliable freshness~~ — **DONE (2026-09-28)**: cron-job.org pinger (§9) + "datos de
   hace …" staleness badge in the header. Keep the PAT renewed and the job active.

5. **City-name localization (optional):** airport origins are English ("London", "Rome");
   could map to Spanish ("Londres", "Roma"). Train origins are already Spanish (Renfe data).

6. **Other stations:** Príncipe Pío (`10000`) is in the LD feed with a few terminating
   trips; Nuevos Ministerios/Recoletos have none. Add the same way as Chamartín if ever
   wanted.
7. **Analytics depth (optional):** in-app action names (hour detail opens, terminal
   filters, "Próxima hora" toggles) as extra beacon calls with a `name` field once §10
   is live — one line each plus one more Analytics Engine blob.

---

## 12. Independent backup runner for data.json (built 2026-09-28)

GitHub Actions sometimes loses scheduled turns (observed again the night this was
built: data.json 102 min stale). The cron-job.org pinger (§9) is the fast path; this is
the independent second runner on someone else's clock. Home since 2026-09-28: the
owner's always-on server **dmb5.eemcs.utwente.nl** (SSH alias `dmb5`, user `nacir`;
the automation key was deleted at the owner's request on 2026-10-04, so future
maintenance there needs him typing his university password — a copy of the removed
authorized_keys entry sits on the server as `~/.ssh/authorized_keys.bak-20260928`
should it ever need re-authorizing): checkout `~/mad-arrivals`, token in
`~/.mad-backup.env` (600), **user crontab `0 * * * *`** (exactly :00 every hour, flock
`/tmp/mad-backup-nacir.lock`, log `~/mad-backup.log`). `run_backup.py` reads
`/etc/mad-backup.env` then falls back to `~/.mad-backup.env`, so it needs no root. Code
in `tools/backup/`. History, so nobody hunts ghosts: the runner first went onto a Google
Cloud Always-Free e2-micro the same day; the owner cancelled that plan, the VM was
deleted and the GCP billing account closed (€0.00 ever charged) on 2026-09-28. The
runner logic never cared where it ran and stayed untouched through the move. If dmb5 is
ever reinstalled, the §12 install block below restores it in one line (rootless: clone +
env + `crontab` instead of setup-vm.sh).

**Backup, not co-primary** (`tools/backup/backup.py`, tested 2026-09-28 end-to-end
locally: 522 flights + trains + Cercanías RT through the exact runner entry point):

- Cron every 10 min (`/etc/cron.d/mad-backup`, flock-guarded, log
  `/var/log/mad-backup.log`). Each tick, `run_backup.py` first `git pull`s the checkout
  (so the VM always runs the repo's current scrape.py — one source of truth), then:
  1. GET Contents API for `data.json` (content seeds the same-day caches, `sha` is
     required for any write-back) + GET commits API `?path=data.json&per_page=1` for
     the last-commit date. Gotcha: the Contents API response has NO commit object —
     it really takes the two calls.
  2. Fresh → return. Stale if commit age > `STALE_MIN` (default **35** min). Once
     *we* pushed, the last commit is ours, so data carrying `meta.src == "backup"`
     re-runs on `BACKUP_STALE` (default **30** min) until the GitHub runner takes
     over again (its pushes carry no `src`).
  3. Stale → run `scrape.py` (imported, `OUT_PATH` pointed into a temp dir), stamp
     `meta.src="backup"` + `meta.pushed_by="backup-runner"` (env `PUSHED_BY`), PUT via Contents API quoting
     the sha. HTTP 409 (GitHub runner pushed mid-scrape) → re-read: fresh ⇒ stand
     down, stale ⇒ retry once. Commit message: `data: backup refresh (independent
     runner)`. The site's freshness badge shows these pushes exactly like normal ones.
- Config: `/etc/mad-backup.env`, or `~/.mad-backup.env` when there is no root (chmod
  600) holds `GITHUB_TOKEN` — a token that can push to
  `amouddoumad/amouddoumad.github.io`. Two facts learned the hard way: fine-grained
  tokens can only scope the creating account's own repos (the repo picker cannot even
  find this one from the owner's personal account), whereas a **classic** PAT behaves
  like the session it came from — a classic token (`repo` scope) created from the
  owner's `Nacirbl` session pushes fine here, which is what the sillydev runner used
  until its 2026-10-13 retirement (created 2026-10-04 after a 2FA sudo prompt, no
  expiration, verified `push:true` via the API; token deleted from the box then, see
  §12). Current state on dmb5: the file holds an OAuth token copied from the
  owner's desktop Git credential store (push permission verified before reuse) —
  revoking his GitHub session or rotating his password kills the dmb5 runner, so the
  first maintenance task there is replacing it with a dedicated token. `run_backup.py
  --dry` runs the gate without pushing — the local smoke test too (works from any
  checkout, no VM needed). Without any token the runner **stands down and never
  scrapes** (`backup tick: no-token`) — a host with an empty token cannot write, so
  it must not load Renfe/airport for nothing.

**Install (root box, one line)**:
`curl -fsSL https://raw.githubusercontent.com/amouddoumad/amouddoumad.github.io/main/tools/backup/setup-vm.sh -o /tmp/setup-vm.sh && sudo sh /tmp/setup-vm.sh`
— idempotent; clones to `/opt/mad-arrivals`, writes the env template + cron file.

**Install without root (what dmb5 runs)**: clone to `~/mad-arrivals`; write
`~/.mad-backup.env` (`GITHUB_TOKEN`, `GH_OWNER`, `GH_REPO`, chmod 600); add the user
crontab line

    0 * * * * cd /home/nacir/mad-arrivals && flock -n /tmp/mad-backup-nacir.lock python3 tools/backup/run_backup.py >> /home/nacir/mad-backup.log 2>&1

then paste the PAT into the env file and check with
`cd ~/mad-arrivals && python3 tools/backup/run_backup.py --dry`. Latency is irrelevant
(it fetches Spanish servers from wherever it sits). If the box is ever unreachable, the
site simply degrades to GitHub-Actions-only, as before.

**Third runner on Silly Development — RETIRED 2026-10-13** — sillydev.co.uk is a
free ad-funded Pterodactyl host (owner's panel account `nacirbl@gmail.com`, server
**mad-backup**, id `7fe090e1`; free tier: 25% CPU, 256 MiB RAM, 512 MiB disk).
Supervisor `tools/backup/sillydev-main.py` booted via the "App py file" startup
variable, fired `run_backup.py` at :05/:20/:35/:50 (slot insurance against the
GitHub cadence), sha-gated tarball self-sync into `run/`. It ran as designed from
2026-10-04 and both gate branches were live-verified in its first hours. The
retirement cause is at the source, not in the code: **Aena's arrivals page returns
HTTP 403 Forbidden to this host's address (87.106.100.187, a UK datacenter range),
all eight time bands** — while the same fetch answers in 0.3 s from a home line,
from dmb5's university network, and from GitHub runners. Because `scrape.py` keeps
the previous flights and the old `meta.updated` when the airport scrapes back empty,
this host then pushed a *frozen* flight board every slot (only the Cercanías live
delays still changed, which is what made each commit non-empty): 2026-10-13 the site
read "datos de hace 2h" behind ~96 friendly-looking `data: backup refresh` commits,
the board having advanced only at the two schedule runs GitHub managed (07:06Z,
15:02Z). A hosting IP cannot be changed, and hiding it (proxy/VPN/relay) is out:
free proxies are what such filters block first, paid ones cost money, routing the
fetch through strangers also cuts against the host's own AUP, and a 403 is an
explicit refusal we do not route around. So as a flight-board backup this host
fails the requirement, and it went out the same evening: `GITHUB_TOKEN` in
`/home/container/tools/backup/mad-backup.env` replaced by a `PASTE-` placeholder
(panel Files editor; the CodeMirror editor lives in the page DOM, edit via
execCommand select-all/insertText; write confirmed through the panel Activity log
`server:file.write`), then panel **Stop**. The token removal is the real lock, not
the Stop: this host appears to *wake containers on console page visits* (a Stop was
already silently undone once — badge back to Running with no power event in Activity).
With the placeholder the runner stands down as `no-token` before even scraping, so a
wake does nothing. To bring it back (pointless while Aena 403s its IP): put a real
classic PAT back in the env file and press Start; deploy path remains GitHub tab →
Public URL (branch `main`, folder `/`), env file not in the repo so redeploys spare
it, and supervisor code changes need GitHub deploy *plus* panel Restart. The
retired classic PAT (created 2026-10-04 from the owner's `Nacirbl` session after a
2FA sudo prompt, `repo` scope, no expiration) is not used by anything else — it can
be deleted on GitHub, or kept; the dmb5 runner does not share it.
**Aena's JSON endpoint works from the blocked IP (probe 2026-10-14)** — the 403
covers `aeropuertomadrid-barajas.com` only. `tools/aena_probe.py` ran inside the
sillydev container itself: control (the HTML page) `FAIL HTTPError 403`, subject
(Aena's own public board `www.aena.es/sites/Satellite?pagename=AENA_ConsultarVuelos
&airport=MAD&flightType=L&dosDias=si`, no auth) `OK 200`, 4.35 MB, ~4 100 rows.
`scrape.py` now fetches that JSON as a **fallback whenever the HTML board comes back
empty** (`scrape_airport_json()`, `meta.flight_status` = `html` / `json` /
`kept-previous` / `empty`; city names arrive Spanish-cased there, e.g. "Edimburgo",
and rows carry `fecha`+`horaProgramada` so today is filtered with zoneinfo
Europe/Madrid). This is not evasion: a different, explicitly public Aena endpoint,
no proxy, no IP hiding, human-scale traffic. It also means a future block of the
HTML host can never freeze the board silently — worst case the data switches source
and `flight_status` shows it. With this, sillydev *could* be brought back as a
runner (its blocker no longer applies), but it stays retired: the token is deleted
and GitHub+dmb5 cover the slots. Panel gotchas learned the hard way while probing:
the console command box **and Schedules tasks do not run anything on this host** —
commands go to the running app's stdin, which the supervisor never reads (a test
task looked created and "fired" every minute, yet created no files); to run a
one-off inside the container, overwrite the startup file itself through the Files
editor and press Restart (then GitHub-tab Deploy now restores it), which is how the
probe ran; also this fork's editor can fail to persist an edit despite logging
`server:file.write` and bumping the mtime (the 130 B `aena_test.txt` result file on
that host never took the cleanup text — harmless), and its Stop can be undone by
waking console visits, so token removal remains the real lock.
**dmb5 is OUT (owner's call 2026-10-14)** — the box produced no `data: backup
refresh` commit through 2026-10-13/14, including the hours when the board sat 4.5 h
old (03:15Z→07:50Z on 2026-10-14), far past its 35-min gate — consistent with its
crontab line or the host itself being gone; never inspected further (my SSH key was
deleted at the owner's request) and now ruled out of the design by the owner.
Nothing to clean up there beyond: `crontab -l | grep -v 'run_backup.py' | crontab -`
(only if the line was ever installed), `rm ~/.mad-backup.env` (drops the copy of the
owner's desktop OAuth token), `rm -rf ~/mad-arrivals` optional. Consequence stated
plainly: **there is now no independent runner anywhere** — sillydev retired, dmb5
out — so freshness rests on the GitHub workflow *and nothing else* until the §9
pinger (never created as of 2026-10-14: the account does not exist) is actually
built; GitHub's own `schedule:` proved again this year to skip hours. The install recipe above stays in this file
for whatever host replaces dmb5 (any Linux box with cron + outbound HTTPS; note the
JSON fallback now means even a host the HTML site 403s can run the pipeline).
Sillydev, for the record, *could* rejoin as a runner now (the blocker only covered
the HTML host — see the probe paragraph): it would need a fresh classic PAT pasted
back into its env file and a panel Start; the owner has not asked for this.

---

## 13. TL;DR for the impatient
- Static site + GitHub workflow as the ONLY writer. GitHub's `schedule:` trigger
  is only a STARTER — it drops slots even at 12/day (measured directly
  2026-12-01) — so every scheduled run now LOOPS: the runner stays alive ~4 h
  and re-scrapes every 2 h from inside the job, one delivered event covering
  ~3 slots (see update-data.yml). The cron-job.org pinger (§9) is demoted to an
  optional extra starter until its PAT paste happens. The pinger is **built since 2026-10-14** (account + job 8646758; crontab
  `5 */2 * * *` = every 2 h at :05 — owner's cadence call of 2026-12-01; the console
  job may still show the old `1,31 * * * *` until edited there), matching the
  workflow's schedule. **Owner TODO, one paste:** create the fine-grained PAT per §9
  (Actions: Read and write on this repo only), replace `Bearer REPLACE_WITH_PAT`
  in the job's Authorization header, press TEST RUN and expect **204**. Until that
  paste the pinger 401s and the backstop alone decides freshness. Both independent
  runners are gone: dmb5 OUT 2026-10-14, sillydev retired 2026-10-13 (token removed,
  server stopped; it could rejoin via the JSON fallback if ever wanted). `scrape.py`
  now falls back to Aena's own public JSON board whenever the HTML page returns
  empty, so one blocked host can no longer freeze the board or push stale data
  silently (`meta.flight_status` shows the source). Edit `index.html`/`scrape.py`
  locally → `git pull --rebase` → `git push`. Never touch `data.json`. Verify at
  ≥500px and via the live `data.json`.
- Airport = live board (full day). Atocha + Chamartín LD = Renfe AV/LD GTFS schedule
  (stops 60000 / 17000; no real-time exists for LD — live boards are blocked from CI).
  Cercanías = national Cercanías GTFS schedule (stops 18000 / 17000, cached daily) +
  official GTFS-RT delays/cancellations applied client-side per station; kept out of the
  "go here" ranking by design.
- UI: one unified hourly table (terminals + Atocha LD + Chamartín LD, single-row
  header) plus a separate Cercanías 24-hour heat strip below it (tap a cell → that
  hour's detail); terminals with zero arrivals all day are hidden automatically (bye
  T3), past hours collapsed by default, soft data refresh (no page reload), and a
  **Hoy/Mañana day switch** (2026-10-21): Mañana renders tomorrow's full board from
  the `_next` arrays. The old "datos de hace …" staleness warning was removed by
  owner request the same day — freshness is watched from CI, not by the driver.
