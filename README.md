# horizonxi-tools

Backup and addon update checker for HorizonXI (Ashita v4-based client).

## What it does

- **Backs up** your `config\` folder, `scripts\default.txt`, and each addon folder you actually load (parsed from `default.txt`). Snapshots are timestamped zips with automatic rotation.
- **Checks for addon updates** by reading which addons you have loaded, looking up their GitHub repos, and reporting any new commits since the last check. Fires a Windows toast when updates are found.

## Quick start

First-time setup: copy the example config and edit it for your install.

```powershell
cd C:\Users\YOUR_USERNAME\horizonxi-tools
Copy-Item config.example.json config.json
# Then edit config.json: set install_root, backup.destination, etc.
```

Then:

```powershell
.\hxtools.ps1 show-config              # show current settings
.\hxtools.ps1 list-addons              # show loaded addons and their registry status
.\hxtools.ps1 backup                   # create a backup now
.\hxtools.ps1 check-updates            # check GitHub for new commits
.\hxtools.ps1 list-backups             # list existing archives
.\hxtools.ps1 test-toast               # confirm toast notifications work
```

If PowerShell blocks the script with an execution-policy error:

```powershell
powershell -ExecutionPolicy Bypass -File .\hxtools.ps1 <command>
```

## Files

| File | Purpose |
|---|---|
| `config.example.json` | Template configuration (committed; copy to `config.json`) |
| `config.json` | Your local settings (git-ignored; install path, ignore list, custom URLs, etc.) |
| `addons.json` | Registry of approved HorizonXI addons (seeded from horizonxi.info/addons) |
| `state.json` | Last-seen GitHub commit SHA per tracked addon (auto-created) |
| `backups\` | Where backup archives live |
| `hxtools.ps1` | CLI entry point |
| `HorizonXITools.psm1` + `modules\` | Implementation |

## Configuration

Edit `config.json`:

```json
{
  "install_root": "C:\\HorizonXI\\Game",
  "ignore_addons": [
    "dynamic_entity_renamer"
  ],
  "backup": {
    "destination": "C:\\Users\\Murakami\\horizonxi-tools\\backups",
    "retention": 14,
    "paths": ["config", "scripts\\default.txt"],
    "include_loaded_addons": true,
    "exclude_globs": ["*.log", "*.tmp"]
  },
  "updates": {
    "source": "default_txt",
    "github_token": "",
    "manual_addons": [],
    "include_plugins": false,
    "custom_urls": {},
    "notify_on_update": true,
    "cache_seconds": 300
  }
}
```

### Top-level

- `install_root`: where Ashita lives (HorizonXI puts this in `C:\HorizonXI\Game`, not `C:\HorizonXI`).
- `ignore_addons`: addon names (case-insensitive) skipped by *both* backup and update checking. Seeded with `dynamic_entity_renamer` since it is launcher-controlled.

### `backup`

- `retention`: how many snapshots to keep (oldest deleted). `0` keeps all.
- `paths`: literal file or folder paths under `install_root` to always include.
- `include_loaded_addons`: when true, parses `default.txt` and adds each `/addon load <name>` folder under `addons\<name>`. This is the main mechanism for "only back up what I use."
- `exclude_globs`: file patterns excluded by robocopy when copying directories.

### `updates`

- `source`: where the list of addons to check comes from.
  - `default_txt` — parse `scripts\default.txt` (recommended; only checks what you actually use)
  - `all` — every addon in `addons.json` (uses lots of API quota; needs a token)
  - `manual` — only the names you list in `updates.manual_addons`
- `github_token`: optional GitHub PAT. Unauthenticated, 60 requests/hour; with a token, 5,000/hour. Get one at https://github.com/settings/tokens (only `public_repo` read scope needed).
- `custom_urls`: map of `"addon-name": "github-url"` for addons that aren't on horizonxi.info but you want tracked. Use `set-addon-url` to populate this without editing the file by hand. Custom URLs override the registry if both are present.
- `notify_on_update`: when true, `check-updates` fires a Windows toast if any addon has a new commit.
- `include_plugins`: also treat `/load <name>` lines as plugins to check. Off by default.

## How update checking works

1. `default.txt` is parsed for `/addon load <name>` lines.
2. Each name is filtered against `ignore_addons`.
3. The URL is resolved by checking `updates.custom_urls` first, then `addons.json`.
4. The GitHub URL is parsed into `owner`, `repo`, and optional `branch` + `path` (so subfolder addons like `Ashita-v4beta/tree/main/addons/clock` are checked by the right path).
5. The latest commit touching that path is fetched via the GitHub API.
6. The SHA is compared against `state.json`:
   - First run: no prior SHA, so it is recorded as the baseline (no false "new" reports).
   - Subsequent runs: any difference reports as an update with the commit message, date, and link.
7. If `notify_on_update` is true and any updates were found, a Windows toast fires summarizing them.

Non-GitHub sources (GitLab, `git.ashitaxi.com` Gitea, Discord-only links) are skipped with a note.

## Adding addons that are not on horizonxi.info

Some loaded addons (like `dynamic_entity_renamer`, `ffxifriendlist`, `xiui`) are not on horizonxi.info's approved list. If you find their GitHub repos, register them:

```powershell
.\hxtools.ps1 set-addon-url xiui https://github.com/some-user/XIUI
.\hxtools.ps1 set-addon-url ffxifriendlist https://github.com/some-user/FFXIFriendList
```

To remove:

```powershell
.\hxtools.ps1 remove-addon-url ffxifriendlist
```

## Scheduling daily backups via Task Scheduler

1. Open **Task Scheduler** (`taskschd.msc`).
2. **Action -> Create Basic Task...**
3. Name: `HorizonXI daily backup`. Trigger: `Daily`, pick a time when the game is usually closed.
4. Action: `Start a program`
   - Program: `powershell.exe`
   - Arguments: `-ExecutionPolicy Bypass -WindowStyle Hidden -File "C:\Users\Murakami\horizonxi-tools\hxtools.ps1" backup`
   - Start in: `C:\Users\Murakami\horizonxi-tools`
5. Finish.

You can add a second task with the same shape for `check-updates`. With `notify_on_update: true`, you will see a toast when something has actually updated.

## Caveats

- The first `check-updates` only records baselines; you will not see "update available" reports until something actually changes upstream.
- The addon registry (`addons.json`) is a static snapshot of horizonxi.info/addons. If new addons get approved, add an entry to `addons.json` (or use `set-addon-url` for ad-hoc tracking).
- Toast notifications need Windows 10 or later. If unavailable, `test-toast` reports so and `check-updates` falls back silently.

## Commands reference

| Command | Description |
|---|---|
| `backup [-Label <name>]` | Create a timestamped backup zip; rotate old snapshots. Label is optional. |
| `check-updates` | For each loaded addon, fetch the latest GitHub commit and report changes; fires a toast if updates exist and `notify_on_update` is on. |
| `list-addons` | Show each addon in `default.txt`, whether it is installed, whether it is ignored, and which URL source resolves it. |
| `list-backups` | List existing backup archives with size and date. |
| `show-config` | Print the current `config.json`. |
| `set-addon-url <name> <url>` | Register a GitHub URL for an addon not in the registry. |
| `remove-addon-url <name>` | Remove a custom URL. |
| `test-toast` | Fire a sample toast notification (smoke test). |
| `help` | Show usage. |
