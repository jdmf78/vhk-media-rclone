# vhk-media-rclone

One-way mirror of a SharePoint Online folder to a local Linux server, using rclone with an Entra ID app registration (app-only, read-only).

SharePoint is always the master. Files created or changed in SharePoint are downloaded, and files deleted in SharePoint are deleted locally. The local folder is a 100% copy of the cloud folder. Nothing is ever written back to SharePoint.

| Item | Value |
|---|---|
| Source | `https://viiborghk.sharepoint.com/sites/VHKVideoEXT` library "Documents", folder `General` |
| Destination | `/home/vhk/vhk-media-rclone/General` |
| Runs as | local user `vhk` |
| Schedule | hourly (systemd timer) |
| rclone remote | `vhk-media-rclone` |

## Quick start on a fresh server

Run as your normal admin user (with sudo rights).

```bash
# 1. Git
sudo apt-get update && sudo apt-get install -y git

# 2. Clone the repository
sudo git clone https://github.com/jdmf78/vhk-media-rclone.git /opt/vhk-media-rclone
cd /opt/vhk-media-rclone

# 3. Run the full installer
sudo ./install.sh
```

The installer does the following, in order.

1. Creates the user `vhk` (asks for a password), adds UTF-8 locale and creates the data folder.
2. Installs the latest official rclone build.
3. Copies `config/settings.env` to `/etc/vhk-media-rclone/settings.env`, asks for the client secret (hidden input) and writes `/home/vhk/.config/rclone/rclone.conf` (mode 600). Then it tests that the library can be read and that writing is refused.
4. Offers the initial sync (full, dry run or skip).
5. Installs and enables `vhk-sync.service` and `vhk-sync.timer`.

Non-interactive sync choice:

```bash
sudo ./install.sh --sync=full      # or --sync=dry-run / --sync=skip
```

Secret from an environment variable instead of the prompt:

```bash
sudo CLIENT_SECRET='paste-value-here' ./install.sh
```

## Creating the user on its own

```bash
sudo ./scripts/01-create-user.sh
```

Or by hand, without this repository:

```bash
sudo useradd --create-home --shell /bin/bash --user-group vhk && sudo passwd vhk
```

## Step by step (instead of install.sh)

```bash
sudo ./scripts/01-create-user.sh          # user vhk, locale, data folder
sudo ./scripts/02-install-rclone.sh       # rclone + base packages
sudo ./scripts/03-configure-rclone.sh     # settings, secret, access tests

# Initial sync (as root or as vhk)
./scripts/04-initial-sync.sh --size       # how much data
./scripts/04-initial-sync.sh --dry-run    # what would happen
tmux                                      # recommended for the long first run
./scripts/04-initial-sync.sh --full       # first full sync with progress + verify
./scripts/04-initial-sync.sh --check      # compare cloud and local

sudo ./scripts/05-install-service.sh      # script + service + timer
```

## Day to day (as vhk, no sudo)

```bash
systemctl list-timers vhk-sync.timer          # next run
systemctl status vhk-sync.service             # last result
journalctl -u vhk-sync.service -f             # live log
journalctl -u vhk-sync.service -p err         # errors only
/usr/local/bin/vhk-sync.sh                    # manual run (lock prevents overlap)
/opt/vhk-media-rclone/scripts/04-initial-sync.sh --check   # 0 differences = exact copy
```

Start a run through systemd (needs sudo):

```bash
sudo systemctl start vhk-sync.service
```

## Changing settings

Edit `/etc/vhk-media-rclone/settings.env` and re-apply.

```bash
sudo nano /etc/vhk-media-rclone/settings.env
sudo ./scripts/05-install-service.sh
```

| Setting | Purpose |
|---|---|
| `REMOTE_PATH` | Folder in the library to mirror (`General`) |
| `DEST` | Local destination |
| `SCHEDULE` | `hourly`, or `*:0/15` for every 15 minutes |
| `MAX_DELETE` | Optional safety net. Stops a run that would delete more files than this |
| `EXTRA_FLAGS` | Extra rclone flags, e.g. `--ignore-checksum --ignore-size` if Office files give checksum errors |

## Repository layout

```
install.sh                      full setup, steps 1 to 5
uninstall.sh                    removes service, timer and script (keeps data)
config/settings.env             all non-secret settings
config/rclone.conf.example      example rclone config (no secret)
lib/common.sh                   shared helpers
bin/vhk-sync.sh                 sync script, installed to /usr/local/bin
systemd/vhk-sync.service.in     service template
systemd/vhk-sync.timer.in       timer template
scripts/01-create-user.sh
scripts/02-install-rclone.sh
scripts/03-configure-rclone.sh
scripts/04-initial-sync.sh
scripts/05-install-service.sh
```

## Security model

* Entra ID app `vhk-media-rclone` (client ID `f1490c26-28bd-479f-9bc4-427d233953ca`) has only the Microsoft Graph application permission `Sites.Selected`.
* The app is granted the `read` role on the VHK Video [EXT] site only. It cannot see other sites, and it cannot write, change or delete anything in SharePoint. `03-configure-rclone.sh` verifies this on every run.
* The client secret lives only in `/home/vhk/.config/rclone/rclone.conf` (owner vhk, mode 600). It is never stored in this repository.
* The service runs as `vhk` with systemd hardening. It can only write to the data folder and the rclone config folder.
* If rclone hits errors while listing SharePoint, it skips deletions for that run, so a temporary outage does not empty the local copy.

## Rotating the client secret

1. Entra admin centre, App registrations, `vhk-media-rclone`, Certificates & secrets, New client secret.
2. `sudo ./scripts/03-configure-rclone.sh` and answer yes to replace the remote. Paste the new value.
3. Delete the old secret in Entra.

## Danish characters

Everything runs with `LANG=C.UTF-8`. File names with æøåÆØÅ and spaces are stored correctly. If `ls` shows names like `'s'$'\303\270''rensen.mp4'`, your shell is not using UTF-8. Log in again as vhk, or run `export LANG=C.UTF-8`.

## Uninstall

```bash
sudo ./uninstall.sh
```

Removes the service, timer and `/usr/local/bin/vhk-sync.sh`. The user, settings, rclone config and synced data are kept.
