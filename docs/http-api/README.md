# BuzzBingo HTTP API

BuzzBingo has two small JSON APIs:

- [`player.md`](player.md): the **player API**, `<prefix>/api.cgi`. It is public: possession of a session link is the only access check.
- [`admin.md`](admin.md): the **admin API**, `<prefix>/admin/api.cgi`. It sits behind Apache Basic Auth (`.htpasswd`), and the app itself has no auth code.

`<prefix>` is the URL prefix, `/buzzbingo` by default. The examples below use `https://bingo.example.org/buzzbingo`; the local dev server (`plackup bin/dev.psgi`) serves the same paths under `http://127.0.0.1:5000`.

This reference describes the API as of version 0.0.1. The short version is spec §8 (`tasks/initial-build/spec.md`, updated by `tasks/001-bells-whistles/spec.md`).

## Requests

- Every request names its action in the query string: `api.cgi?action=<action>`.
- **GET** actions take their parameters from the query string. They must be UTF-8 encoded.
- **POST** actions take a **JSON object** as the request body (`Content-Type: application/json`). Query-string parameters are also read, but the body wins. The body may be at most **64 KiB**.
- Booleans are JSON `true`/`false`, or `0`/`1`.
- All text input is normalized on the server:
  - whitespace is trimmed and collapsed;
  - control characters become spaces;
  - zero-width, BOM and bidi-control characters are removed.

  Text parameters (`name`, `title`, `targets`) must be strings: an array, object or boolean there gives a 400. A non-string session id (`s`, `id`) just counts as unknown and gives a 404.

## Responses

- The body is always JSON, with `Content-Type: application/json; charset=utf-8` and `Cache-Control: no-store`.
- Every response, errors included, carries the app version in the header `X-BuzzBingo-Version` (e.g. `0.0.1`). It is informational only: there is no version negotiation.
- Errors are `{"error": "<message>"}`. The message is meant to be shown to people, and some are deliberately silly.

| Status | When                                                                                                                                       |
|--------|--------------------------------------------------------------------------------------------------------------------------------------------|
| 400    | Unknown or missing `action`; invalid UTF-8 in the query; malformed JSON or a non-object body; a missing or invalid parameter; a limit exceeded |
| 403    | Admin POST without the CSRF header (see [`admin.md`](admin.md))                                                                              |
| 404    | Unknown session, unknown player, unknown session id                                                                                          |
| 405    | Wrong HTTP method for the action, e.g. `Action 'login' needs POST`                                                                           |
| 413    | Request body larger than 64 KiB                                                                                                              |
| 500    | Internal error. The body is always `{"error": "Internal error. The bees are confused."}`; the details only go to the server log.            |

## Timestamps and the poll cursor

- Timestamps are server time in epoch seconds, as JSON numbers rounded to milliseconds (e.g. `1795957982.151`). All of them come from the server clock.
- The player API's `login` and `poll` return `now`, the **poll cursor**: the server time minus 1 ms. A client passes it back as `since` in its next `poll` and gets exactly the events that became visible in between, each event exactly once.
- CALL events become visible only after a debounce delay (5 s by default). That's why the cursor is a timestamp and not an event id: an event with a lower id can become visible later.

## Sessions and players

- A **session** is identified by a 12-character token from `[a-z0-9]`, the `s` parameter. Sessions never expire; the admin deletes them.
- A **player** is identified only by their name within a session.
  - Names match case-insensitively, with Unicode case folding ("STRASSE" = "Straße").
  - The display name is the spelling used at the first login.
  - There are no passwords.
