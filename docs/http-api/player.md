# Player API — `<prefix>/api.cgi`

Conventions (request format, errors, headers, timestamps) are in [`README.md`](README.md). Actions:

| Action                  | Method | Purpose                                 |
|-------------------------|--------|-----------------------------------------|
| [`session`](#session)   | GET    | Session info for the start page          |
| [`login`](#login)       | POST   | Join a session or restore one's board    |
| [`cell`](#cell)         | POST   | Mark or unmark a cell                    |
| [`newboard`](#newboard) | POST   | Replace one's board with a fresh one     |
| [`poll`](#poll)         | GET    | Events, player list and one's own board  |

**Boards** are sent as `cells`, an array of N×N cells in row-major order (row 0 left to right, then row 1, …):

```json
{"text": "synergy", "free": false, "called": true}
{"text": null,      "free": true,  "called": true}
```

FREE cells have no text and are always called. A board is a **BINGO** when all cells of at least one row, column or diagonal are called.

## session

`GET api.cgi?action=session&s=<id>`

Basic session info, so the start page can show the title before anyone logs in.

| Parameter | Type   | Notes      |
|-----------|--------|------------|
| `s`       | string | Session id |

Response:

| Field     | Type    | Meaning                                        |
|-----------|---------|------------------------------------------------|
| `title`   | string  | Session title                                  |
| `size`    | integer | Board size N (3, 4 or 5)                       |
| `sound`   | boolean | Whether BINGOs play a sound (admin option)      |
| `poll_ms` | integer | How often clients should poll, in milliseconds |
| `version` | string  | App version, same as the `X-BuzzBingo-Version` header |

Errors: 404 `No such session. Ask your admin for a fresh link.` for an unknown or malformed id.

```sh
curl 'https://bingo.example.org/buzzbingo/api.cgi?action=session&s=uxpuqqu8czif'
```
```json
{"poll_ms":2000,"size":3,"sound":true,"title":"Weekly Sync","version":"0.0.1"}
```

## login

`POST api.cgi?action=login`, body `{"s": <id>, "name": <name>}`

Joins the session, or restores the board if the name is already known.

| Parameter | Type   | Notes                                       |
|-----------|--------|---------------------------------------------|
| `s`       | string | Session id                                  |
| `name`    | string | 1–40 characters after normalization          |

- **New name:** a random board is generated and stored, and a `join` event is emitted. With fewer TARGETs than cells, FREE cells fill the gaps. If the session has "center FREE" set, the center cell is always FREE.
- **Known name** (case-insensitive): the stored board and its marks are returned. No event is emitted.

A board that starts out complete (e.g. all FREE) does not emit a BINGO event.

Response:

| Field   | Type   | Meaning                                                    |
|---------|--------|------------------------------------------------------------|
| `name`  | string | Display name (the spelling from the first login)           |
| `board` | object | `{"size": N, "cells": [...]}`                              |
| `now`   | number | Poll cursor: pass it as `since` to the first `poll`. Earlier events are not replayed. |

Errors:
- 400 for an empty name (`Please enter a name. Even bees have names.`) or a name that is too long;
- 404 for an unknown session.

```sh
curl -H 'Content-Type: application/json' -d '{"s":"uxpuqqu8czif","name":"Alice"}' \
     'https://bingo.example.org/buzzbingo/api.cgi?action=login'
```
```json
{"board":{"cells":[{"called":true,"free":true,"text":null},{"called":true,"free":true,"text":null},
 {"called":false,"free":false,"text":"circle back"},{"called":false,"free":false,"text":"synergy"},
 {"called":false,"free":false,"text":"leverage"},{"called":true,"free":true,"text":null},
 {"called":true,"free":true,"text":null},{"called":false,"free":false,"text":"align"},
 {"called":true,"free":true,"text":null}],"size":3},"name":"Alice","now":1795957971.763}
```

## cell

`POST api.cgi?action=cell`, body `{"s": <id>, "name": <name>, "index": <i>, "called": <bool>}`

Sets one cell's CALLED state. This is idempotent: setting the current state again changes nothing and emits nothing.

| Parameter | Type    | Notes                                    |
|-----------|---------|------------------------------------------|
| `s`       | string  | Session id                               |
| `name`    | string  | Player name (case-insensitive)           |
| `index`   | integer | Cell index, `0 … N²−1` (at most 9 digits), not a FREE cell |
| `called`  | boolean | The new state                            |

Events:
- **Marking** a cell creates a `call` event. Other players see it only after the debounce delay (5 s by default).
- **Unmarking** the cell within that delay cancels the `call`, so nobody ever sees it. Unmarking emits no event of its own.
- If the change **increases** the number of complete lines, a `bingo` event is emitted immediately. It is never retracted.

Response:

| Field         | Type    | Meaning                                  |
|---------------|---------|------------------------------------------|
| `cells`       | array   | The player's board after the update      |
| `bingo_lines` | integer | Number of complete lines after the update |

Errors:
- 400 for `No such cell` (index out of range), `FREE cells are always called. Bzzz.`, or a bad `index`/`called`/`name`;
- 404 for an unknown session, or `Unknown player in this session. Please log in again.`.

```sh
curl -H 'Content-Type: application/json' -d '{"s":"uxpuqqu8czif","name":"Bob","index":4,"called":true}' \
     'https://bingo.example.org/buzzbingo/api.cgi?action=cell'
```
```json
{"bingo_lines":3,"cells":[{"called":true,"free":true,"text":null}, "…", {"called":false,"free":false,"text":"synergy"}]}
```

## newboard

`POST api.cgi?action=newboard`, body `{"s": <id>, "name": <name>}`

Replaces the player's board with a fresh random one, generated as at login. The player keeps their name, and all marks are reset: only FREE cells are called.

- No events are emitted: no `join`, and no `bingo` even if the new board starts with a complete line.
- `call` events still pending from the old board are **not** cancelled.
- There is no rate limit.

| Parameter | Type   | Notes                          |
|-----------|--------|--------------------------------|
| `s`       | string | Session id                     |
| `name`    | string | Player name (case-insensitive) |

Response:

| Field         | Type    | Meaning                                 |
|---------------|---------|-----------------------------------------|
| `board`       | object  | `{"size": N, "cells": [...]}`           |
| `bingo_lines` | integer | Number of complete lines on the new board |

Errors: 400 for a bad name; 404 for an unknown session or player.

```sh
curl -H 'Content-Type: application/json' -d '{"s":"uxpuqqu8czif","name":"Alice"}' \
     'https://bingo.example.org/buzzbingo/api.cgi?action=newboard'
```
```json
{"bingo_lines":1,"board":{"cells":[{"called":false,"free":false,"text":"synergy"}, "…"],"size":3}}
```

## poll

`GET api.cgi?action=poll&s=<id>&name=<name>&since=<cursor>`

Returns what happened since the last poll. Clients call it every `poll_ms` milliseconds.

| Parameter | Type   | Notes                                                  |
|-----------|--------|--------------------------------------------------------|
| `s`       | string | Session id                                             |
| `name`    | string | Player name (case-insensitive)                         |
| `since`   | number | The `now` from the previous `poll`, or from `login` (non-negative; ≤ 15 integer digits, ≤ 6 decimals) |

Response:

| Field     | Type   | Meaning                                                                                  |
|-----------|--------|------------------------------------------------------------------------------------------|
| `events`  | array  | Events that became visible after `since`, oldest first (see below)                        |
| `players` | array  | All players of the session, in join order: `{"name": …, "bingo": <has a complete line now>}` |
| `cells`   | array  | The requesting player's own board, so several tabs of one player stay in sync             |
| `now`     | number | The cursor for the next poll                                                              |

Each event is `{"id": …, "type": …, "user": …, "text": …, "t": …}`:

| `type`  | `user`     | `text`              | Visible            |
|---------|------------|---------------------|--------------------|
| `join`  | new player | `null`              | immediately        |
| `call`  | caller     | the called TARGET   | after the debounce delay, unless cancelled |
| `bingo` | scorer     | `null`              | immediately        |

`t` is the time the event became visible. The player's **own** events are included too, and clients filter them out.

Errors: 400 for a bad name or `since`; 404 for an unknown session or player. Clients treat a 404 as "the session is gone" or "please log in again".

```sh
curl 'https://bingo.example.org/buzzbingo/api.cgi?action=poll&s=uxpuqqu8czif&name=Alice&since=1795957976.763'
```
```json
{"cells":[{"called":false,"free":false,"text":"synergy"}, "…"],
 "events":[{"id":35,"t":1795957976.931,"text":null,"type":"bingo","user":"Bob"},
           {"id":34,"t":1795957981.931,"text":"circle back","type":"call","user":"Bob"}],
 "now":1795957982.151,
 "players":[{"bingo":true,"name":"Alice"},{"bingo":true,"name":"Bob"}]}
```
