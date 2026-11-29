# BuzzBingo — 001-bells-whistles: Specification

Delta specification for branch `001-bells-whistles`. The baseline is [`../initial-build/spec.md`](../initial-build/spec.md) (§ numbers below refer to it), which stays valid except where this document says otherwise (§11). Rationale lives in [`context.md`](context.md) (D-44 … D-49) and [`../initial-build/context.md`](../initial-build/context.md) (D-01 … D-43).

Requirement IDs are new and don't reuse baseline IDs. Items marked *(proposal)* were filled in by the coordinator where the owner's answers left details open; they are binding unless the owner objects.

---

## 1. Overview

| Item | What                                        | Requirements |
|------|---------------------------------------------|--------------|
| T-1  | App version, shown in the UI                | R-VER-*      |
| T-2  | POD docs for `lib/**.pm`                    | R-POD-*      |
| T-3  | HTTP API docs in `docs/http-api/`           | R-APIDOC-*   |
| T-4  | ISO timestamps on the admin page            | R-ADMTS-*    |
| W-1  | No marker flicker on re-render              | R-RENDER-*   |
| F-1  | Player "New board" button                   | R-NEWB-*     |
| F-2  | Session presets (JSON files) + export       | R-PRESET-*   |
| F-3  | Highlight the called TARGET on other boards | R-HILITE-*   |
| F-4  | Board sizes 3×3, 4×4, 5×5                   | R-SIZE-*     |
| F-5  | Admin option "center cell always FREE"      | R-CFREE-*    |

---

## 2. Versioning (T-1, D-44)

- **R-VER-1** A new module `lib/BuzzBingo.pm` (`package BuzzBingo;`) holds the app version as `our $VERSION = '0.0.1';` (three-part dotted string). It contains no other logic apart from POD (R-POD-1) and is the single source of the version.
- **R-VER-2** This branch ships version `0.0.1`. Every later feature branch bumps `$VERSION` before it is merged to `main`; the README says so (in a short "Versioning" section).
- **R-VER-3** Every player and admin API response, errors included, carries the header `X-BuzzBingo-Version: <version>`, set in `BuzzBingo::Web`. *(proposal: accepted)*
- **R-VER-4** The version is also in the JSON: the player `session` response gets a `version` field, and so does the new admin `info` action (§8.2). There is no version checking or negotiation in the API.
- **R-VER-5** Player and admin pages show a small, unobtrusive footer "BuzzBingo v0.0.1" (from `session` resp. `info`). It doesn't push the board off a phone screen. *(proposal: accepted)*
- **R-VER-6** A test checks that `$BuzzBingo::VERSION` matches `/\A\d+\.\d+\.\d+\z/` and that the header and JSON fields carry it.

## 3. POD docs (T-2)

- **R-POD-1** Every module under `lib/` (including `lib/BuzzBingo.pm`) has POD with at least `NAME`, `DESCRIPTION` and, where it has public functions, a `FUNCTIONS` (or `METHODS`) section documenting each public sub (name not starting with `_`): arguments, return value, and the `BuzzBingo::Error`s it may throw. A `SYNOPSIS` is optional. `lib/BuzzBingo.pm` additionally gives an overview of the modules (one line each) and points to `README.md`, the task specs and `docs/http-api/`.
- **R-POD-2** POD goes at the end of each file after `__END__`, except for short notes that belong next to the code. Existing comments stay where they explain *why*.
- **R-POD-3** A test `t/05-pod.t` checks every `lib/**.pm` with core `Pod::Checker` (no errors, no warnings) and checks that each public sub is mentioned in an `=head2` or `=item` line. No new dependencies (`Test::Pod`/`Pod::Coverage` aren't installed and aren't needed). *(proposal: accepted)*

## 4. HTTP API docs (T-3)

- **R-APIDOC-1** Markdown docs in `docs/http-api/`:
  - `README.md`: conventions shared by both APIs (the `action` parameter, JSON bodies and size limit, `Content-Type`, `Cache-Control`, the version header, error format and status codes, timestamps and the poll cursor (D-30, D-35), the admin CSRF header (R-API-1));
  - `player.md`: `session`, `login`, `cell`, `newboard`, `poll`;
  - `admin.md`: `info`, `create`, `list`, `delete`, `presets`, `preset`.
- **R-APIDOC-2** Each action has: method, parameters (with types, defaults and limits), response fields, possible errors, and one `curl` example with a sample response. Player event types (`join`, `call`, `bingo`) and the preset file format (§7.1) are documented too.
- **R-APIDOC-3** The docs describe the API as it is at the end of this branch. Spec §8 below stays the short version; when they disagree, that's a bug to fix in the docs or the code.
- **R-APIDOC-4** A test checks that every action in the `%ROUTES` tables of `BuzzBingo::App` and `BuzzBingo::Admin` has a heading (`## <action>`) in the matching docs file, so new actions don't go undocumented. *(proposal: accepted)*

## 5. Admin page timestamps (T-4)

- **R-ADMTS-1** The session list's "Created" column shows `YYYY-MM-DD HH:MM:SS+ZZZZ`: 24-hour clock, zero-padded, numeric UTC offset without a colon (e.g. `2026-11-29 14:05:09+0100`, `…-0330`). It uses the browser's local time zone. *(proposal: browser time, not server time: accepted)*
- **R-ADMTS-2** Formatting is done by a small helper in `admin.js` (from `Date` getters and `getTimezoneOffset()`), not `toLocaleString()`, so the result doesn't depend on the browser locale. The API keeps returning epoch seconds.

## 6. Player page

### 6.1 Re-rendering without flicker (W-1)

- **R-RENDER-1** Re-rendering the board must not restart the CALLED marker's "dab" animation on cells that were already called. The animation plays only when a cell changes from not called to called on this page: by an own click, or by a board change picked up from a poll (another tab of the same player).
- **R-RENDER-2** Approach: the board keeps its cell elements and updates their classes, text and attributes in place. It rebuilds them only when the board itself is replaced (login, "Switch player", new board, a different board from a poll). A full rebuild doesn't animate any marker. Keyboard focus keeps working as before (D-41).
- **R-RENDER-3** No other visible flicker on click, poll or toast: unchanged cells keep their font size (`fitText` only touches cells whose text changed, and runs on resize).

### 6.2 New board (F-1, D-45)

- **R-NEWB-1** The header gets a **"New board"** control next to "Not you? Switch player", styled like that link. *(proposal: link style, label "New board": accepted)*
- **R-NEWB-2** Clicking it asks for confirmation with a dialog (`confirm()`), e.g. "Swap your board for a fresh one? All your marks will be lost. Bzzz." Cancel does nothing.
- **R-NEWB-3** On confirmation the client sends `newboard` (§8.1). The server generates a new board for the player per R-BOARD-1/2 and R-CFREE-2, resets the CALLED state (only FREE cells called), and stores it in place of the old one. The player keeps their name.
- **R-NEWB-4** No events: no JOIN, no BINGO (even if the new board starts with a complete LINE, as in D-07). Pending debounced CALLs from the old board are **not** cancelled and may still reach the other players. There is no rate limit.
- **R-NEWB-5** Client: the request goes through the same serialized queue as cell requests, so earlier clicks are sent first. While it's pending the control is disabled. On success the board is replaced (R-RENDER-2), the line count is reset from the new board without a celebration, and pending CALL highlights (R-HILITE) are cleared. On failure a toast is shown; a 404 is handled like a 404 from `cell` (D-41).
- **R-NEWB-6** Other tabs of the same player pick up the new board on their next poll. The poll's board sync must therefore compare cell texts and FREE flags too, not only `called`. Known limitation, accepted: a click sent from a tab that hasn't seen the new board yet applies to the same index on the new board.

### 6.3 CALL highlight (F-3, D-46)

- **R-HILITE-1** When a player receives another player's CALL event (R-NOTIF-4, after the debounce), and their own board has a non-FREE cell whose text equals the event's TARGET text, that cell is highlighted for ~4 s (`CALL_HILITE_MS = 4000`). This applies whether or not the cell is already called. The existing toast is still shown. Players whose board lacks the TARGET only see the toast.
- **R-HILITE-2** Look: the cell is "raised" (a slight scale-up and a drop shadow) with a pulsing honey-coloured outline or glow, in the bee theme (R-NF-6). It uses only `transform`, `outline`, `box-shadow` and similar, so the grid layout doesn't move and the cell's text stays readable. With `prefers-reduced-motion` it gets a static outline and tint instead.
- **R-HILITE-3** Several CALLs in quick succession stack: each matching cell runs its own highlight independently, at the same time as the others. A repeat CALL of the same TARGET while its cell is highlighted restarts that cell's highlight.
- **R-HILITE-4** Highlights survive in-place re-renders (R-RENDER-2) and are dropped when the board is replaced. Own CALL events are still skipped (R-NOTIF-2), so they never highlight anything.

## 7. Admin page

### 7.1 Presets (F-2, D-48, D-49)

- **R-PRESET-1** Presets are JSON files in a preset directory: config key `preset_dir`, env `BUZZBINGO_PRESET_DIR`, default `presets/` in the app root (outside `www/`, so not web-served). Every regular file matching `*.json` whose name doesn't start with `.` is a preset, and its basename without `.json` is the preset's **name**. Subdirectories are ignored. A missing directory means no presets.
- **R-PRESET-2** File format: a UTF-8 JSON object (a leading BOM is tolerated), at most 64 KiB:

  ```json
  {
    "title": "Weekly sync",
    "size": 3,
    "targets": ["synergy", "leverage", "circle back"],
    "sound": true,
    "center_free": false
  }
  ```

  All keys are optional. A missing key takes the create form's default: config `default_title`, config `size`, no TARGETs, `false`, `false`. Unknown keys are ignored. `targets` is an array of strings. `sound` and `center_free` are JSON booleans (or 0/1).
- **R-PRESET-3** Presets are validated by the same rules as `create`: title per `normalize_title`, TARGETs per R-ADM-3 (the array is joined with newlines and normalized), size in `board_sizes` (R-SIZE-1), and `center_free` only with an odd size (R-CFREE-1). The `presets` action returns the normalized values. A file that is unreadable, not valid JSON, or fails validation is skipped with a warning on STDERR (file name + reason); the other presets still load. *(proposal: accepted)*
- **R-PRESET-4** The admin page has a **Preset** dropdown at the top of the "New session" form: a placeholder option ("— pick a preset —") plus one option per preset, sorted by name (case-insensitive). Picking one overwrites all form fields (title, size, TARGETs one per line, sound, center FREE). The form stays editable, and nothing is created until "Create session". If there are no presets, the dropdown is replaced by a hint ("No presets yet: drop JSON files into `presets/`"). If loading presets fails, an error is shown next to it and the form still works.
- **R-PRESET-5** Presets are read-only in the UI: no saving, editing or deleting presets through the app. There is no preset storage in the DB.
- **R-PRESET-6** **Export:** each row of the session list gets a **"Preset"** button (next to "Delete"). It toggles an extra row under the session showing:
  - the session's options as preset JSON (R-PRESET-2, all five keys, in that order, pretty-printed with two-space indentation, non-ASCII characters left as is) in a read-only `<textarea>`;
  - a **"Copy"** button (Clipboard API, with the same fallback as the session-URL copy, R-ADM-4);
  - a hint with a suggested file name `presets/<slug>.json`, where the slug is the title lowercased with each run of non-alphanumeric characters replaced by `-` and leading/trailing `-` removed (`preset` if empty). *(proposal: accepted)*

  The JSON comes from the `preset` admin action (§8.2). A file saved from it loads as a preset that recreates the same options.
- **R-PRESET-7** The repo ships one example preset, `presets/example.json`, with a generic, silly buzzword list. *(proposal: accepted)*

### 7.2 Board sizes and center FREE in the form (F-4, F-5, D-47)

- **R-SIZE-1** Config `board_sizes` defaults to `3,4,5`, and the default size (config `size`) stays 3. Values outside `board_sizes` are still rejected by `create` with a 400 (D-36).
- **R-SIZE-2** The size select is filled from the new admin `info` action (§8.2): one option per allowed size (`3×3`, `4×4`, `5×5`), with the default selected. The static HTML option stays as a fallback while `info` loads.
- **R-CFREE-1** The form gets a checkbox **"Center cell always FREE 🐝"** (default off), shown only when the selected size is odd. Switching to an even size hides it, and it is then sent as `false`. The server rejects `center_free: true` with an even size with a 400 ("Center FREE needs an odd board size. Bzzz.").
- **R-SIZE-3** The session list gets a "Size" column (`3×3`, …), with "🐝" next to it for center-FREE sessions. *(proposal: accepted)*

## 8. HTTP API changes

Baseline conventions of §8 apply; full reference in `docs/http-api/` (R-APIDOC).

### 8.1 Player API — `www/api.cgi`

| Action     | Method | Params      | Response                                                    |
|------------|--------|-------------|-------------------------------------------------------------|
| `session`  | GET    | `s`         | `{title, size, sound, poll_ms, version}` *(adds `version`)* |
| `newboard` | POST   | `{s, name}` | `{board: {size, cells}, bingo_lines}` *(new)*               |

- `newboard`: 404 for an unknown session or player, 400 for a bad name, as for `cell`. `bingo_lines` is the number of complete LINES of the new board. Runs in a `BEGIN IMMEDIATE` transaction (R-DB-2).
- `login`, `cell`, `poll` are unchanged.

### 8.2 Admin API — `www/admin/api.cgi`

| Action    | Method | Params                                                 | Response                                                                           |
|-----------|--------|--------------------------------------------------------|------------------------------------------------------------------------------------|
| `info`    | GET    | —                                                      | `{version, board_sizes: [3,4,5], size: 3}` *(new)*                                 |
| `create`  | POST   | `{title?, size?, targets, sound?, center_free?: bool}` | `{id, url}` *(adds `center_free`, default false)*                                  |
| `list`    | GET    | —                                                      | items add `center_free`                                                            |
| `presets` | GET    | —                                                      | `[{name, title, size, targets: [..], sound, center_free}]`, sorted by name *(new)* |
| `preset`  | GET    | `id`                                                   | `{title, size, targets: [..], sound, center_free}`, or 404 *(new)*                 |

## 9. Board generation and data model

- **R-CFREE-2** Board generation (R-BOARD-1/2, `BuzzBingo::Board::generate`) gets a `center_free` option. If it is set (and N is odd), the center cell (index (N²−1)/2) is FREE, and the other C−1 cells are filled per R-BOARD-1 with C−1 in place of C (random subset, or all TARGETs padded with FREE), shuffled over the non-center positions. Otherwise generation is unchanged. The option applies to `login` (new players) and `newboard`.
- **R-DB-3** `sessions` gets a column `center_free INTEGER NOT NULL DEFAULT 0`. The schema version (`PRAGMA user_version`) goes from 1 to 2.
- **R-DB-4** Migration runs automatically on the first request (as the bootstrap does now), in one `BEGIN IMMEDIATE` transaction: a fresh DB is created at version 2 directly, a version-1 DB gets `ALTER TABLE sessions ADD COLUMN center_free …`. Existing sessions get `center_free = 0` and keep working. Tests cover upgrading a version-1 DB.

## 10. Repository layout additions

```
lib/BuzzBingo.pm      # $VERSION + overview POD (R-VER-1, R-POD-1)
lib/BuzzBingo/Options.pm  # session option validation shared by create and presets (D-53)
lib/BuzzBingo/Preset.pm   # preset loading/validation + session → preset (R-PRESET-*) (proposal: accepted)
presets/example.json  # shipped example preset (R-PRESET-7)
docs/http-api/        # README.md, player.md, admin.md (R-APIDOC-1)
t/05-pod.t            # POD checks (R-POD-3)
t/06-apidocs.t        # API docs cover every action (R-APIDOC-4)
t/55-preset.t         # presets (R-PRESET-*)
```

Spec §2.2 of the baseline is not edited; this list extends it. The README gets short sections on versioning (R-VER-2) and presets (R-PRESET-1/2/6).

## 11. Changes to the baseline spec

- **R-BOARD-3** ("boards never change afterwards"): boards now change on `newboard` (R-NEWB-3).
- **R-ADM-2** (board size select with the single option 3×3): replaced by R-SIZE-1/2. The form also gets the preset dropdown (R-PRESET-4) and the center-FREE checkbox (R-CFREE-1).
- **R-ADM-5** (session list columns): adds "Size" (R-SIZE-3) and a "Preset" button (R-PRESET-6). The "Created" format is R-ADMTS-1.
- **R-PLAY-5** (header contents): adds "New board" (R-NEWB-1) and a footer with the version (R-VER-5).
- **R-NOTIF-4** (CALL): adds the cell highlight on the receivers' boards (R-HILITE).
- **§9 / R-DB-1**: schema version 2 (R-DB-3/4).
- **§11 out of scope**: "Board sizes other than 3×3" is now in scope.

## 12. Out of scope

- Version checking/negotiation between client and server; showing a changelog.
- Saving, editing or deleting presets through the UI; presets in the DB; a "Reuse session" button (D-49).
- A separate CALL banner (D-46).
- Center FREE on even board sizes; other fixed-FREE patterns.
- Cancelling pending CALLs on "New board"; rate-limiting it (D-45); guarding against stale tabs clicking on a replaced board (R-NEWB-6).
- Board sizes other than 3, 4, 5 in the default config (still possible via `BUZZBINGO_BOARD_SIZES`, but not tested in the UI).
- The remaining items of the baseline "Maybe later" list.

## 13. Acceptance checklist

Automated: `prove -l t` passes, adding:

- the version: format, `X-BuzzBingo-Version` header on success and error responses, `version` in `session` and `info` (R-VER-3/4/6);
- POD checks (R-POD-3) and the API-docs coverage check (R-APIDOC-4);
- `newboard`: new board stored, marks reset, name kept, no JOIN or BINGO event even with a complete line, pending CALLs not cancelled, 404s (R-NEWB-3/4);
- board generation with `center_free` for N = 3 and 5, with fewer and more TARGETs than cells; generation and line detection for N = 4 and 5 (R-CFREE-2, R-SIZE-1);
- `create` with sizes 3/4/5, rejection of other sizes and of `center_free` with an even size; `list` and `info` fields (R-SIZE-1, R-CFREE-1);
- presets: valid files, missing keys → defaults, unknown keys ignored, BOM, invalid files skipped with a warning, missing directory, sort order, and the `preset` export round-tripping through the loader (R-PRESET-1/2/3/6);
- schema migration from a version-1 DB (R-DB-4).

Manual (browser; preliminary checks via Playwright MCP, D-39), in addition to baseline §12 items 2–8:

1. Footer shows "BuzzBingo v0.0.1" on the player and admin pages.
2. Admin list shows "Created" as `YYYY-MM-DD HH:MM:SS+ZZZZ`.
3. Marking a cell animates only that cell's marker; already called markers don't flicker, also on poll updates.
4. "New board" asks for confirmation; after OK, Alice has a fresh board with only FREE cells called and no BINGO celebration; her second tab shows the new board within a poll or two. Cancel changes nothing.
5. Bob calls "synergy": after ~5 s Alice, who has "synergy", sees the toast and her "synergy" cell highlighted for ~4 s; Carol, who doesn't, only sees the toast. Two quick CALLs highlight two cells at once. The board stays readable.
6. Admin creates 4×4 and 5×5 sessions; both boards are usable at phone (≈390×844) and desktop sizes, with long TARGETs shrunk to fit.
7. "Center cell always FREE" appears only for 3×3 and 5×5; a 5×5 session with it has 🐝 in the middle of every board.
8. Preset dropdown lists `example`; picking it fills the form. "Preset" on an existing session shows its JSON, and "Copy" works; that JSON saved as `presets/<slug>.json` shows up in the dropdown after a reload and fills the form with the same options.
