# BuzzBingo — Implementation plan

Implements [`spec.md`](spec.md), following the decisions in [`context.md`](context.md).
Work happens on branch `initial-build`, with small commits; the owner merges to `main` (D-23).
Requirement IDs (`R-…`) and decision IDs (`D-…`) refer to those two files.

Conventions for every Perl file: `use strict; use warnings; use utf8;`, Perl 5.32-compatible (no `use v5.36`, no `builtin::`; signatures only via `use feature 'signatures'; no warnings 'experimental::signatures';` if at all) (D-17).

Open points are marked **Q:**. Answer them inline with `> quote blocks`. (Plan-review questions of 2026-11-28 are answered and folded into D-24 … D-26.)

---

## 0. Dev environment

- [x] Install the missing Debian packages on the dev box (Debian 12). Plack is **not** installed yet; DBD::SQLite 1.72 is. The owner runs this, because the `claude` user has no root:
  `sudo apt install libplack-perl libdbi-perl libdbd-sqlite3-perl libhttp-message-perl`
  (`HTTP::Request::Common` for tests ships in `libhttp-message-perl`, a Plack dependency.)
- [x] Verify the install: `perl -MPlack -MDBD::SQLite -MHTTP::Request::Common -e1`, and check that `plackup` is on the `PATH`.

## 1. Repository skeleton

- [x] Create the directories from spec §2.2: `lib/BuzzBingo/`, `bin/`, `t/`, `www/admin/`, `deploy/`, and `data/` (holding only a `.gitkeep`).
- [x] Add `.gitignore`: `data/*` (except `.gitkeep`), `local/`, `*.sqlite*`, editor cruft.
- [x] Add a `cpanfile` listing `Plack`, `DBI`, `DBD::SQLite`, and `JSON::PP` (core), plus test requirements `Test::More` and `HTTP::Request::Common`.
- [x] Add a stub `README.md` (title, one-line description, pointers to spec/context). It gets filled in §7.
- [x] Commit: "Add repository skeleton".

## 2. Core modules (no HTTP)

### 2.1 `BuzzBingo::Config`
- [x] Defaults: `data_dir` (default `<app root>/data`, with app root found via `__FILE__`), `db_file` (`buzzbingo.sqlite`), `poll_ms` 2000, `debounce_s` 5, `size` 3, `max_targets` 200, `max_target_len` 100, `max_name_len` 40, `max_title_len` 100, `base_url` (undef).
- [x] Each value can be overridden by `BUZZBINGO_<UPPERCASE_KEY>` from `%ENV` (R-DEPLOY-5, D-18). Read the environment on each call rather than caching it at load time, so tests can set `%ENV` per test.
- [x] Accessor: `BuzzBingo::Config->get('debounce_s')`, or a plain hashref function. Keep it trivial.

### 2.2 `BuzzBingo::Util`
- [x] `normalize_ws($s)`: trim, then collapse internal whitespace (Unicode-aware `\s`).
- [x] `normalize_targets($text)` per R-ADM-3:
  - split on newlines and normalize each line;
  - drop empty lines;
  - de-duplicate case-insensitively with `fc`, keeping the first spelling;
  - enforce the length and count limits by dying with a user-facing message.
- [x] `normalize_name($s)`: returns `($display, $key)`, with `$key = fc($display)`. Enforces 1–40 chars (R-LOGIN-2).
- [x] `new_token()`: 12 chars of `[a-z0-9]` from `/dev/urandom` (R-SESS-1). Use rejection sampling to avoid modulo bias, since it costs nothing.
- [x] `seed_rng()`: `srand` from `/dev/urandom` (R-BOARD-2).
- [x] JSON helpers: one shared `JSON::PP->new->utf8->canonical` object; `json_response($status, $data)` returns a PSGI triple with `Content-Type: application/json; charset=utf-8` and `Cache-Control: no-store`; `json_error($status, $msg)` returns the same with `{error => …}`.
- [x] `now()`: `Time::HiRes::time`. All code calls it as `BuzzBingo::Util::now()` (fully qualified, never imported), so tests can override it with `local *BuzzBingo::Util::now = sub { $t }` (D-24).

### 2.3 `BuzzBingo::Board` (pure functions)
- [x] `generate($size, \@targets)` returns an arrayref of `{text => $t, free => JSON false}` / `{text => undef, free => JSON true}` cells (R-BOARD-1/2):
  - pick a random subset if there are more TARGETS than cells;
  - pad with FREE cells if there are fewer;
  - shuffle with `List::Util::shuffle`.
- [x] `initial_called(\@cells)`: an arrayref of booleans, true exactly for FREE cells (R-BOARD-4).
- [x] `lines($size)`: index lists for N rows, N columns and 2 diagonals. Memoize per size.
- [x] `complete_lines($size, \@called)`: the count (or list) of fully called lines (R-BINGO-1).

### 2.4 `BuzzBingo::DB`
- [x] `dbh()`: connect with `RaiseError`, `AutoCommit`, `sqlite_unicode => 1`; then run the R-DB-1 pragmas: `foreign_keys=ON`, `journal_mode=WAL`, `busy_timeout=3000`. Cache one handle per process. Provide a test hook (`reset()`) to reconnect after `BUZZBINGO_DATA_DIR` changes.
- [x] Bootstrap the schema from spec §9 with `CREATE TABLE IF NOT EXISTS …` on first connect (R-DEPLOY-2). Store the schema version in `PRAGMA user_version = 1` for future migrations.
- [x] Create `data_dir` if it's missing. If it isn't writable, die with a clear message that the CGI turns into a 500 JSON error.

### 2.5 Unit tests
- [x] `t/00-compile.t`: every module compiles.
- [x] `t/10-util.t`:
  - whitespace normalization;
  - TARGET de-duplication (case-insensitive, first spelling wins);
  - empty-line dropping;
  - limit violations;
  - name normalization and key;
  - token format, plus uniqueness over 1000 draws.
- [x] `t/20-board.t`, for |T| = 0, 5, 9 and 50:
  - correct cell count;
  - no repeated TARGET;
  - FREE count = max(0, 9 − |T|);
  - with |T| = 50, all cells are TARGETS and a subset of T;
  - `initial_called` matches the FREE positions;
  - `lines(3)` gives 8 lines;
  - `complete_lines` is right for empty, row, column, diagonal, two-lines and full boards.
  - Run generation many times and check that FREE positions vary (a cheap randomness sanity check, not a statistical test).
- [x] `t/30-db.t`: fresh temp `BUZZBINGO_DATA_DIR` (`File::Temp`), schema gets created, pragmas take effect, cascade delete works.
- [x] `prove -l t` is green.
- [x] Commit: "Add core modules (config, util, board, db) with tests".

## 3. Player API — `BuzzBingo::App`

- [x] `BuzzBingo::App->to_app` returns a PSGI coderef that uses `Plack::Request`. It dispatches on `action` (query param for GET, JSON body field or query param for POST). Unknown action → 400; wrong method → 405. It wraps every handler in `eval`: user-facing errors become 400/404, and anything else becomes 500 with a generic message, with details sent to `STDERR` (the Apache error log). Request bodies over 64 KiB (`Content-Length` or actual read) are rejected with 413 before JSON parsing; malformed JSON → 400.
- [x] Session lookup helper: unknown `s` → 404 `{"error": "No such session. Ask your admin for a fresh link."}` (R-SESS-2).
- [x] Player lookup helper: by `(session_id, name_key)`. Unknown → 404 (e.g. a session deleted and recreated, or a stale `localStorage`); the client then falls back to the name prompt.
- [x] `session` (GET): `{title, size, sound, poll_ms}`. Including `poll_ms` lets the client use the configured interval.
- [x] `login` (POST) (R-LOGIN-2..4):
  - normalize the name;
  - in one transaction: `INSERT OR IGNORE` a player with a freshly generated board, then `SELECT` it;
  - if the insert happened, add a JOIN event (`visible_at = now`).
  - Returns `{name, board: {size, cells: [{text, free, called}]}, now}`.
- [x] `cell` (POST) (R-PLAY-4, R-BINGO-*, R-NOTIF-4, R-DB-2):
  - validate the index range; FREE cell → 400;
  - inside a transaction (`BEGIN IMMEDIATE` to serialize writers):
    - read `called`;
    - if it's unchanged (idempotent request), return the current state without events;
    - otherwise update it;
    - on call: insert a CALL event with `visible_at = now + debounce_s`;
    - on un-call: `UPDATE events SET cancelled=1 WHERE session_id=? AND name=? AND type='call' AND cell=? AND cancelled=0 AND visible_at > now`;
    - compare `complete_lines` before and after; if it went up, insert a BINGO event (`visible_at = now`).
  - Returns `{cells, bingo_lines}`.
- [x] `poll` (GET) (R-NOTIF-1, R-NOTIF-4, R-NOTIF-7):
  - `since` is required and numeric;
  - `now = now()`;
  - select events with `session_id=? AND visible_at > since AND visible_at <= now AND cancelled=0` ordered by `visible_at, id`;
  - players list: `{name, bingo}`, with `bingo` computed from each player's current `called` (R-BINGO-3);
  - the requesting player's own `cells`;
  - `now`.
  - Event JSON: `{id, type, user, text, t: visible_at}`.
  - Own events are returned too; the client filters them (R-NOTIF-2). *(Implemented differently: the own BINGO is celebrated from the `cell` response, see D-41/R-NOTIF-6.)*
- [x] `t/40-app.t` (`Plack::Test`, temp DB, fake clock via `local *BuzzBingo::Util::now = sub { $t }` — no `sleep`s; D-24):
  - `session` OK and 404;
  - `login` creates a player, emits JOIN and returns a valid board; a second login with different case returns the same board and no new JOIN;
  - invalid names → 400;
  - `cell`: toggle on/off, idempotent repeat, FREE → 400, out of range → 400;
  - completing a line → one BINGO; un-call + re-call → another BINGO; a second line → another BINGO;
  - CALL debounce: an event is not visible before `visible_at` and visible after; un-call inside the window → never visible; un-call after the window → stays visible;
  - `poll` cursor: events aren't returned twice across consecutive polls; `players[].bingo` reflects the current state;
  - unknown player → 404.
- [x] Commit: "Add player API".

## 4. Admin API — `BuzzBingo::Admin`

- [x] Same dispatch/error scaffold as `App`. Factor the shared parts into a small base (e.g. `BuzzBingo::Util::dispatch(\%handlers)`) instead of copy-pasting.
- [x] CSRF guard: every POST must carry `X-Requested-With: buzzbingo`, otherwise 403 (R-API-1).
- [x] Base URL for session links (R-DEPLOY-1, D-18):
  - if `base_url` is set in config, use it;
  - otherwise build it from the request: `$req->base` with the trailing `admin/api.cgi` stripped (via `SCRIPT_NAME` under CGI, mount path under `plackup`).
  - Session URL = `<base>/?s=<token>`.
- [x] `create` (POST) (R-ADM-2..4, R-SESS-1):
  - validate `size` (only 3 is allowed for now, but the check is generic);
  - normalize the title (default "BuzzBingo", ≤ 100 chars), the TARGETS and `sound`;
  - insert with a new token, retrying on the (astronomically unlikely) PK collision.
  - Returns `{id, url}`.
- [x] `list` (GET) (R-ADM-5): sessions newest first, with player counts (`LEFT JOIN … GROUP BY`) and URLs.
- [x] `delete` (POST): delete by id (cascades); unknown id → 404.
- [x] No auth code in the app: Apache enforces it (R-ADM-1, D-04).
- [x] `t/50-admin.t`:
  - `create` happy path: TARGETS are normalized in the DB, the URL is shaped right, and `base_url` override works;
  - validation errors;
  - missing CSRF header → 403;
  - `list` order and counts;
  - `delete` cascades: the player API afterwards returns 404 for that session.
- [x] Commit: "Add admin API".

## 5. Entry points & dev server

- [x] `www/api.cgi` and `www/admin/api.cgi` (R-STACK-1a): `FindBin` + `use lib` pointing at `lib/` and at `local/lib/perl5` (if present), then `Plack::Handler::CGI->new->run(BuzzBingo::App->to_app)` (resp. `Admin`). Mark both executable (`chmod +x`, committed with the mode bit).
- [x] `bin/dev.psgi` (R-STACK-1b), using `Plack::Builder`:
  - mount `/buzzbingo/api.cgi` → `BuzzBingo::App`;
  - mount `/buzzbingo/admin/api.cgi` → `BuzzBingo::Admin`;
  - mount `/buzzbingo` → static files from `www/` via `Plack::App::File`, plus a tiny middleware that maps a trailing `/` to `index.html`;
  - `/` redirects to `/buzzbingo/`.
  - The prefix comes from `BUZZBINGO_PREFIX` (default `/buzzbingo`), so dev can match a non-default production prefix.
- [x] No admin auth in dev (D-25); `dev.psgi` prints a loud startup banner to STDERR, e.g. `*** DEV SERVER: admin pages are UNAUTHENTICATED — do not expose! ***`.
- [x] Smoke test: `plackup bin/dev.psgi`, then `curl` the `session`/`create` endpoints. Also run the CGI scripts directly with `REQUEST_METHOD=GET QUERY_STRING='action=session&s=x' ./www/api.cgi` to check the CGI handler wiring.
- [x] `t/60-cgi.t` (optional, cheap): run `www/api.cgi` as a subprocess with a CGI environment and check the status line and JSON. This catches broken `use lib` paths.
- [x] Commit: "Add CGI entry points and dev server".

## 6. Front-end

### 6.1 Shared
- [x] `www/style.css`, shared by both pages (the admin page links `../style.css`):
  - layout, board grid and toasts;
  - the CALLED overlay (semi-transparent honey-coloured orange/yellow dauber, R-PLAY-3, D-40);
  - the BINGO blink animation, with a `prefers-reduced-motion` fallback (R-NOTIF-3);
  - phone portrait + desktop (R-PLAY-1).
  - Bee theme: black & yellow (honeycomb/stripes), silly but readable (R-NF-6, D-40).
- [x] All dynamic text goes through `textContent` / `createElement`, never `innerHTML` (R-NF-2). Use relative URLs only (`api.cgi`, `../style.css`) (R-DEPLOY-1).

### 6.2 Player page — `www/index.html` + `www/app.js`
- [x] Bootstrap: read `s` from `location.search`; if it's missing or `session` returns 404, show the "No such session" screen (R-SESS-2). Otherwise show the title.
- [x] Login view (R-LOGIN-1, R-LOGIN-6):
  - name input + "Play" button;
  - if `localStorage['buzzbingo:'+s]` exists, auto-login;
  - on 404/400 from an auto-login, clear the stored name and show the prompt;
  - "Not you? Switch player" link.
- [x] Board view (R-PLAY-1..5):
  - render the N×N grid from `cells`;
  - FREE = 🐝 with `aria-label`/`title` "FREE" (R-PLAY-2);
  - click → optimistic toggle → POST `cell`, reverting and showing an error toast on failure;
  - shrink the font for long TARGETS (a CSS `clamp()` and/or a small JS fit loop);
  - header with title, player name, players list with 🎉, and the mute toggle.
- [x] Polling loop (R-NOTIF-1, R-NOTIF-7):
  - `since` starts at `now` from login;
  - poll every `poll_ms` using `setTimeout` chaining (no `setInterval` pile-up), with back-off on errors;
  - update the players list and own board (multi-tab sync), skipping cells that still have an in-flight request;
  - a 404 while polling → "No such session" screen. A 400 while polling (e.g. invalid stored name) → clear the stored name and return to the name prompt.
- [x] Toasts (R-NOTIF-2..5):
  - JOIN `"X joined"`, CALL `"X called: T"`, BINGO `"X: BINGO!"` (blinking);
  - filter out the player's own events, except that their own BINGO triggers the local banner and sound; this includes their own JOIN, which the first poll after login returns (D-35);
  - auto-dismiss after 6 s / 12 s; click to dismiss.
- [x] Celebration banner for the player's own BINGO (with 🍯, D-40), driven by the `cell` response's `bingo_lines` increasing. That's immediate and doesn't wait for the poll (R-BINGO-5).
- [x] Sound (R-NOTIF-6):
  - only if the session's `sound` is on;
  - Web Audio synthesized "spiralling buzz" (D-40): sawtooth oscillator with an exponential pitch sweep upwards (e.g. ~110 → ~880 Hz over ~1.5 s), a fast LFO (~30 Hz) on gain or frequency for the buzz, a `StereoPannerNode` driven by an LFO whose rate rises with the pitch (the "spiral"), a low-pass filter to tame harshness, and a gain envelope (quick attack, fade-out);
  - `AudioContext` created/resumed on the Play click or the first board click;
  - 🔇/🔊 toggle persisted in `localStorage`;
  - plays on any BINGO event, including the player's own.

### 6.3 Admin page — `www/admin/index.html` + `www/admin/admin.js`
- [x] Create form (R-ADM-2): size select (3×3 only), title, TARGETS textarea, sound checkbox, "Create session" button. POST `create` with the `X-Requested-With: buzzbingo` header.
- [x] Result box (R-ADM-4): read-only URL field, "Copy" button (Clipboard API, falling back to select + `execCommand` / "press Ctrl+C"), "Open" link.
- [x] Session list (R-ADM-5): title, created date, #players and link, newest first, with a "Delete" button behind `confirm()`. Refresh after create/delete.
- [x] Show server validation errors inline.

- [x] Browser check via Playwright MCP against `plackup` (D-39, procedure in `CLAUDE.md`): walk through the spec §12 manual items 2–8 with two players in separate tabs; console errors; phone + desktop screenshots. Then the owner does the final visual check (incl. sound). *(Claude's browser check and owner's visual/sound check done 2026-11-28.)*
- [x] Commit(s): "Add player front-end", "Add admin front-end". Split further if it gets large.

## 7. Deployment artifacts & docs

- [x] `deploy/apache-buzzbingo.conf` (R-DEPLOY-1..5, D-18). At the top: `Define BUZZBINGO_PREFIX /buzzbingo`, `Define BUZZBINGO_ROOT /opt/buzzbingo`. Then:
  - `Alias ${BUZZBINGO_PREFIX} ${BUZZBINGO_ROOT}/www`;
  - `<Directory ${BUZZBINGO_ROOT}/www>`: `Options +ExecCGI -Indexes`, `AddHandler cgi-script .cgi`, `DirectoryIndex index.html`, `Require all granted`;
  - `<Directory ${BUZZBINGO_ROOT}/www/admin>`: `AuthType Basic`, `AuthName "buzzbingo admin"`, `AuthUserFile /etc/apache2/buzzbingo.htpasswd`, `Require valid-user`;
  - commented-out `SetEnv BUZZBINGO_*` examples, including `BUZZBINGO_BASE_URL`.
  - Make sure `data/`, `lib/` etc. are not reachable: only `www/` is aliased.
  - Also add `RedirectMatch ^${BUZZBINGO_PREFIX}$ ${BUZZBINGO_PREFIX}/` so the no-trailing-slash URL works.
- [x] Check the snippet syntax locally if possible (`apache2ctl -t` needs root and an Apache install, so this may have to wait until §9). *Done better than planned: a private, unprivileged Apache 2.4.65 (scratchpad config, 127.0.0.1:8099, `mod_cgid`) ran the snippet with only the `Define` values changed: auth, CSRF, CGI APIs, `SetEnv`, the 301 redirect and 403s for `lib/`/`data/`/traversal all checked, plus a prefix change via `Define`. Note: `ScriptSock` must be a short path (Unix socket limit ~108 bytes).*
- [x] `README.md`:
  - what it is;
  - install steps (spec §2.1, with the git-clone flow and how to change the prefix);
  - updating (`git pull`);
  - local dev (`plackup bin/dev.psgi`);
  - dev/test-only packages (`libhttp-message-perl` for `HTTP::Request::Common`, not needed in production);
  - tests (`prove -l t`);
  - configuration env vars; leave `BUZZBINGO_BASE_URL` unset (session links are then derived from the request and absolute) unless the public URL differs from what Apache sees (e.g. behind a reverse proxy); if set, it must be a full URL with scheme + host, since a path-only value yields relative links that don't work in emails (R-ADM-4);
  - troubleshooting: `data/` permissions, `a2enmod cgid`, the Apache error log.
- [x] Commit: "Add Apache config and README".

## 8. Consistency pass

- [x] Sync `spec.md` with what was built:
  - R-LOGIN-1 and §12 item 1 still hard-code `/buzzbingo/`; change them to `<prefix>/`;
  - R-NF-1 says "can be wrapped in Plack/FastCGI"; it's already Plack, so rephrase to "switched to FastCGI";
  - `session` now also returns `poll_ms`.
  - §2.2 layout: add `Error.pm` and `Web.pm` (D-29, D-34);
  - R-STACK-1a: `$FindBin::RealBin` + optional `local/lib/perl5` (D-38);
  - §8.1: `login`/`poll` `now` is the cursor (server time − 1 ms, D-35);
  - §2.1 install steps: match the README (`chown www-data:www-data …/data` after the clone, `apache2ctl configtest`, conf name `buzzbingo.conf`);
  - §8.2: `create` `size` optional; `list` items also carry `size`, `sound` (D-37); `board_sizes` config (D-36).
- [x] Record any new decisions made during implementation in `context.md` (D-24 … D-26 already record the plan-review answers).
- [x] Full `prove -l t` run; `perl -c` on both CGI scripts.
- [x] Commit: "Sync spec/context with implementation".
- [x] Hand over to the owner for review/merge of `initial-build` → `main`.

## 9. Target deployment (later, with owner; D-17, D-21)

- [x] On the Debian 11 VM (or a Debian 11 test VM): `apt install libdbi-perl libdbd-sqlite3-perl libplack-perl`, `a2enmod cgid`, clone, `data/` ownership, htpasswd, enable the conf, reload.
- [x] Run `prove -l t` there (Perl 5.32), to confirm D-17. In particular `t/30-db.t`: explicit `BEGIN IMMEDIATE` / AutoCommit handling with DBD::SQLite 1.66 (D-31).
- [x] Walk through all spec §12 manual items on the real host over HTTPS.
- [x] Exercise the README "Switching it off and on" steps on the real host: off → 404 under the prefix, on → sessions still there (D-43).
- [-] Optional: a quick check on Ubuntu 22.04/24.04 (nice-to-have).
- [x] Fix and commit any findings.
