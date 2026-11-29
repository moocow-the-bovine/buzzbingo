# BuzzBingo — 001-bells-whistles: Implementation plan

Implements [`spec.md`](spec.md) (rationale: [`context.md`](context.md), D-44 … D-49). Procedure per `## N.` section as in `CLAUDE.md`:

1. implement, keeping `prove -l t` green;
2. browser checks for front-end changes;
3. reviewer;
4. triage;
5. commit on `001-bells-whistles`;
6. check in with the owner.

Sections are ordered so that none depends on a later one:

- §2 (in-place board rendering) comes before §4 and §5, which build on it.
- §3 (sizes, center FREE, DB migration) comes before §6 (presets carry `center_free`).
- The docs come last (§7), when the API is final.

## 1. Version and the admin `info` action (T-1; R-VER-*, R-SIZE-2 server side)

- [x] `lib/BuzzBingo.pm`: `package BuzzBingo;` with `use strict; use warnings; use utf8;` and `our $VERSION = '0.0.1';`, nothing else yet (POD comes in §7) (R-VER-1).
- [x] `BuzzBingo::Web::dispatch`: add `X-BuzzBingo-Version` to every response, including 4xx/5xx and the 405/413 paths (R-VER-3).
- [x] Player `session`: add `version` (R-VER-4).
- [x] Admin `info` (GET): `{version, board_sizes, size}`, with sizes from `_allowed_sizes()` (R-VER-4, §8.2). It doesn't need the CSRF header (GET).
- [x] Footer on the player page and admin page: `<footer class="version">` filled from `session` resp. `info`, hidden until the version is known. Style it small and muted, and make sure it doesn't push the board off a phone screen (R-VER-5).
- [x] Tests:
  - `t/10-util.t` or a new `t/01-version.t`: the `$VERSION` format;
  - `t/40-app.t`: the header on a success and an error response, `version` in `session`;
  - `t/50-admin.t`: `info` fields and the header;
  - `t/00-compile.t`: `use_ok` for `BuzzBingo`.
- [x] Browser check: the footer on both pages (phone + desktop screenshot), no console errors.
- [x] Review, triage, commit, check in.

## 2. Admin timestamps and flicker-free board rendering (T-4, W-1; R-ADMTS-*, R-RENDER-*)

- [x] `admin.js`: helper `isoLocal(epochSeconds)` → `YYYY-MM-DD HH:MM:SS+ZZZZ` built from `Date` getters and `getTimezoneOffset()` (the offset's sign is inverted, so negative offsets give `+`; minutes are zero-padded). Use it for the "Created" column (R-ADMTS-1/2).
- [x] `app.js`: split `renderBoard()` into two functions (R-RENDER-2):
  - `buildBoard()`: creates the cell buttons once per board (login, switch, new board, or a poll board whose texts/FREE flags differ) and attaches click handlers by index. No marker animates on a build.
  - `updateBoard()`: updates the existing buttons in place: `called`/`pending` classes, `aria-pressed`. It adds a transient `dab` class only on a not-called → called transition and removes it on `animationend`.
- [x] `style.css`: move the dab `animation` from `.cell.called::after` to `.cell.called.dab::after`. Keep the `prefers-reduced-motion` rule (R-RENDER-1).
- [x] Call `fitText()` only after `buildBoard()` and on resize, not on every update (R-RENDER-3). Keyboard focus is kept naturally, since buttons are no longer replaced. Remove the old focus workaround if it is no longer needed.
- [x] Poll sync: decide between build and update by comparing `text`/`free` as well as `called`. This is also needed for §4 (R-NEWB-6).
- [x] Browser check:
  - click several cells; only the clicked one animates; earlier markers stay put across polls (a few screenshots in quick succession, or check `getAnimations()` via `browser_evaluate`);
  - a second tab of the same player: the change arrives via poll and animates only that cell;
  - admin "Created" column format;
  - no console errors.
- [x] Review, triage, commit, check in.

## 3. Board sizes and center FREE (F-4, F-5; R-SIZE-*, R-CFREE-*, R-DB-3/4)

- [x] `BuzzBingo::DB`: `SCHEMA_VERSION` 2.
  - A fresh DB: the `sessions` table has `center_free INTEGER NOT NULL DEFAULT 0`.
  - A version-1 DB: run `ALTER TABLE sessions ADD COLUMN center_free INTEGER NOT NULL DEFAULT 0`.
  - Both in the existing bootstrap transaction, re-checking `user_version` inside it, so two concurrent first requests don't both migrate (R-DB-3/4).
- [x] `BuzzBingo::Board::generate($size, \@targets, %opts)`: with `center_free => 1` and odd `$size`, the center cell (index (N²−1)/2) is FREE, and the other N²−1 cells are filled and shuffled as before. If `center_free` is set for an even size, die (internal error: the caller validates) (R-CFREE-2).
- [x] Config: `board_sizes` default `3,4,5` (R-SIZE-1).
- [x] Admin `create`:
  - accept `center_free` (bool, default false);
  - 400 "Center FREE needs an odd board size. Bzzz." for even sizes;
  - store it.
  - Factor the option validation (title, size, targets, sound, center_free) into one function that §6's preset loader can reuse, e.g. `BuzzBingo::Admin::normalize_options(\%params) → \%opts` (R-CFREE-1).
- [x] Admin `list`: add `center_free`.
- [x] Player `login`: pass the session's `center_free` to `generate`.
- [x] Admin page:
  - fill the size select from `info` (`3×3`, …), with the default selected (R-SIZE-2);
  - the "Center cell always FREE 🐝" checkbox is shown only for odd sizes and sent as `false` when hidden (R-CFREE-1);
  - the session list gets a "Size" column with 🐝 for center-FREE sessions (R-SIZE-3).
- [x] Player page CSS: 4×4 and 5×5 boards fit a ≈390 px-wide viewport without horizontal scrolling. Scale the cell padding and the FREE 🐝 size with `--n`, and check that `fitText` still shrinks long TARGETs, with an 8 px minimum (R-SIZE-1, R-PLAY-1).
- [x] Tests:
  - `t/20-board.t`: N = 4 and 5 (generation, lines); `center_free` for N = 3 and 5 with fewer and more TARGETs than cells (center FREE, no repeats, cell count); even size dies;
  - `t/30-db.t`: migration of a hand-built version-1 DB (column added, existing rows get 0, `user_version` = 2); a fresh DB is at 2;
  - `t/50-admin.t`: create with sizes 3/4/5, rejection of size 6 and of `center_free` with size 4; `list` fields;
  - `t/40-app.t`: login on a center-FREE 5×5 session gives a FREE center.
- [x] Browser check:
  - create 4×4, 5×5 and 5×5-center-FREE sessions;
  - the checkbox appears/disappears with the size;
  - boards at phone and desktop size, with long TARGETs;
  - BINGO on a 5×5 board;
  - the "Size" column;
  - no console errors.
- [x] Review, triage, commit, check in.

## 4. New board (F-1; R-NEWB-*)

- [x] Player `newboard` (POST `{s, name}`), in one `BEGIN IMMEDIATE` transaction:
  - look up the session and player (404s as in `cell`);
  - `generate` with the session's size, TARGETs and `center_free`;
  - `UPDATE players SET cells, called = initial_called(...)`;
  - no events.

  Returns `{board: {size, cells}, bingo_lines}` (R-NEWB-3/4, §8.1).
- [x] `app.js` / `index.html`: a "New board" link-styled control next to "Switch player" (R-NEWB-1).
  - Clicking it: `confirm()` with a bee-ish text (R-NEWB-2), then enqueue the request on `state.queue` behind pending cell requests, guarded by `loginGen`. Disable the control while it is pending.
  - On success: `pending.clear()`, take over the cells, `state.lines` = `bingo_lines` without a celebration, `boardSeq++`, `buildBoard()`. Highlights are cleared too (relevant once §5 exists).
  - On error: a toast. A 404 goes to `handleGone` (R-NEWB-5).
- [x] Other tabs: the §2 poll sync already rebuilds on text changes. Verify that `state.lines` is recomputed there without a celebration (R-NEWB-6).
- [x] Tests (`t/40-app.t`):
  - a new board is stored and its marks reset;
  - the name is kept;
  - the response shape;
  - no JOIN/BINGO event even when the new board has a complete line (few TARGETs → all FREE);
  - a pending CALL from the old board still becomes visible;
  - center FREE is respected;
  - 404 for an unknown player/session, 400 for a bad name;
  - GET → 405.
- [x] Browser check:
  - confirm → new board, marks gone, no banner/sound;
  - cancel → unchanged;
  - a second tab of the same player switches within a poll or two;
  - the other player sees no event;
  - phone layout of the header with the extra control;
  - no console errors.
- [x] Review, triage, commit, check in.

## 5. CALL highlight (F-3; R-HILITE-*)

- [x] `app.js`: in `handleEvent`, for a `call` from another player, find the own non-FREE cell with `text === ev.text`. If found, highlight it:
  - remove the `buzzed` class, force a reflow, add it again (this restarts the highlight);
  - (re)start a per-index timer of `CALL_HILITE_MS` = 4000;
  - track it in `state.hilite: Map(index → timer)`.

  `updateBoard()` keeps the class. `buildBoard()` and new board/switch/logout clear the map and its timers (R-HILITE-1/3/4).
- [x] `style.css`: `.cell.buzzed`: a slight `transform: scale(1.06)` lift, a drop shadow, and a pulsing honey outline/glow via `outline`/`box-shadow` keyframes. Raise its `z-index` so neighbours don't clip it, and make sure the grid doesn't reflow. With `prefers-reduced-motion`: a static outline + tint (R-HILITE-2).
- [x] Browser check:
  - Bob calls a TARGET Alice has → Alice's toast + cell highlight ~5 s later, for ~4 s;
  - Carol without that TARGET → only the toast;
  - two quick CALLs → two cells highlighted at once;
  - a repeat CALL restarts the highlight;
  - readability at phone/desktop (screenshots during the highlight);
  - the own CALL highlights nothing;
  - no console errors.
- [x] Review, triage, commit, check in.

## 6. Presets (F-2; R-PRESET-*)

_Note (D-53): the option validation planned in §3 as `BuzzBingo::Admin::normalize_options` / `_allowed_sizes` now lives in `BuzzBingo::Options` (`normalize`, `allowed_sizes`)._

- [x] Config: `preset_dir` (default `<app root>/presets`, env `BUZZBINGO_PRESET_DIR`) (R-PRESET-1).
- [x] `lib/BuzzBingo/Preset.pm`:
  - `load_all()` → sorted (case-insensitive) list of `{name, title, size, targets, sound, center_free}`.
    - Reads `*.json` regular files, skipping dotfiles and subdirectories; a missing directory → `[]`.
    - Size limit 64 KiB; strips a BOM; decodes UTF-8 JSON; requires an object.
    - Fills missing keys with defaults and ignores unknown ones.
    - `targets` must be an array of strings; it is joined with `"\n"` and validated via the §3 `normalize_options`.
    - Invalid files: `warn` with the file name + reason, then skip.
  - `from_session($row)` → the preset object for a session row (R-PRESET-1/2/3).
- [x] Admin actions: `presets` (GET) → `load_all()`; `preset` (GET `id`) → `from_session`, 404 for an unknown id (§8.2).
- [x] `presets/example.json`: a generic, silly buzzword list (≥ 9 TARGETs, size 3, sound on) (R-PRESET-7).
- [x] Admin page, dropdown (R-PRESET-4):
  - a "Preset" select above the form with a placeholder option, filled from `presets`;
  - picking an option fills title, size (the option must exist), TARGETs (joined with newlines), sound and center FREE (and updates the checkbox visibility), then resets the select to the placeholder;
  - the "no presets" hint and the error display.
- [x] Admin page, export (R-PRESET-6):
  - a "Preset" button per session row toggles a detail row with a read-only `<textarea>` holding `JSON.stringify({title, size, targets, sound, center_free}, null, 2)` from the `preset` action;
  - a "Copy" button (shared copy helper with the URL copy, including its fallback);
  - the hint `presets/<slug>.json`.
- [x] README: a "Presets" section (directory, format, export button, `BUZZBINGO_PRESET_DIR`).
- [x] Tests (new `t/55-preset.t` with a temp `BUZZBINGO_PRESET_DIR`):
  - a valid file;
  - missing keys → defaults; unknown keys ignored;
  - a BOM;
  - invalid JSON / non-object / bad size / even size with center FREE / non-string target / too large → skipped with a warning (captured via `$SIG{__WARN__}`);
  - dotfiles and subdirectories ignored; a missing directory;
  - sort order;
  - a round trip: create session → `preset` → write the result to a file → `presets` returns the same options.
  - `presets`/`preset` over HTTP, 404 (in `t/55-preset.t`, next to the file tests).
- [x] Browser check:
  - the dropdown lists `example` and fills the form;
  - the export row shows JSON; "Copy" works (or the fallback message appears in headless mode);
  - saving that JSON into the temp preset dir and reloading → it is listed and fills the same options;
  - the no-presets hint with an empty dir;
  - no console errors.
- [x] Review, triage, commit, check in.

## 7. Documentation (T-2, T-3; R-POD-*, R-APIDOC-*, R-VER-2)

- [x] POD after `__END__` in every `lib/**.pm` (R-POD-1/2):
  - `NAME`, `DESCRIPTION`, and `FUNCTIONS` covering each public sub (arguments, return value, thrown `BuzzBingo::Error`s);
  - `lib/BuzzBingo.pm` also gets the module overview and the pointers to the README, specs and API docs.
- [x] `t/05-pod.t`: `Pod::Checker` over `lib/**.pm` (0 errors, 0 warnings); each public sub (parsed from `^sub (\w+)` without a leading `_`) appears in an `=head2`/`=item` line (R-POD-3).
- [x] `docs/http-api/README.md`, `player.md`, `admin.md` per R-APIDOC-1/2:
  - each action: method, params, response, errors, and a `curl` example with a sample response;
  - event types;
  - the preset file format.

  Check the examples against the dev server.
- [x] Test (e.g. `t/06-apidocs.t`): every key of the `%ROUTES` tables has a `## <action>` heading in the matching docs file (R-APIDOC-4). This needs the route tables to be reachable from the test, e.g. a small `routes()` accessor in `App`/`Admin`, or parsing the source.
- [x] README: a "Versioning" section (`$VERSION` in `lib/BuzzBingo.pm`, a patch-level bump per feature branch before merging, per `CLAUDE.md`) and links to `docs/http-api/` and `perldoc` (R-VER-2).
- [x] Review (docs vs. code), triage, commit, check in.

## 8. Wrap-up

- [x] Walk through the whole manual checklist (spec §13 items 1–8, plus baseline §12 items 2–8) on the dev server via Playwright, at phone and desktop sizes.
- [x] Sync docs if anything drifted: the spec (mark *(proposal)* items that were changed during implementation), "Maybe later" in `context.md` with deferred findings, and the README install notes (no new packages expected).
- [x] Version: stays `0.0.1` on this branch (D-44: this branch introduces versioning; the bump rule applies from the next branch on). Confirmed by the owner (2026-11-29).
- [o] Final reviewer pass over the whole branch diff against `main` (`git diff main...`), if the owner wants one. *Not for now (owner, 2026-11-29).*
- [x] Report to the owner: the branch is ready to merge to `main`, plus the remaining manual checks (sound, the real VM deployment incl. the DB migration on the live `buzzbingo.sqlite`, and a backup before upgrading).
