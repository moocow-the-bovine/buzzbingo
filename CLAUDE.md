# BuzzBingo — working contract

Applies to every agent in this repo: the main session ("coordinator") and any subagent (e.g. `reviewer`).

## Sources of truth

- `spec.md`: *what* to build (requirement IDs `R-…`).
- `context.md`: *why* (decision log `D-…`, "Maybe later", open questions).
- `plan.md`: *how/in which order* (checkbox steps, grouped by `## N.` sections).
- Read all three before doing any work. If they contradict each other, or the code contradicts them, report it rather than guessing.

## Roles

- **Coordinator** (main session):
  - the only agent that talks to the owner;
  - implements code and tests;
  - invokes the reviewer;
  - triages findings: its decision wins;
  - writes `context.md`;
  - ticks plan checkboxes;
  - commits.
- **Reviewer** (`.claude/agents/reviewer.md`):
  - reviews the uncommitted diff, read-only;
  - never edits files, commits, or talks to the owner;
  - proposes new `context.md` entries in its report instead of writing them.

## Procedure (per `## N.` section of `plan.md`)

1. The coordinator implements the section's steps, keeping `prove -l t` green.
2. The coordinator invokes the reviewer on the uncommitted changes.
3. The coordinator triages each finding:
   - **fix**: change the code;
   - **decline**: give a one-line reason;
   - **defer**: add it to "Maybe later" in `context.md`.
4. If the fixes were non-trivial, review again. At most **3 review rounds** per section.
5. The coordinator commits on branch `initial-build`. One or more small commits per section are fine. The commit message lists declined and deferred findings, one line each.
6. **Milestone check-in:** after each `## N.` section, the coordinator reports to the owner and waits for an OK before starting the next section.

## Rules for code

- Perl must run on **Perl 5.32** (Debian 11):
  - start every file with `use strict; use warnings; use utf8;`;
  - no `use v5.36`, no `builtin::`;
  - signatures only with `use feature 'signatures'; no warnings 'experimental::signatures';`.
- Use Debian-packaged modules where possible. Anything else goes into `cpanfile` (D-15).
- Call `BuzzBingo::Util::now()` fully qualified everywhere, so tests can override it (D-24).
- Server SQL uses only prepared statements. Front-end user text goes through `textContent`, never `innerHTML` (R-NF-2).
- Front-end: vanilla ES2020, relative URLs only, no build step, no CDNs (R-STACK-2/5, R-DEPLOY-1).
- Tests: `prove -l t` must pass before any commit. Tests never `sleep`; they fake the clock instead.

## Housekeeping

- `context.md` is append-only: new decisions get the next `D-NN` id and a date, and superseded entries are struck through rather than deleted. Note where an entry came from when it wasn't the owner, e.g. "(via reviewer)".
- Answered `> quote block` questions in any doc get folded into the docs, and the quotes are then removed.
- Commit messages end with the attribution trailer given by the harness.
- Don't touch `main`; the owner merges `initial-build` → `main` manually (D-23).
