# BuzzBingo 🐝

A silly multi-user, browser-based "bullshit bingo" web app. An admin creates a session from a list of buzzwords, players join via a shared link and get a random 3×3 board, and everybody hears about it when someone shouts BINGO. 🐝

- What it does: [`tasks/initial-build/spec.md`](tasks/initial-build/spec.md)
- Why it is the way it is: [`tasks/initial-build/context.md`](tasks/initial-build/context.md)
- How it was built: [`tasks/initial-build/plan.md`](tasks/initial-build/plan.md)

It's a few Perl CGI scripts plus static HTML/JS/CSS, with SQLite for storage. There's no daemon and no build step.

## Requirements

- Apache 2.4 with `mod_cgid` (plus the usual `alias`, `auth_basic`, `authn_core`, `authn_file`, `authz_core`, `authz_user`, `dir`, `env` and `mime`, which are on by default in Debian), serving **HTTPS**.
- The admin login is HTTP Basic Auth, so the password is only safe over HTTPS. `a2enconf` enables the snippet for *every* vhost, including plain-HTTP port 80. Make sure this host redirects HTTP to HTTPS, or include the snippet only in the `:443` vhost instead of using `a2enconf`.
- Perl ≥ 5.32 with Plack, DBI and DBD::SQLite. All of these are Debian/Ubuntu packages:
  ```sh
  apt install libplack-perl libdbi-perl libdbd-sqlite3-perl
  ```
- Tested on Debian 12. The target is Debian 11 (bullseye); Ubuntu 22.04 and 24.04 should work too.

## Installation

As root:

```sh
apt install libplack-perl libdbi-perl libdbd-sqlite3-perl
a2enmod cgid

git clone <repo-url> /opt/buzzbingo

# the database lives here; it must be writable by the web server
chown www-data:www-data /opt/buzzbingo/data

# admin password (Basic Auth); use -c only for the first user
htpasswd -c /etc/apache2/buzzbingo.htpasswd admin

cp /opt/buzzbingo/deploy/apache-buzzbingo.conf /etc/apache2/conf-available/buzzbingo.conf
a2enconf buzzbingo
apache2ctl configtest && systemctl restart apache2
```

Use `restart`, not `reload`, whenever `cgid` has just been enabled. A reload loads the module, but its CGI helper daemon doesn't come up properly, so every `api.cgi` request fails with **HTTP 503** (see *Troubleshooting*).

Then open `https://<your-host>/buzzbingo/admin/`, log in, paste your buzzwords, click **Create session**, and send the link to your fellow worker bees.

### Changing the URL prefix or paths

Everything site-specific is in three `Define` lines at the top of `/etc/apache2/conf-available/buzzbingo.conf`:

```apache
# URL prefix, no trailing slash
Define BUZZBINGO_PREFIX /buzzbingo
# the git checkout
Define BUZZBINGO_ROOT /opt/buzzbingo
# admin passwords
Define BUZZBINGO_HTPASSWD /etc/apache2/buzzbingo.htpasswd
```

Edit them, keeping comments on lines of their own (Apache has no trailing comments). Then run `apache2ctl configtest && systemctl reload apache2`. The app itself never hard-codes the prefix: page URLs are relative, and session links are built from the incoming request.

### Switching it off and on

BuzzBingo is meant to be **off** between meetings: no CGI code should be answering internet requests while nobody is playing. Disabling it only takes it off the web. The checkout, the database and all sessions stay as they are, so switching it back on later resumes where you left off (old links work again).

Before the meeting, as root:

```sh
a2enmod cgid             # if not already enabled
a2enconf buzzbingo
apache2ctl configtest && systemctl restart apache2    # restart, not reload: cgid needs it
```

After the meeting:

```sh
a2disconf buzzbingo
a2dismod cgid            # if we don't otherwise need it
systemctl restart apache2
```

When it's off, everything under the prefix returns 404 and none of the app's Perl code can be reached. To check:

```sh
ls /etc/apache2/conf-enabled/buzzbingo.conf          # "No such file" = off
curl -s -o /dev/null -w '%{http_code}\n' https://<your-host>/buzzbingo/   # 404 = off, 200 = on
```

Notes:

- **Other CGI:** `a2enmod cgid` also activates Debian's stock `/cgi-bin/` (`/usr/lib/cgi-bin`, via `conf-enabled/serve-cgi-bin.conf`). If nothing else on the server uses CGI, also run `a2dismod cgid` after the meeting, and `a2enmod cgid` before the next one.
- **Snippet included in a vhost** (instead of `a2enconf`, see *Requirements*): comment the `Include …/buzzbingo.conf` line out (or back in) and reload.
- **Housekeeping:** sessions never expire. Delete the ones you no longer need on the admin page before switching off.

## Updating

```sh
git -C /opt/buzzbingo pull
```

No restart is needed: every request runs a fresh CGI process. The database schema is created automatically on the first request, and an older database is upgraded automatically, too (keeping all sessions). A backup of `data/buzzbingo.sqlite` before updating doesn't hurt. After an update, players may need a reload (or a hard reload) to pick up new JS/CSS.

## Configuration

The defaults are fine for most setups. Each setting can be overridden with an environment variable, which for Apache means a `SetEnv` line inside the `<Directory …/www>` block of the config snippet (commented-out examples are there):

| Variable                   | Default              | Meaning                                                                                                |
|----------------------------|----------------------|--------------------------------------------------------------------------------------------------------|
| `BUZZBINGO_DATA_DIR`       | `<checkout>/data`    | Directory for `buzzbingo.sqlite`. It must be writable by the web server.                               |
| `BUZZBINGO_BASE_URL`       | *(unset)*            | Public base URL for session links, e.g. `https://bingo.example.org/buzzbingo`. See below.              |
| `BUZZBINGO_POLL_MS`        | `2000`               | How often clients poll for news (ms).                                                                  |
| `BUZZBINGO_DEBOUNCE_S`     | `5`                  | Delay before other players see a "called" notification; un-calling within it cancels the notification. |
| `BUZZBINGO_BOARD_SIZES`    | `3,4,5`              | Comma-separated board sizes the admin page offers and the admin API accepts.                           |
| `BUZZBINGO_MAX_TARGETS`    | `200`                | Input limits                                                                                           |
| `BUZZBINGO_MAX_TARGET_LEN` | `100`                | Input limits                                                                                           |
| `BUZZBINGO_MAX_NAME_LEN`   | `40`                 | Input limits                                                                                           |
| `BUZZBINGO_MAX_TITLE_LEN`  | `100`                | Input limits                                                                                           |
| `BUZZBINGO_DB_FILE`        | `buzzbingo.sqlite`   | Database file name                                                                                     |
| `BUZZBINGO_SIZE`           | `3`                  | default board size                                                                                     |
| `BUZZBINGO_DEFAULT_TITLE`  | `BuzzBingo`          | Default session title                                                                                  |
| `BUZZBINGO_PRESET_DIR`     | `<checkout>/presets` | Directory with session presets (`*.json`). See "Presets" below.                                        |


The full list, with defaults, is in `lib/BuzzBingo/Config.pm`.

**About `BUZZBINGO_BASE_URL`:** leave it unset. Session links are then derived from the request (scheme, host and prefix) and are always absolute. Only set it if the public URL differs from what Apache sees, e.g. behind a reverse proxy. If you do set it, it **must be a full URL with scheme and host**: a path-only value like `/buzzbingo` produces relative links, which don't work when pasted into an email.

## Presets

A preset fills in the admin page's "New session" form: pick one from the **Preset** menu, adjust anything you like, then press "Create session". Presets are JSON files in the preset directory (`presets/` in the checkout, or `BUZZBINGO_PRESET_DIR`); the file name without `.json` is the name in the menu:

```json
{
  "title": "Weekly Hive Sync",
  "size": 3,
  "targets": ["synergy", "leverage", "circle back"],
  "sound": true,
  "center_free": false
}
```

All keys are optional (missing ones get the form's defaults) and the values follow the same rules as the form. A file that isn't valid is left out of the menu, with the reason in Apache's error log. `presets/example.json` is a starting point.

The app never writes presets. To turn an existing session into one, press its **Preset** button in the session list: it shows the session as preset JSON with a "Copy" button and a suggested file name. Save that as a file in the preset directory (and commit it, if you like); it appears in the menu after a reload. Untracked files in `presets/` survive `git pull`; for presets you don't want in the repository at all, point `BUZZBINGO_PRESET_DIR` somewhere else.

## Development

Run a local dev server. It needs no Apache, and admin has **no authentication**:

```sh
BUZZBINGO_DATA_DIR=$(mktemp -d) plackup --host 127.0.0.1 bin/dev.psgi
# player: http://127.0.0.1:5000/buzzbingo/?s=<token>
# admin:  http://127.0.0.1:5000/buzzbingo/admin/
```

Keep the `--host 127.0.0.1`: without it, `plackup` listens on *all* interfaces, and the dev server's admin API has no authentication (it prints a loud warning about that). Prefix with `BUZZBINGO_PREFIX=/other` to mimic a different prefix.

### Tests

```sh
apt install libhttp-message-perl   # HTTP::Request::Common for the tests (on Debian already pulled in by libplack-perl)
prove -l t
```

The tests cover the core modules, both JSON APIs over HTTP (with a fake clock, so there are no sleeps), the real CGI scripts as subprocesses, and the dev server. The front-end has no automated tests; it is checked in a browser (see `CLAUDE.md`).

### Documentation

- `docs/http-api/`: reference for the player and admin JSON APIs, with `curl` examples.
- POD in every module: `perldoc lib/BuzzBingo.pm` gives an overview of the modules, and `perldoc lib/BuzzBingo/Board.pm` etc. covers each one (`t/05-pod.t` checks it).
- `tasks/*/spec.md` and `tasks/*/context.md`: specifications and decision logs, one directory per task branch.

### Versioning

The app version lives in one place, `$VERSION` in `lib/BuzzBingo.pm`. Both pages show it in their footer, and every API response carries it in the `X-BuzzBingo-Version` header. Every feature branch bumps it once, before it is merged to `main`. By default that's the last (patch) number, unless the task says otherwise.

### Layout

```
lib/BuzzBingo.pm app version ($VERSION) and module overview (POD)
lib/BuzzBingo/   Perl modules: Config, Error, Util, Board, DB, Web (shared PSGI plumbing),
                 Options (session option checks), Preset (preset files),
                 App (player API), Admin (admin API)
www/             what Apache serves: index.html, app.js, style.css, api.cgi,
                 admin/{index.html, admin.js, api.cgi}
bin/dev.psgi     local dev server
deploy/          Apache config snippet
presets/         session presets (JSON)
docs/http-api/   HTTP API reference
data/            SQLite database (git-ignored)
t/               tests
```

## Troubleshooting

- **The API answers 500 "The bees are confused":** look in the Apache error log (`/var/log/apache2/error.log`), which has the real message. The most common cause is that the data directory is not writable: `chown www-data:www-data /opt/buzzbingo/data`. SQLite also needs to create `-wal`/`-shm` files next to the database, so the *directory* must be writable, not just the file.
- **The admin or player page shows "HTTP 503"**, and the error log has `AH01257: … unable to connect to cgi daemon`: `mod_cgid`'s helper daemon isn't running, typically because `cgid` was enabled followed by only a `reload`. Run `systemctl restart apache2`. This is an Apache-level failure; BuzzBingo itself never answers with 503.
- **You see the Perl source of `api.cgi`, or get a download:** CGI isn't enabled. Run `a2enmod cgid && systemctl restart apache2`, and check that the `<Directory>` path in the snippet matches `BUZZBINGO_ROOT`.
- **Error log says `exec of '…/api.cgi' failed (Permission denied)`:** the scripts must be executable (`chmod +x /opt/buzzbingo/www/api.cgi /opt/buzzbingo/www/admin/api.cgi`). Git normally preserves the mode.
- **500 with "Can't locate Plack/Handler/CGI.pm" (or DBI, DBD/SQLite) in the error log:** install the packages listed under *Requirements*.
- **The admin page doesn't ask for a password:** the `<Directory …/www/admin>` path doesn't match the path Apache actually serves from. `<Directory>` matches the literal path, so if the checkout is reached through a symlink, set `BUZZBINGO_ROOT` to the real path.
- **The whole prefix gives 404:** the snippet isn't active (`a2enconf buzzbingo && systemctl reload apache2`).
- **Session links point to the wrong host or use `http:`:** you're behind a proxy; set `BUZZBINGO_BASE_URL` (see *Configuration*).
- **No buzz sound:** browsers only allow audio after a click on the page. Players hear it after clicking **Play** or a board cell, and only if the session was created with "Buzz sound on BINGO" and the 🔊 toggle isn't muted.
