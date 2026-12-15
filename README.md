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

Other client servers can then pull the local copy from this server, read-only, with rsync or rclone over SSH. See [Distribution to client servers](#distribution-to-client-servers).

**Full step-by-step guide for the server and the clients: [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md)**

```
SharePoint ──rclone (hourly)──> vhk-media-rclone server ──rsync/rclone over SSH (hourly)──> client servers
```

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

Or from a local file in the clone. It is git-ignored and never pushed:

```bash
sudo install -m 600 /dev/null config/client-secret.local
sudo nano config/client-secret.local      # paste the secret value
sudo ./install.sh
```

**Never commit the client secret to this repository.** Anyone with it can read the SharePoint site.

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

## Distribution to client servers

Clients do not use the SharePoint configuration and never get the client secret. They pull from this server over SSH, using separate read-only accounts. The configuration is kept apart from the SharePoint settings:

| File | Where | Purpose |
|---|---|---|
| `config/distribution.env` | server | read-only accounts `vhk-mirror` (rsync) and `vhk-mirror-sftp` (rclone), exported folder, chroot |
| `client/client-settings.env` | client | server name, method (rsync or rclone), destination, schedule |

On the **server**, once:

```bash
cd /opt/vhk-media-rclone
sudo ./scripts/06-setup-distribution.sh      # prints the host key fingerprint
```

On **each client**:

```bash
sudo git clone https://github.com/jdmf78/vhk-media-rclone.git /opt/vhk-media-rclone
cd /opt/vhk-media-rclone
sudo ./client/install-client.sh --host <server> --method rsync    # or --method rclone
```

The client installer prints a command. Run it on the **server** to allow that client:

```bash
sudo ./scripts/07-add-client.sh <client-name> rsync '<client public key>' [--from <client-ip>]
```

Manage clients on the server:

```bash
sudo ./scripts/08-list-remove-client.sh --list
sudo ./scripts/08-list-remove-client.sh --remove <client-name>
```

How access is restricted:

* Both accounts have no password and no terminal, and cannot forward ports (sshd `Match` blocks).
* rsync clients (`vhk-mirror`): every key is forced to `rrsync -ro`, read-only and confined to the exported folder.
* rclone clients (`vhk-mirror-sftp`): chrooted to `/srv/vhk-mirror`, forced to read-only `internal-sftp`, and only see a read-only bind mount of the folder.
* Client keys live in `/etc/ssh/vhk-mirror/`, owned by root, so the accounts cannot add keys themselves.
* Clients pin the server's host key after you confirm its fingerprint.
* Read access is given with ACLs, so new files from the SharePoint sync are readable automatically.

Clients pull at half past the hour, after the server's SharePoint sync at the top of the hour. See [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md) for the full walkthrough.

## Repository layout

```
install.sh                         server: full setup, steps 1 to 5
uninstall.sh                       server: removes service, timer and script (keeps data)
config/settings.env                server: SharePoint -> server settings (no secret)
config/distribution.env            server: server -> clients settings
config/rclone.conf.example         example rclone config (no secret)
config/client-secret.local         optional local secret file (git-ignored, create yourself)
lib/common.sh                      shared helpers
bin/vhk-sync.sh                    server sync script, installed to /usr/local/bin
systemd/vhk-sync.service.in        server service template
systemd/vhk-sync.timer.in          server timer template
scripts/01-create-user.sh          server
scripts/02-install-rclone.sh       server (and rclone clients)
scripts/03-configure-rclone.sh     server
scripts/04-initial-sync.sh         server
scripts/05-install-service.sh      server
scripts/06-setup-distribution.sh   server: read-only SSH access for clients
scripts/07-add-client.sh           server: allow a client key
scripts/08-list-remove-client.sh   server: list / revoke clients
client/install-client.sh           client: full setup
client/client-settings.env         client settings
client/bin/vhk-client-sync.sh      client pull script
client/systemd/*.in                client service and timer templates
docs/DEPLOYMENT.md                 step-by-step guide, server and clients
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
