# BuzzBingo — 001-bells-whistles: Context & Decisions

Task decision log for branch `001-bells-whistles`. Builds on the app as described in [`../initial-build/spec.md`](../initial-build/spec.md) and [`../initial-build/context.md`](../initial-build/context.md) (decisions D-01 … D-43); those stay the baseline. Append new decisions here; don't rewrite history (strike superseded entries through instead).

## Background

- The initial build is done and deployed (see `initial-build`, D-43: switched off between meetings).
- This task picks up a batch of "Maybe later" items from `tasks/initial-build/context.md`, plus some new ones: small technical chores, one UI wart, and a handful of player/admin features.

## Desiderata (2026-11-29, owner, paraphrased)

### Technical

- **T-1 App versioning**, with the version also shown in the UI.
- **T-2 POD docs** for `lib/**.pm`.
- **T-3 HTTP API docs** in `docs/http-api/*.md`.
- **T-4 Admin timestamps:** the admin page's active-session list shows timestamps in 24-hour ISO format with a numeric timezone offset: `YYYY-MM-DD HH:MM:SS+ZZZZ`. (Currently `new Date(…).toLocaleString()` in `www/admin/admin.js`.)

### Warts

- **W-1 Marking flicker:** marking a cell redraws every marker, apparently re-running the "dab" animation (`www/style.css`) on markers that were already there. Only the newly marked cell should animate.

### New features

- **F-1 New board:** a player-accessible button to re-generate their board, next to "Not you? Switch player".
- **F-2 Session presets** (target sets), selectable from a dropdown on the admin page. Two storage options under consideration:
  - (a) **in git**: one file per preset, identified by its basename, or one JSON/YAML file holding all admin-relevant options;
  - (b) **in the DB**: a "Save" button in the admin session list (next to "Delete") stores a session's settings as a preset named `"<TIMESTAMP> <TITLE>"`.
- **F-3 CALL banners:** CALLs show not only as toasts but also as large(-ish) banners.
  - The banner shows only the TARGET, not the PLAYER who called it.
  - It must not interfere with the board UI or its readability.
  - Alternative: for every player whose board contains the called TARGET, that cell is highlighted / raised / animated for a few seconds when the CALL arrives.
- **F-4 Board sizes** 3×3, 4×4 and 5×5. (Already generic per D-13/D-36: config `board_sizes`, default `3`.)
- **F-5 Center FREE:** admin option (checkbox) to make the center cell always FREE.

### Carried over but not in this batch

Still in `initial-build` "Maybe later": own-CALL toasts, admin live view, stale-session cleanup, alternative BINGO sounds, own-BINGO in other tabs.

## Decisions

| ID | Decision | Rationale |
|----|----------|-----------|
| D-44 | **Versioning (T-1):** Perl-style `our $VERSION = '0.0.1';` in a new `lib/BuzzBingo.pm`; this branch ships `0.0.1`, the first versioned release. Every later feature branch bumps the version before it is merged to `main`. API responses may carry the version, e.g. an `X-BuzzBingo-Version` header added in `BuzzBingo::Web`, but there is no version checking or negotiation. Player and admin pages show it in a small footer. (2026-11-29) | Owner input (Q-1). One constant, no build step, and no dependency on a `.git` directory at runtime. *Header and footer are coordinator proposals, to be fixed in `spec.md`.* |
| D-45 | **New board (F-1):** a player button next to "Not you? Switch player" replaces the player's board with a fresh random one. It keeps the player's name, discards all marks and needs confirmation in a dialog. Pending debounced CALLs from the old board are *not* cancelled, so they may still reach the others. There is no rate limit. Like board creation (D-07), it emits no BINGO event, even if the new board starts with a complete line. (2026-11-29) | Owner input (Q-2). No BINGO event: consistent with D-07 and with D-10 (only click-caused increases count). |
| D-46 | **CALL highlight (F-3):** there is no CALL banner. Instead, when a CALL arrives, each player whose board contains that TARGET gets the matching cell highlighted or animated for a few seconds; other players see only the existing toast. Several CALLs in quick succession stack: each affected cell animates on its own and at the same time, and a repeat CALL of the same TARGET restarts its cell's animation. The highlight must not hurt readability and must honour `prefers-reduced-motion`. (2026-11-29) | Owner input (Q-4): fewer layout changes than a banner. Stacking is natural with per-cell animation. |
| D-47 | **Board sizes (F-4) and center FREE (F-5):** sizes 3×3, 4×4 and 5×5 are offered (config `board_sizes` default `3` → `3,4,5`), and the default size stays 3. The admin "center cell always FREE" checkbox is shown only for odd sizes. The server rejects it for even sizes with a 400. The setting is stored per session, which needs a new `sessions` column and a DB schema migration (`SCHEMA_VERSION` 1 → 2). (2026-11-29) | Owner input (Q-5). *The 400 for even sizes and the new `board_sizes` default are coordinator proposals.* |
| D-48 | **Presets (F-2) carry all admin options of a session:** title, size, TARGETs, sound, center FREE. ~~The storage mechanism is still open (Q-3).~~ Mechanism: D-49. (2026-11-29) | Owner input (Q-3). |
| D-49 | **Preset mechanics (F-2): JSON files in git.** One file per preset, `presets/<name>.json`, holds `{"title": …, "size": …, "targets": [ … ], "sound": …, "center_free": …}`. The admin page gets a preset dropdown labelled with file basenames. Picking one only fills the create form, which stays editable before "Create session". The directory is configurable via `BUZZBINGO_PRESET_DIR` (default `presets/` in the checkout), so local, untracked presets are possible. Presets are read-only in the UI. **Export:** each row of the session list gets a "Preset" button. It shows that session's options as preset JSON (pretty-printed, same format as the files) in a read-only text field with a "Copy" button, so the admin can save it locally and maybe add it to git. There is no DB preset storage and no "Reuse" button. (2026-11-29) | Owner input; option A of the 2026-11-29 comparison. It gives named, versioned presets with the least code and no new dependency (JSON::PP is already used, while YAML would add a package). Rejected: one combined file (YAML/JSON: one syntax error breaks all presets), DB presets via a "Save" button (most code, not versioned, tied to `data/`), and a "Reuse" button (the template disappears with its session). The "Preset" export covers "save this session" without any server-side writes. *Coordinator proposals, to be fixed in `spec.md`:* the export JSON comes from a new admin action (session id → preset object, using the same code that validates preset files). A malformed preset file is skipped with a warning on STDERR, and the other presets still load. Missing keys take the create-form defaults. The repo ships one example preset. |
| D-50 | **Schema migrations** live in `%MIGRATIONS` in `BuzzBingo::DB` (target version → list of SQL statements). A fresh DB runs `@SCHEMA`, which is always the latest version, directly. An older DB runs the steps from `user_version + 1` up to `SCHEMA_VERSION`. Both happen in the one bootstrap transaction, which re-checks `user_version` under the write lock. (2026-11-29, via reviewer) | Documents the pattern for future schema changes. The re-check keeps two concurrent first requests from both migrating. |
| D-51 | **`fitText` measures whole words:** the longest word is measured unbroken (`width: min-content`, `overflow-wrap: normal`, `hyphens: manual`) against the cell's fractional content width, and the font shrinks in 0.5 px steps down to 8 px. `overflow-wrap: anywhere` is only the last resort below that. (2026-11-29, via reviewer) | On 5×5 phone boards, long single words ("bandwidth") were split mid-word, because the old overflow check never saw the overflow. Integer `scrollWidth` rounding was too coarse (words sometimes overflow by under 1 px). |
| D-52 | **"New board" control:** a `<button class="linklike">` styled like the "Switch player" link, so it can be disabled while its request is pending (R-NEWB-1/5). Cell clicks are ignored while a new-board request is queued or in flight. On success the player gets a "Fresh honeycomb! 🐝" toast. `forgetPlayer()` resets the busy state. (2026-11-29, via reviewer) | Without the click guard, an optimistic mark could land on the board that is about to be replaced. Resetting in `forgetPlayer()` keeps a request dropped by "Switch player" from leaving the control disabled. |
| D-53 | **`BuzzBingo::Options`**: session option validation (`allowed_sizes`, `normalize`) lives in its own module, not in `BuzzBingo::Admin` as plan §3 had it (`normalize_options`). This extends the spec §10 file list. (2026-11-29, via reviewer) | `Preset` needs the validation and `Admin` uses `Preset`. Keeping it in Admin made the two modules `use` each other, and `perl -c` printed "Subroutine redefined" warnings. |

New IDs continue the global sequence (next: **D-54**).

## Maybe later

_None yet._

## Open questions

_None currently._ (Q-1 … Q-5 of 2026-11-29 are folded into D-44 … D-49.)
