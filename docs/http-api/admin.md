# Admin API — `<prefix>/admin/api.cgi`

Conventions (request format, errors, headers) are in [`README.md`](README.md).

- **Authentication:** the whole `admin/` directory is behind Apache Basic Auth. The app has no auth code of its own.
- **CSRF guard:** every **POST** must carry the header `X-Requested-With: buzzbingo`, or it gets a 403 `Missing or wrong X-Requested-With header`. Browsers don't send custom headers cross-origin without a CORS preflight, which the app never allows.

| Action                | Method | Purpose                                      |
|-----------------------|--------|----------------------------------------------|
| [`info`](#info)       | GET    | Version and board-size settings              |
| [`create`](#create)   | POST   | Create a session                             |
| [`list`](#list)       | GET    | All sessions, newest first                   |
| [`delete`](#delete)   | POST   | Delete a session with its players and events |
| [`presets`](#presets) | GET    | All preset files                             |
| [`preset`](#preset)   | GET    | One session's options as a preset (export)   |

**Session options** (used by `create`, `preset` and preset files):

| Option        | Type    | Default             | Rules                                                                                       |
|---------------|---------|---------------------|---------------------------------------------------------------------------------------------|
| `title`       | string  | `BuzzBingo`         | ≤ 100 characters. Empty means the default.                                                   |
| `size`        | integer | config `size` (3)   | Must be one of config `board_sizes` (default `3,4,5`).                                       |
| `targets`     | text    | none                | One TARGET per line. Blank lines and case-insensitive duplicates are dropped. ≤ 100 characters each, ≤ 200 TARGETs. Zero TARGETs is allowed (an all-FREE board). |
| `sound`       | boolean | `false`             | Play a sound on BINGO.                                                                      |
| `center_free` | boolean | `false`             | The center cell is always FREE. Only allowed with an odd `size`.                             |

## info

`GET admin/api.cgi?action=info`

Settings the admin page needs.

| Field         | Type             | Meaning                                    |
|---------------|------------------|--------------------------------------------|
| `version`     | string           | App version                                |
| `board_sizes` | array of integer | Allowed board sizes (config `board_sizes`) |
| `size`        | integer          | Default board size (config `size`)         |

```sh
curl -u admin 'https://bingo.example.org/buzzbingo/admin/api.cgi?action=info'
```
```json
{"board_sizes":[3,4,5],"size":3,"version":"0.0.1"}
```

## create

`POST admin/api.cgi?action=create`, body: the session options above (all optional; `targets` is newline-separated text).

Creates a session. Sessions can't be changed afterwards.

Response:

| Field | Type   | Meaning                                                    |
|-------|--------|------------------------------------------------------------|
| `id`  | string | Session id (12 characters from `[a-z0-9]`)                  |
| `url` | string | Absolute session link to share, `<base>/?s=<id>`            |

`<base>` is config `base_url` if set, else derived from the request (scheme, host and prefix).

Errors: 400, for example:
- `Unsupported board size 6`;
- `Center FREE needs an odd board size. Bzzz.`;
- `Title too long (max 100 characters)`;
- `Target too long (max 100 characters): …`;
- `Too many targets (max 200)`;
- `Parameter 'sound' must be true or false`.

```sh
curl -u admin -H 'X-Requested-With: buzzbingo' -H 'Content-Type: application/json' \
     -d '{"title":"Weekly Sync","size":3,"targets":"synergy\nleverage\ncircle back\nalign","sound":true}' \
     'https://bingo.example.org/buzzbingo/admin/api.cgi?action=create'
```
```json
{"id":"uxpuqqu8czif","url":"https://bingo.example.org/buzzbingo/?s=uxpuqqu8czif"}
```

## list

`GET admin/api.cgi?action=list`

All sessions, newest first, as a bare array of:

| Field         | Type    | Meaning                         |
|---------------|---------|---------------------------------|
| `id`          | string  | Session id                      |
| `title`       | string  | Title                           |
| `size`        | integer | Board size                      |
| `sound`       | boolean | Sound on BINGO                  |
| `center_free` | boolean | Center cell always FREE         |
| `created`     | number  | Creation time (epoch seconds)   |
| `players`     | integer | Number of players               |
| `url`         | string  | Session link                    |

```sh
curl -u admin 'https://bingo.example.org/buzzbingo/admin/api.cgi?action=list'
```
```json
[{"center_free":false,"created":1795957971.536,"id":"uxpuqqu8czif","players":2,"size":3,"sound":true,
  "title":"Weekly Sync","url":"https://bingo.example.org/buzzbingo/?s=uxpuqqu8czif"}]
```

## delete

`POST admin/api.cgi?action=delete`, body `{"id": <id>}`

Deletes the session with all its players and events. Players then get "No such session".

Response: `{"ok": true}`. Errors: 404 `No such session` for an unknown id.

```sh
curl -u admin -H 'X-Requested-With: buzzbingo' -H 'Content-Type: application/json' \
     -d '{"id":"uxpuqqu8czif"}' 'https://bingo.example.org/buzzbingo/admin/api.cgi?action=delete'
```
```json
{"ok":true}
```

## presets

`GET admin/api.cgi?action=presets`

All valid preset files, sorted by name (case-insensitive), as an array of the normalized session options plus `name`, the file name without `.json`. The admin page uses them to fill in its "New session" form; picking a preset doesn't create anything.

**Preset files** are UTF-8 JSON objects in the preset directory (config `preset_dir`, default `presets/` in the checkout):
- the keys are the session options above, all optional, with `targets` as an **array of strings**;
- unknown keys are ignored, and a leading BOM is tolerated;
- files are at most 64 KiB;
- dotfiles and subdirectories are ignored.

```json
{
  "title": "Weekly Hive Sync",
  "size": 3,
  "targets": ["synergy", "leverage", "circle back"],
  "sound": true,
  "center_free": false
}
```

A file that can't be read, isn't valid JSON, or breaks the option rules is left out of the list, and a warning goes to the server log, e.g. `BuzzBingo: skipping preset …/presets/broken.json: not valid JSON`.

```sh
curl -u admin 'https://bingo.example.org/buzzbingo/admin/api.cgi?action=presets'
```
```json
[{"center_free":false,"name":"example","size":3,"sound":true,"targets":["synergy","leverage","circle back","…"],
  "title":"Weekly Hive Sync"}]
```

## preset

`GET admin/api.cgi?action=preset&id=<id>`

Returns an existing session's options in the preset file format. Saved as `presets/<name>.json`, the result loads as a preset that recreates the same options. The app never writes preset files itself.

Response: `{"title": …, "size": …, "targets": [...], "sound": …, "center_free": …}`. Errors: 404 `No such session`.

```sh
curl -u admin 'https://bingo.example.org/buzzbingo/admin/api.cgi?action=preset&id=uxpuqqu8czif'
```
```json
{"center_free":false,"size":3,"sound":true,"targets":["synergy","leverage","circle back","align"],"title":"Weekly Sync"}
```
