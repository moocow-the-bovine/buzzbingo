# BuzzBingo — Context & Decisions

Companion to [`spec.md`](spec.md). Records *why* things are the way they are. Append new decisions; don't rewrite history (mark superseded ones instead).

## Background

- Joke/gag project: a multi-user "buzzword bingo" (a.k.a. "bullshit bingo") for meetings. Keep it simple & silly.
- Hosting: a Debian 11 ("bullseye") VM with Apache already running; owner has root but wants minimal setup effort. AWS Amplify was mentioned as a possible alternative.
- Admin creates sessions; session links are shared by mail (copy+paste).

## Original desiderata (2026-11-26, paraphrased)

- Browser front-end; back-end on Debian 11 + Apache.
- Admin-only session creation (`.htpasswd`-style auth): board size (3×3 only), TARGET list, "create session" → shareable link.
- Players enter a name; unknown name → new random board (TARGETS without repetition, FREE spaces fill gaps); known name → board restored.
- Clicking a cell marks it CALLED (semi-transparent red overlay).
- Full row/column/diagonal → all other players see "[USER]: BINGO!".
- Nice-to-haves: debounced "TARGET called" notifications to others; blinking BINGO; admin option for an audio signal on BINGO.

## Decisions

| ID | Decision | Rationale |
|----|----------|-----------|
| ~~D-01~~ | ~~PHP 7.4 + SQLite + vanilla JS via mod_php.~~ *Superseded by D-14.* | |
| D-02 | Not targeting AWS Amplify. | Amplify hosts static front-ends + serverless (Lambda/AppSync) back-ends; it would need a different architecture (e.g. DynamoDB + AppSync subscriptions). Not worth it for a gag; the Debian box is available. Revisit only if the VM goes away. |
| D-03 | **Short polling (~2 s)** instead of WebSockets/SSE. | WebSockets need a long-running process + `proxy_wstunnel`; SSE under mod_php ties up one Apache worker per client *(PHP wording predates D-14; same holds for CGI)*. Polling is dumb, robust, and plenty fast for a meeting gag at this scale. |
| D-04 | Admin auth by **Apache Basic Auth** on `admin/` (not in PHP). *(PHP wording predates D-14: no auth code in the Perl app either.)* | Matches the ".htpasswd" wish; zero auth code in the app. HTTPS recommended. Plus a custom-header check on admin POSTs as a cheap CSRF guard. |
| D-05 | Session ID = random 12-char token in the query string (`?s=…`). Link possession = access. | Shared by mail anyway; no `mod_rewrite` needed. |
| D-06 | Player identity = name only, case-insensitive, no password; remembered in `localStorage`. | Requested behaviour ("known name → restore board"). Impersonation is possible and accepted (it's a joke). |
| D-07 | FREE cells are **pre-called** and not clickable. | Classic bingo free-space semantics. Note: with few TARGETS a board may start with a BINGO line already complete — no BINGO event is emitted at board creation (only on increases caused by a click). Silly, acceptable. |
| D-08 | If there are more TARGETS than cells, each board gets a random **subset**. | Makes boards differ between players, which is the point of bingo. |
| D-09 | CALL notifications debounced **server-side** (5 s `visible_at`, cancel on un-call); poll cursor is a server **timestamp**. | Server-side debounce means a mis-click never leaks to anyone regardless of client behaviour. Delayed visibility breaks id-based cursors (a lower-id event can become visible after a higher-id one), hence timestamps. All timestamps come from the single server clock. |
| D-10 | BINGO events: emitted whenever the count of complete lines **increases**; **not** debounced; never retracted. | Simple, immediate, funny. Re-triggering via un-call/re-call is a feature, not a bug. |
| D-11 | Sound is synthesized via Web Audio (no asset files); per-session admin switch + per-client mute. | No binary assets to ship; browsers need a user gesture to unlock audio — the "Play" click provides it. |
| D-12 | Sessions are immutable and never auto-expire; admin can list & delete. | Minimal admin UI; small scale makes cleanup a non-issue. |
| D-13 | Board size is a parameter everywhere, but only 3×3 offered. | Per desiderata; cheap to keep generic. |
| D-14 | **Perl 5.32 CGI + SQLite (DBI/DBD::SQLite) + vanilla JS** (2026-11-26). | Owner is a Perl fan. Plain CGI under the existing Apache is as low-setup as PHP (`a2enmod cgid` + two Debian packages *(three since D-16: Plack)*), no daemon. Per-request process start (~30–50 ms) is fine at this scale; Plack/FastCGI is an upgrade path that keeps the API. Node (via `nvm`) was offered but rejected: it would need a long-running process, a systemd unit and an Apache reverse proxy. ~~Raw CGI parsing instead of `CGI.pm`.~~ *Request handling superseded by D-16.* |
| D-15 | Scale: max ~10 players per session; CPAN modules allowed if they make the code cleaner (prefer Debian-packaged ones; else `cpanfile` + `cpanm -L local`). (2026-11-26) | Owner input. Confirms polling + CGI is ample. |
| D-16 | Back-end written as **Plack/PSGI** apps, run as CGI via `Plack::Handler::CGI`. (2026-11-28) | Debian-packaged (`libplack-perl`); gives Apache-free local dev (`plackup`), HTTP-level tests (`Plack::Test`), and a trivial FastCGI upgrade path. |
| D-17 | Target **Perl 5.32** (Debian 11); dev machine is Debian 12 (5.36). Ubuntu 22.04/24.04 support is a nice-to-have. Real-target testing (VM or Debian 11 VM) deferred until deployment. (2026-11-28) | Owner input. Avoid 5.36-only features (`builtin::`, `use v5.36` bundle). |
| D-18 | URL prefix default `/buzzbingo`, configurable at install time via one `Define` in the Apache snippet; app derives URLs from the request, optional `BUZZBINGO_BASE_URL` override; other config via `BUZZBINGO_*` env vars. (2026-11-28) | Owner wants the prefix configurable (Apache config and/or env). Deriving from the request keeps it to a single knob. |
| D-19 | HTTPS is available on the target Apache and assumed. (2026-11-28) | Owner input; makes Basic Auth acceptable (D-04). |
| ~~D-20~~ | ~~Theming: 🐮 for FREE cells; silly tone encouraged.~~ *Superseded by D-40.* (2026-11-28) | Owner input. |
| D-21 | Deploy via `git clone` into `/opt/buzzbingo`, update with `git pull`; README + shipped Apache snippet. (2026-11-28) | Owner input; simplest thing that works. |
| D-22 | Tests: `prove` with Test::More + Plack::Test; manual browser checklist (spec §12); no JS test framework. (2026-11-28) | Owner input. |
| D-23 | Workflow: small commits on branch `initial-build`; owner merges to `main` locally. No remote yet (GitHub later). (2026-11-28) | Owner input. |
| D-24 | Tests fake the clock by overriding `BuzzBingo::Util::now()` (always called fully qualified); no `sleep` in tests. (2026-11-28) | Owner input; fast, deterministic debounce tests. |
| D-25 | Dev server (`plackup bin/dev.psgi`) has no admin auth, but prints a loud warning banner at startup. (2026-11-28) | Owner input; simplest dev loop, banner guards against accidental exposure. |
| ~~D-26~~ | ~~BINGO sound is a Web-Audio-synthesized "moo".~~ *Superseded by D-40.* (2026-11-28) | Owner input; fits the cow theme (D-20). |
| D-27 | Project renamed **BuzzBingo**: Perl namespace `BuzzBingo::` (`lib/BuzzBingo/`), env vars `BUZZBINGO_*`, default URL prefix `/buzzbingo`, Apache files `apache-buzzbingo.conf` / `buzzbingo.htpasswd`, DB `buzzbingo.sqlite`, `localStorage` key `buzzbingo:<TOKEN>`, CSRF header value `buzzbingo`. Default session title "BuzzBingo". Target install dir `/opt/buzzbingo`; upstream repo (when created) will be `buzzbingo`. Only the current dev checkout directory is still named `bsbingo`. (2026-11-28) | Owner input. |
| D-28 | Workflow: the main session is coordinator *and* implementer; one read-only `reviewer` subagent (`.claude/agents/reviewer.md`) reviews each `plan.md` `## N.` section (max 3 rounds; coordinator triages and decides). Only the coordinator writes `context.md`, commits, and talks to the owner. Check in with the owner after every `## N.` section. Contract lives in `CLAUDE.md`; no separate `contract.md` or coder subagent. (2026-11-28) | Owner input. A fresh-context reviewer adds value; a separate coder would mostly re-derive context. `CLAUDE.md` is loaded automatically by all agents. |
| D-29 | User-facing errors are `BuzzBingo::Error` objects (HTTP status + message), thrown by normalizers and handlers; any other `die` becomes a generic 500 with details on STDERR. Normalizers reject non-string input (JSON arrays/objects/booleans) with a 400. (2026-11-28, via reviewer) | Keeps 4xx vs. 500 apart without string matching; normalizers are the server-side input gate (R-NF-2). |
| D-30 | Server timestamps (`BuzzBingo::Util::now()`, and `visible_at`) are rounded to milliseconds (`BuzzBingo::Util::ms`). (2026-11-28, via reviewer) | JSON::PP prints floats with ~15 significant digits; full `Time::HiRes` precision would not survive the round trip, duplicating or losing events at the `since` cursor (D-09). |
| D-31 | DB helpers: `BuzzBingo::DB::txn` starts with an explicit `BEGIN IMMEDIATE` inside its `eval` (so a failed BEGIN, e.g. on busy timeout, still rolls back and restores AutoCommit on the cached handle). DBD::SQLite's `begin_work` would only issue its (immediate) BEGIN lazily at the first statement; the explicit form is clearer and testable. JSON in TEXT columns uses a non-`utf8` JSON::PP object (character strings, because of `sqlite_unicode=1`), distinct from the byte-oriented HTTP JSON object in `BuzzBingo::Util`. Test hook is `disconnect()` (not `reset()`: CORE clash). (2026-11-28, via reviewer) | Write lock before the read-modify-write in `cell` (R-DB-2); avoids double/mis-encoding UTF-8. |
| D-32 | Names/TARGETs/titles: zero-width spaces, BOM, word joiner and bidi controls are stripped; other format characters (e.g. ZWJ in emoji sequences) are kept. (2026-11-28, via reviewer) | Prevents invisible or bidi-garbled names without breaking emoji. |
| D-33 | Every API request that reads or writes events takes its timestamp (`now()`) *inside* a `BEGIN IMMEDIATE` transaction, `poll` included. (2026-11-28) | Serializes writers and polls: without it, a writer could take `now`=T₁, a concurrent poll take T₂>T₁ and read before the writer commits, and the client's next `since`=T₂ would skip the event forever (D-09). Cost (polls briefly take the write lock) is negligible at ≤10 players. Caveat: timestamps come from the wall clock (`Time::HiRes::time`), so a backward clock step (NTP) can hide events or let an un-call miss a pending CALL; accepted at this scale. (via reviewer) |
| D-34 | Shared PSGI plumbing lives in `BuzzBingo::Web` (dispatch on `action`, UTF-8 query decoding, JSON body ≤ 64 KiB → else 413, `BuzzBingo::Error` → 4xx, other errors → generic 500 + STDERR). (2026-11-28) | One place for both APIs (plan §3/§4); spec §2.2 layout to be synced in plan §8. |
| D-35 | The cursor returned to clients (`now` from `login` and `poll`) is the request time **minus 1 ms**, and `poll` selects `since < visible_at <= cursor`. (2026-11-28, via reviewer) | With ms timestamps (D-30) a write serialized right after a poll can share the poll's millisecond; `since < visible_at` would skip it forever. Holding the cursor 1 ms back delivers every event exactly once, at most ~1 poll late. |
| D-36 | Allowed board sizes come from config `board_sizes` (comma-separated, default `3`, env `BUZZBINGO_BOARD_SIZES`); `create` rejects others with 400. Session URLs are `<base>/?s=<id>`, with `<base>` = `BUZZBINGO_BASE_URL` or the request's scheme+host+`SCRIPT_NAME` minus the trailing `/admin/<script>` (else minus the last path segment; only the path is edited, so a root mount works). (2026-11-28) | Keeps the size check generic (D-13) and the prefix a single install-time knob (D-18). |
| D-37 | Admin API extras vs. spec §8.2: `create` treats `size` as optional (default: config `size`); `list` items also carry `size` and `sound`. (2026-11-28, via reviewer) | Harmless conveniences; recorded so the plan §8 spec sync picks them up. |
| D-38 | CGI entry points use `$FindBin::RealBin` (not `$FindBin::Bin`) and add `local/lib/perl5` to `@INC` when it exists; `bin/dev.psgi` finds the app root via `__FILE__`, not FindBin. The dev server rejects `..` paths before any filesystem check. (2026-11-28, via reviewer) | RealBin survives symlinked install dirs; `local/` supports cpanm/Carton deps (D-15); under plackup FindBin points at plackup's own directory. |
| D-39 | Browser checks for the front-end use the **Playwright MCP server** (`@playwright/mcp`, unpinned `@latest` by owner's choice), run as user `claude` via `sudo -n -H -u claude` (Node ≥ 20 from nvm under `~claude`; system Node 18 is too old), headless Chromium with `--isolated --no-sandbox`; `file:` URLs stay blocked (default). The coordinator starts `bin/dev.psgi` on 127.0.0.1 with a temp data dir, walks spec §12 items 2–8 (two players in separate tabs, console errors, phone + desktop screenshots), then stops the server and closes the browser. Checks are preliminary and uncommitted; the owner does the final visual/sound check. MCP output goes to `.playwright-mcp/` (git-ignored). Procedure in `CLAUDE.md`. (2026-11-28) | Owner set it up. Running as `claude` keeps browser and file access inside the sandbox ACLs; MCP over stdio needs no open port. Fits D-22 (no JS test framework in the repo). |
| D-40 | **Bee theme** (supersedes D-20, D-26): 🐝 (U+1F41D) marks FREE cells, 🍯 (U+1F36F) decorates the own-BINGO banner; black & yellow styling; CALLED markers honey-coloured (orange/yellow) instead of red; BINGO sound is an ascending sawtooth "spiralling buzz" (rising pitch + fast buzz modulation + stereo pan swirling faster as it rises); user-facing messages use bee puns ("Bzzz", "the bees are confused"). (2026-11-28) | Owner input: the project is called BuzzBingo (D-27), so bees beat cows. |
| D-41 | Player-page robustness: each cell request is tied to a login generation (`loginGen`) and the name at click time; a poll's board is only applied if no local board change happened since that poll started (`boardSeq`); all `fetch`es time out after 15 s; a 2xx with an unparsable body counts as a network error. Only a 404 from `cell` ends the game, a 400 from `cell` reverts the click with a toast; 400/404 from `poll` or auto-login clears the stored name. The board re-render keeps keyboard focus. (2026-11-28, via reviewer) | Prevents cross-player writes after "Switch player", stale-poll reverts and false BINGO banners, and silently stopped polling on stalled connections. |
| D-42 | Admin Basic Auth over plain HTTP: because `a2enconf` makes the snippet global (port 80 too), the README and the snippet header ask for an HTTP→HTTPS redirect or including the snippet only in the `:443` vhost, rather than adding `mod_ssl`-dependent directives. The dev server is documented with `--host 127.0.0.1`. (2026-11-28, via reviewer) | Keeps the snippet `mod_ssl`-free; R-DEPLOY-4 / D-19 assume HTTPS, this makes the assumption explicit. |
| D-43 | **Operating mode: switched off between meetings.** The app is expected to run only occasionally at the owner's explicit request; otherwise it is disabled with `a2disconf buzzbingo` (and optionally `a2dismod cgid`, since it also activates Debian's stock `/cgi-bin/`). Disabling keeps checkout, DB and sessions; re-enabling resumes them. Documented in README "Switching it off and on". (2026-11-28) | Owner input |

## Maybe later

- Players see toasts for their *own* CALL events (owner ambivalent; currently: no).
- Admin live view of a session (all boards and their state).
- Stale session cleanup (cron job?) — also listed in spec §11.
- Alternative BINGO sounds: classic "ta-da" arpeggio, or the old "moo" (maybe as a per-session admin choice next to the buzz).
- Same player's *other* tabs: banner + sound on the own BINGO too (currently only the tab that clicked celebrates; other tabs skip own events from `poll`). (via reviewer, plan §8)
- Target-set (session) presets, with a corresponding dropdown on the admin page.
  - Presets can perhaps be stored in git, identified by file basename (or in a JSON or YAML file with all admin-relevant options).
  - Alternately, presets might be stored in the DB by a "Save" button in the admin UI (next to "Delete" for a created session), stored preset name is "<TIMESTAMP> <TITLE>".
- Player button to re-generate a new board.
- CALLs show not just as toast notifications but as large banners: only the TARGET occurs in the banner, not the PLAYER who called it.
- Admin page active session list: show timestamps in 24-hour ISO format with numeric timezone offset (YYYY-MM-DD HH:MM:SS+ZZZZ)
- Admin page title: "Queen bee's desk" -> "Queen bee's nest"
- UI wart: page flicker when marking: every marker is redrawn (presumably with an animation), even pre-existing ones. only the new marker should be animated.
- POD docs for lib/**.pm
- HTTP API docs in docs/http-api/*.md
- app versioning (displayed in UI too)

## Open questions

_None currently._ (Answered questions from 2026-11-26/28 are folded into D-16 … D-23 and "Maybe later".)
