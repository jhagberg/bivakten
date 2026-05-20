# bivakten

Schedule your availability on [Svärmtelefonen](https://svarmtelefonen.se/) — the
Swedish beekeepers' on-call service for honey-bee swarm collection — from cron
on a small server. Toggles your `isActive` flag automatically on the weekdays
you can't take calls.

> 🇸🇪 Det här dokumentet finns även på [svenska](README.sv.md).

## Why

Svärmtelefonen sends bee-swarm-collection calls to volunteer beekeepers based
on the postcodes you've registered for. If you travel for work or have other
commitments on fixed weekdays, you probably want to disable yourself those days
without having to remember to log in and toggle the checkbox.

This is a small shell script (no Docker, no daemon) that logs in via the
MemberCare OAuth flow once, then POSTs to the same endpoint the Självservice
page uses.

## Requirements

- `bash`, `curl`, `python3` — Python is used for HTML/JS parsing, URL-encoding
  the login form body, and rewriting `config.env`. Stdlib only, no pip
  dependencies.
- A scheduler — `cron` on Linux/macOS, Task Scheduler on Windows
- A working Svärmtelefonen account with your postcodes already configured via
  the website

## Platforms

### Linux

Works out of the box on any distro that ships `bash`, `curl`, and `python3`
(i.e. all of them). `cron` is usually pre-installed; if not:
`sudo apt install cron` / `sudo dnf install cronie`.

### macOS

Works on macOS with `python3` installed (system Python was removed in macOS
13+ — `brew install python` or use the python3 shipped with Xcode CLI tools).
System `bash` is 3.2 (Apple hasn't updated it for licence reasons) but
everything in this repo runs fine on it. Date formatting uses the portable
`%z` form, so no GNU `coreutils` dependency. The cron daemon is deprecated by
Apple but still works; if you prefer, you can wrap `schedule.sh` in a
`launchd` plist instead — see `man launchd.plist`.

### Windows

Two reasonable options:

1. **WSL2 (recommended).** Install Ubuntu from the Microsoft Store, then
   inside WSL follow the Linux instructions verbatim. Cron inside WSL2 runs
   only while the WSL instance is running, so either keep a terminal open or
   add `wsl ~/bivakten/schedule.sh` as a daily Windows **Task Scheduler** job
   that triggers WSL.
2. **Git Bash + Task Scheduler.** Install [Git for
   Windows](https://gitforwindows.org/) (gives you `bash`, `curl`, `python3`),
   clone the repo, do the setup steps in a Git Bash terminal. Then in Task
   Scheduler create a daily task that runs:
   ```
   Program:   C:\Program Files\Git\bin\bash.exe
   Arguments: -lc "/c/Users/<you>/bivakten/schedule.sh"
   ```
   Set "Run whether user is logged in or not" if you want it to fire while
   logged off.

## Setup

```bash
git clone https://github.com/YOUR_USER/bivakten.git
cd bivakten

# 1. Credentials (your MemberCare login). `install -m 600` creates the file
#    with mode 0600 atomically - the file is never world-readable.
install -m 600 .credentials.example .credentials
$EDITOR .credentials              # USERNAME + PASSWORD

# 2. Config (mostly which weekdays to be off)
cp config.env.example config.env
$EDITOR config.env                # OFF_DAYS, e.g. "2,3" for Tue+Wed

# 3. First login (populates PHPSESSID in config.env)
./login.sh
./set-status.sh on --dry-run      # should print "N zips (källa=server)"
```

## Schedule with cron

```bash
(crontab -l 2>/dev/null; echo "0 6 * * * $PWD/schedule.sh >/dev/null 2>&1") | crontab -
```

Runs at 06:00 every day, calls `set-status.sh off` on `OFF_DAYS` and
`set-status.sh on` otherwise.

Tip: add `MAILTO=you@example.com` at the top of your crontab. Cron will then
email you whenever a run exits non-zero (expired MemberCare session, network
failure, etc.) so silent failures don't go unnoticed.

## Files

| File | Purpose |
|---|---|
| `set-status.sh` | Sets `isActive=0|1`. Refreshes session via `login.sh` on 302. |
| `login.sh` | curl-based MemberCare login. Writes new PHPSESSID to `config.env`. |
| `schedule.sh` | cron entry; picks on/off based on `OFF_DAYS` and weekday. |
| `config.env` | Local config — PHPSESSID, ZIPS, OFF_DAYS, POST_URL. Gitignored. |
| `.credentials` | Local credentials, `chmod 600`. Gitignored. |
| `log/status.log` | Append-only log of every run. |

## How it works

1. The Självservice form (`xselfservice.php`) posts `isActive` + `zips` to
   `postSelfService.php`. If you POST without `zips`, the server **clears**
   your postcode list — so `set-status.sh` always reads your current zip list
   from the live form first and replays it.
2. The session is a normal PHP `PHPSESSID` cookie. The server binds it to your
   User-Agent, so requests use a Chrome UA string.
3. When `PHPSESSID` expires, `set-status.sh` invokes `login.sh`, which walks
   the OAuth code flow against `biodlarna-login.membercare.se` (HTML scrape +
   curl) and writes a fresh PHPSESSID back to `config.env`.
4. If login fails (wrong password, MemberCare change, etc.) the script exits
   non-zero and logs the reason; cron will email you if `MAILTO=` is set.

## Caveats

- Storing your MemberCare password in a file is the obvious trade-off. The
  file is mode `0600` and gitignored; run on a machine you trust. If you'd
  rather not, do the login manually (curl the OAuth flow once, paste PHPSESSID
  into `config.env`) — the rest of the pipeline doesn't need credentials.
- `config.env` is sourced as bash, and `.credentials` is parsed line by line.
  Both files end up executed/read with your user's privileges, so don't
  collaborate on a shared `config.env` in a way that lets someone else write
  to it.
- This is an unofficial integration. It can break the day Svärmtelefonen or
  MemberCare changes its login flow or HTML.
- Use at your own risk; see `LICENSE`.

## License

MIT — see [LICENSE](LICENSE).
