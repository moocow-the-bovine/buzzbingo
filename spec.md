# BuzzBingo — Specification

A multi-user, browser-based "buzzword bingo" (a.k.a. "bullshit bingo") web app. Primarily a gag: keep it simple and silly.

Rationale and decision history live in [`context.md`](context.md). Requirement IDs (`R-…`) are referenced from there.

---

## 1. Overview

- An **admin** creates a **session** with a list of words/phrases (**TARGETS**) and gets back a shareable **session URL**.
- **Players** open the session URL, enter a name, and get a personal randomized **board** (3×3 grid).
- Players click cells to mark them **CALLED**. Completing a row, column or diagonal produces a **BINGO**, which every connected player of the session is notified about.

### Glossary

| Term          | Meaning                                                                                                       |
|---------------|---------------------------------------------------------------------------------------------------------------|
| ADMIN         | The single privileged user; authenticated by Apache HTTP Basic Auth (`.htpasswd`).                            |
| SESSION       | One game instance: a board size, a TARGET list, options, and its players. Identified by an unguessable token. |
| TARGET        | One word or phrase from the session's list.                                                                   |
| USER / PLAYER | A person in a session, identified only by the name they enter.                                                |
| BOARD         | A player's N×N grid; each cell holds a TARGET or is a FREE space.                                             |
| FREE          | A filler cell used when there are fewer TARGETS than cells.                                                   |
| CALLED        | A cell the player has marked.                                                                                 |
| LINE          | A full row, column, or diagonal of the board.                                                                 |
| BINGO         | A player has every cell of at least one LINE called.                                                          |
| EVENT         | A notification-worthy occurrence (CALL, BINGO, JOIN) broadcast to a session's players.                        |

---

## 2. Tech stack & deployment

- **R-STACK-1** Back-end: **Perl 5.32** (Debian 11 stock) written as **PSGI apps using Plack** (`libplack-perl`), deployed as plain **CGI** under the existing Apache (`mod_cgid`) via `Plack::Handler::CGI`. Storage: **SQLite 3** via DBI + DBD::SQLite (`libdbd-sqlite3-perl`). JSON via core `JSON::PP` (no XS module required). No web framework required.
- **R-STACK-1a** CGI entry points are a few lines: `use FindBin (); use lib grep { -d } ("$FindBin::RealBin/../lib", "$FindBin::RealBin/../local/lib/perl5");` (adjusted per depth) then `Plack::Handler::CGI->new->run(BuzzBingo::App->to_app)` (resp. `BuzzBingo::Admin`). All logic lives in modules under `lib/BuzzBingo/`, using `Plack::Request`. No `CGI.pm`. (D-38)
- **R-STACK-1b** Local development runs without Apache: `plackup --host 127.0.0.1 bin/dev.psgi` serves `www/` statically and mounts both apps at the same paths as production, under `BUZZBINGO_PREFIX` (default `/buzzbingo`). No admin auth in dev; the dev server prints a loud "UNAUTHENTICATED" warning banner at startup, so it must only listen on localhost (D-25, D-42).
- **R-STACK-2** Front-end: a single static HTML page + one vanilla JavaScript file + one CSS file. No build step, no npm, no external CDNs.
- **R-STACK-3** Live updates by **short polling** (client polls every ~2 s). No WebSockets, no daemons, no systemd units.
- **R-STACK-4** Perl code: `use strict; use warnings; use utf8;`, must run on Perl 5.32. CPAN modules are allowed where they make the code cleaner; prefer ones packaged in Debian 11 (`apt install lib…-perl`), otherwise list them in a `cpanfile` and install with `cpanm -L local` into the app directory (`use lib` picks up `local/lib/perl5`; `local/` is git-ignored). UTF-8 throughout (`sqlite_unicode => 1`, JSON encoded/decoded as UTF-8). Nice-to-have (not required): also runs on Ubuntu 22.04 / 24.04 — so avoid Debian-specific paths in code.
- **R-STACK-5** JS targets current evergreen browsers (ES2020, `fetch`, no transpiling).

### 2.1 Installation (target: ≤ 10 minutes)

```sh
apt install libplack-perl libdbi-perl libdbd-sqlite3-perl   # Debian 11 packages
a2enmod cgid
git clone <repo> /opt/buzzbingo                 # updates: git -C /opt/buzzbingo pull
chown www-data:www-data /opt/buzzbingo/data
htpasswd -c /etc/apache2/buzzbingo.htpasswd admin
cp /opt/buzzbingo/deploy/apache-buzzbingo.conf /etc/apache2/conf-available/buzzbingo.conf
a2enconf buzzbingo
apache2ctl configtest && systemctl reload apache2
```

The README has the authoritative, more detailed version, including switching the app off and on between meetings (D-43).

- **R-DEPLOY-1** The app is served under a URL prefix via an Apache `Alias`; no dedicated vhost and no `mod_rewrite` required. The prefix (default `/buzzbingo`) is **configurable at install time** in one place: the `Define BUZZBINGO_PREFIX` line at the top of the shipped Apache snippet (next to `Define BUZZBINGO_ROOT` and `Define BUZZBINGO_HTPASSWD`), used by its `Alias` and `RedirectMatch` (prefix → prefix/) directives; `BUZZBINGO_ROOT` feeds the `Alias` target and the `<Directory>` blocks. The app never hard-codes the prefix: front-end URLs are relative, and the server derives absolute session URLs from the request (scheme + host + `SCRIPT_NAME`). An optional env var `BUZZBINGO_BASE_URL` (set via `SetEnv`; must be a full URL) overrides the derived base URL, e.g. behind a proxy. (D-18, D-36)
- **R-DEPLOY-2** The SQLite database lives in `data/` **outside** the web-served directory and must be writable by `www-data`. The schema is created automatically on first request.
- **R-DEPLOY-1a** The shipped Apache snippet enables CGI for `*.cgi` under the app directory only (`Options +ExecCGI`, `AddHandler cgi-script .cgi`); CGI scripts must be executable.
- **R-DEPLOY-3** The `admin/` sub-path is protected by `AuthType Basic` using the `.htpasswd` file, configured in the shipped Apache snippet (`deploy/apache-buzzbingo.conf`).
- **R-DEPLOY-4** HTTPS is assumed (the target Apache already has it); Basic Auth relies on it. Because `a2enconf` enables the snippet for every vhost, plain HTTP must redirect to HTTPS (or the snippet is included only in the `:443` vhost) (D-42). The app itself is scheme-agnostic.
- **R-DEPLOY-5** Configuration (DB path, poll interval, debounce, limits) lives in a single `lib/BuzzBingo/Config.pm` with sane defaults, each overridable by an environment variable (`BUZZBINGO_DATA_DIR`, `BUZZBINGO_POLL_MS`, `BUZZBINGO_DEBOUNCE_S`, …) set via `SetEnv` in the Apache snippet or in the shell for `plackup`/tests.

### 2.2 Repository layout

```
spec.md, context.md, plan.md, README.md, CLAUDE.md
lib/BuzzBingo/        # shared Perl modules
  Config.pm           # settings (paths, timings, limits; BUZZBINGO_* env overrides)
  Error.pm            # user-facing errors carrying an HTTP status (D-29)
  Util.pm             # input normalization, tokens, RNG, JSON responses, now()
  Board.pm            # board generation, line/BINGO detection
  DB.pm               # connection, schema bootstrap, txn(), JSON columns
  Web.pm              # shared PSGI plumbing: dispatch, params, errors (D-34)
  App.pm              # player PSGI app (api.cgi)
  Admin.pm            # admin PSGI app (admin/api.cgi)
bin/dev.psgi          # local dev server (plackup)
t/                    # tests (prove -l t)
cpanfile              # Perl deps (all Debian-packaged for now)
www/                  # Apache Alias target (<prefix>/)
  index.html          # player page (session token in query string)
  app.js, style.css
  api.cgi             # player JSON API
  admin/
    index.html        # admin page
    admin.js
    api.cgi           # admin JSON API (behind Basic Auth)
data/                 # SQLite DB (not served; git-ignored)
deploy/apache-buzzbingo.conf
```

---

## 3. Admin: session creation

- **R-ADM-1** The admin page is at `<prefix>/admin/` and requires Basic Auth (enforced by Apache, not by app code).
- **R-ADM-2** The creation form has:
  - **Board size**: a select with the single option `3×3` (default). The data model and code take `size` as a parameter so other sizes can be added later.
  - **TARGETS**: a textarea, **one TARGET per line**.
  - **Title** (optional): free text shown to players in the page header (default: "BuzzBingo"; ≤ 100 chars).
  - **Sound on BINGO**: checkbox (default: off). See R-NOTIF-6.
  - A **"Create session"** button.
- **R-ADM-3** TARGET normalization on create: trim each line, collapse internal whitespace, map control characters to spaces, strip zero-width/BOM/bidi-control characters (D-32), drop empty lines, drop duplicates (case-insensitive; first spelling wins). Each TARGET ≤ 100 chars; at most 200 TARGETS. Zero TARGETS is allowed (all-FREE board — it's a gag).
- **R-ADM-4** On success the page displays the **session URL** (absolute, e.g. `https://host/buzzbingo/?s=k7q2m9x4hz3w`) in a read-only text field with a **"Copy"** button (Clipboard API), plus an "Open" link.
- **R-ADM-5** The admin page lists existing sessions (title, created date, #players, link) newest first, each with a **"Delete"** button (with confirm dialog). Deleting removes the session, its players and events.
- **R-ADM-6** Sessions are immutable after creation (no editing TARGETS). To change anything, create a new session.

### 3.1 Session token

- **R-SESS-1** Session IDs are 12 random characters from `[a-z0-9]` generated from `/dev/urandom` (≈ 62 bits). The URL is the only "secret": anyone with the link can play.
- **R-SESS-2** Unknown/deleted token → player page shows "No such session. Ask your admin for a fresh link." A missing or malformed token gets a similar message without asking the server.

---

## 4. Player: login

- **R-LOGIN-1** Opening `<prefix>/?s=TOKEN` shows the session title and a name prompt ("Who are you?") with a "Play" button.
- **R-LOGIN-2** Names: normalized like TARGETs (R-ADM-3: trimmed, whitespace collapsed, control/invisible characters handled), 1–40 chars. Names are **matched case-insensitively** (`name_key = fc(normalized name)`, Unicode case folding: "STRASSE" = "Straße"); the display name is the spelling used on first login.
- **R-LOGIN-3** If the name is **new** to the session: a board is generated (R-BOARD-*) and stored; a JOIN event is emitted.
- **R-LOGIN-4** If the name is **known**: the existing board and its CALLED state are restored. No JOIN event.
- **R-LOGIN-5** There is no password: anyone who types an existing name gets that board. This is accepted (gag app). 
- **R-LOGIN-6** The client remembers the name per session in `localStorage` (key `buzzbingo:<TOKEN>`) and auto-logs in on reload. A small "Not you? Switch player" link clears it and returns to the name prompt.

---

## 5. Board generation

For board size N (N = 3), cell count C = N².

- **R-BOARD-1** Let T = the session's TARGET list (already de-duplicated).
  - If |T| ≥ C: choose C distinct TARGETS uniformly at random from T.
  - If |T| < C: use all of T plus (C − |T|) FREE cells.
- **R-BOARD-2** Shuffle the C cells uniformly (`List::Util::shuffle`, after `srand` from `/dev/urandom`; cryptographic quality not needed for boards), so TARGETS and FREE cells land in random positions. No TARGET appears twice on a board.
- **R-BOARD-3** Boards are generated once per (session, player) and stored; they never change afterwards.
- **R-BOARD-4** FREE cells are **pre-CALLED** and not clickable (classic bingo "free space"). They count toward LINES. A board that starts with a complete LINE (few TARGETS) emits no BINGO event (D-07).

---

## 6. Play

### 6.1 Board UI

- **R-PLAY-1** The board is an N×N CSS grid of square-ish cells; TARGET text is centered and wraps; long text shrinks font size to fit. Must be usable on a phone (portrait) and desktop.
- **R-PLAY-2** FREE cells show a 🐝 (U+1F41D, with "FREE" as accessible label/tooltip) and are rendered as already called.
- **R-PLAY-3** Clicking a non-FREE cell **toggles** its CALLED state. A CALLED cell is overlaid with a semi-transparent honey-coloured (orange/yellow) marker (e.g. a dauber circle / honey blob at ~50 % opacity); the text stays readable underneath.
- **R-PLAY-4** Toggle is optimistic in the UI and sent to the server as an idempotent "set cell i to called=true/false" request. On failure the UI reverts and shows a small error toast.
- **R-PLAY-5** A header shows the session title, the player's name, the "Switch player" link and the mute toggle; a side panel ("The hive") lists the session's players (name + 🎉 if they currently have a BINGO).

### 6.2 BINGO detection

- **R-BINGO-1** Server-side, after each cell update, compute the set of complete LINES (N rows, N columns, 2 diagonals).
- **R-BINGO-2** If the number of complete LINES **increased** compared to before the update, emit a BINGO event for that player. (So a second, different line later yields another BINGO; un-calling and re-calling the same last cell also yields another BINGO — that's fine, it's bullshit bingo.)
- **R-BINGO-3** Un-calling cells never retracts an already emitted BINGO event. The player's "has BINGO" flag in the player list reflects the *current* board state.
- **R-BINGO-4** BINGO events are **not** debounced (immediate gratification).
- **R-BINGO-5** The player who scored sees a big local celebration banner ("BINGO!"); everybody else gets the notification in R-NOTIF-3.

---

## 7. Notifications & live updates

- **R-NOTIF-1** Every client polls `GET api.cgi?action=poll&s=TOKEN&name=…&since=T` every ~2 s (configurable). The response contains: EVENTs that became visible since `T` (see R-NOTIF-4), the current player list (with has-bingo flags), and the requesting player's own board state (so multiple tabs of one player stay in sync).
- **R-NOTIF-2** Notifications are shown as toasts stacked in a corner, auto-dismissed after ~6 s (BINGO toasts: ~12 s), click to dismiss. A player does not see toasts for their own CALL/JOIN/BINGO events; their own BINGO is celebrated by the banner instead (R-BINGO-5).
- **R-NOTIF-3** **BINGO**: all *other* players see a toast `"[USER]: BINGO!"`. The toast **blinks** (CSS animation; respects `prefers-reduced-motion` by using a non-blinking highlight instead).
- **R-NOTIF-4** **CALL** (nice-to-have, in scope): other players see `"[USER] called: [TARGET]"`. Debounced: a CALL event becomes visible only after **5 s** (configurable), and only if the cell is still CALLED at that time. If the player un-calls within the window, the event is cancelled and never shown.
  - Implementation: CALL events are stored with `visible_at = created + debounce` (other event types: `visible_at = created`). An un-call within the window sets `cancelled = 1` on the still-pending CALL event for that cell. A poll returns a cursor `now` = server time − 1 ms and the events with `since < visible_at <= now AND cancelled = 0`; the client uses the returned `now` as its next `since`. Because visibility is delayed, the cursor is a **timestamp**, not an event id (D-09); it lags by 1 ms so that a write in the same millisecond as a poll is delivered by the next poll, exactly once (D-35). Timestamps are rounded to milliseconds (D-30) and taken inside a `BEGIN IMMEDIATE` transaction (D-33).
  - Un-calling does not generate a notification.
- **R-NOTIF-5** **JOIN**: other players see `"[USER] joined the hive"`.
- **R-NOTIF-6** **Sound** (admin option, per session): if enabled, a short silly sound plays for every BINGO: the scorer hears it together with the banner (R-BINGO-5), triggered by the `cell` response; everybody else on the BINGO event. The sound is a synthesized **"spiralling buzz"** (Web Audio API: sawtooth with an ascending pitch sweep, a fast buzz modulation, and stereo panning that swirls faster as it rises; no audio files). Because browsers block audio before a user gesture, the audio context is unlocked on the "Play" click (or the first board click or mute-toggle click after auto-login). A 🔇/🔊 toggle in the header lets each player mute locally.
- **R-NOTIF-7** On first load (login), the client starts polling from "now" — old events are not replayed as toasts.

---

## 8. HTTP API

All endpoints take an `action` query parameter and return JSON (`Content-Type: application/json; charset=utf-8`, `Cache-Control: no-store`). Request bodies are JSON objects (`POST`, ≤ 64 KiB). Errors are HTTP 4xx/5xx with `{"error": "message"}`: 400 bad input or unknown action, 403 missing CSRF header (admin), 404 unknown session/player, 405 wrong method, 413 body too large, 500 internal (generic message; details only in the server log) (D-29, D-34).

### 8.1 Player API — `www/api.cgi`

| Action | Method | Params | Response |
|--------|--------|--------|----------|
| `session` | GET | `s` | `{title, size, sound, poll_ms}` or 404 |
| `login` | POST | `{s, name}` | `{name, board: {size, cells:[{text|null, free:bool, called:bool}]}, now}` |
| `cell` | POST | `{s, name, index, called}` | `{cells, bingo_lines}` |
| `poll` | GET | `s, name, since` | `{events:[{id, type, user, text, t}], players:[{name, bingo}], cells, now}` |

- `now` / `t` / `since` are server timestamps (float seconds, rounded to ms, D-30). The `now` returned by `login` and `poll` is the poll **cursor**, server time − 1 ms (D-35); `t` is the event's `visible_at`.
- `cell`: `bingo_lines` is the number of complete LINES after the update.
- `cell`: `called` is a JSON boolean (or 0/1); `index` pointing at a FREE cell or out of range → 400; repeating the current state is an idempotent no-op.
- `poll` returns the player's own events too; the client filters them (R-NOTIF-2).

### 8.2 Admin API — `www/admin/api.cgi` (Basic Auth)

| Action | Method | Params | Response |
|--------|--------|--------|----------|
| `create` | POST | `{title?, size?, targets: string (newline-separated), sound?: bool}` | `{id, url}` |
| `list` | GET | — | `[{id, title, size, sound, created, players, url}]`, newest first |
| `delete` | POST | `{id}` | `{ok: true}`, or 404 for an unknown id |

- `create`: `size` defaults to config `size` (3) and must be one of config `board_sizes` (default `3`) (D-36, D-37); `sound` defaults to false.

- **R-API-1** Admin POSTs must carry header `X-Requested-With: buzzbingo` (cheap CSRF guard; browsers won't send custom headers cross-origin without CORS preflight).

---

## 9. Data model (SQLite)

```sql
CREATE TABLE sessions (
  id       TEXT PRIMARY KEY,          -- 12-char token
  title    TEXT NOT NULL,
  size     INTEGER NOT NULL DEFAULT 3,
  targets  TEXT NOT NULL,             -- JSON array of strings
  sound    INTEGER NOT NULL DEFAULT 0,
  created  REAL NOT NULL
);
CREATE TABLE players (
  session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  name_key   TEXT NOT NULL,           -- fc() of the normalized name (R-LOGIN-2)
  name       TEXT NOT NULL,           -- display name
  cells      TEXT NOT NULL,           -- JSON: [{"text":..|null,"free":bool}, ...] length N*N
  called     TEXT NOT NULL,           -- JSON: [bool, ...] length N*N
  created    REAL NOT NULL,
  PRIMARY KEY (session_id, name_key)
);
CREATE TABLE events (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  type       TEXT NOT NULL,           -- 'join' | 'call' | 'bingo'
  name       TEXT NOT NULL,           -- display name of acting player
  cell       INTEGER,                 -- for 'call'
  text       TEXT,                    -- TARGET text for 'call'
  created    REAL NOT NULL,
  visible_at REAL NOT NULL,
  cancelled  INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX events_poll ON events(session_id, visible_at);
```

- **R-DB-1** Enable `PRAGMA foreign_keys=ON`, `journal_mode=WAL`, `busy_timeout=3000`. Schema version in `PRAGMA user_version` (currently 1).
- **R-DB-2** Cell updates run in a `BEGIN IMMEDIATE` transaction (read `called`, update, compute lines, insert events). `login` and `poll` also take their timestamp inside such a transaction, so writers and polls are serialized (D-31, D-33).

---

## 10. Non-functional

- **R-NF-1** Scale: a handful of sessions, ≤ 10 players per session (design for ~20 headroom). Polling at 2 s ⇒ ≤ 5 req/s per session — fine for Perl CGI + SQLite (~30–50 ms process start per request). If that ever hurts, the PSGI apps can be switched to FastCGI (or any other Plack handler) without changing the API.
- **R-NF-2** Security: all user-supplied text is rendered with `textContent` (never `innerHTML`); all SQL via prepared statements; input limits enforced server-side (R-ADM-2, R-ADM-3, R-LOGIN-2, §8 body size).
- **R-NF-3** No player accounts, cookies, or personal data beyond the entered name. No analytics.
- **R-NF-4** Sessions never expire automatically; the admin deletes them (R-ADM-5).
- **R-NF-5** UI language: English. Tone: silly (bee puns welcome).
- **R-NF-6** Visual theme: bees. Black & yellow styling (e.g. honeycomb/stripes), honey-coloured CALLED markers (R-PLAY-3), 🐝 for FREE cells (R-PLAY-2), 🍯 in the BINGO celebration banner (R-BINGO-5). Text must stay readable (sufficient contrast).
- **R-NF-7** Operation: the app is switched off between meetings (`a2disconf`), and on again before them; switching off keeps checkout, DB and sessions (README, D-43).

---

## 11. Out of scope (for now)

See also the "Maybe later" list in [`context.md`](context.md).

- Stale session cleanup (cron-job?)
- Board sizes other than 3×3 (but code is parameterized by `size`).
- Multiple admins, admin-per-session ownership.
- Player passwords / anti-impersonation.
- Editing sessions after creation; session expiry.
- WebSockets / SSE; AWS Amplify deployment (see context.md D-02).
- Internationalization.

## 12. Acceptance checklist

Automated: `prove -l t` passes on Perl 5.32 and 5.36 — unit tests for TARGET/name normalization, board generation (sizes, no repeats, FREE fill, subset choice), line detection and the DB layer; API tests via `Plack::Test` covering login/restore, cell toggling, BINGO events, CALL debounce + cancellation, the poll cursor, admin create/list/delete, and error cases; the real CGI scripts run as subprocesses; and the dev server.

Manual (browser, against `plackup` locally and then the real VM; preliminary checks via Playwright MCP, D-39):

1. Fresh Debian 11 + Apache: install per §2.1 / README works; `<prefix>/admin/` prompts for a password.
2. Admin creates a 3×3 session with 5 TARGETS → URL shown, copy button works.
3. Player "Alice" logs in → board has the 5 TARGETS + 4 FREE cells at random positions; FREE cells pre-called.
4. Reload → same board, same called cells (auto-login). "alice" in another browser → same board.
5. "Bob" logs in → different (random) layout; Alice sees "Bob joined the hive".
6. Bob calls a cell → Alice sees "Bob called: …" ~5 s later; if Bob un-calls within 5 s, Alice sees nothing.
7. Bob completes a line → Alice sees a blinking "Bob: BINGO!"; Bob sees his own celebration; with sound enabled both hear a sound.
8. Admin deletes the session → players get "No such session".
