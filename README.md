# vhk-media-rclone

One-way mirror of a SharePoint folder to a Linux server, and from there to client servers.

```
SharePoint ──rclone, hourly :00──> SERVER ──rsync/rclone over SSH, hourly :30──> CLIENTS
```

* Source is always the master. New, changed and deleted files are mirrored exactly.
* Nothing is ever written back. Every hop is read-only towards its source.
* Clients never contact Microsoft 365 and never get the client secret.

| | Path |
|---|---|
| Repository (clone here) | `/opt/vhk-media-rclone` |
| Data (server and clients) | `/home/vhk/vhk-media-rclone/General` |
| Data owner | user `vhk` |

## Who runs what

| User | Does |
|---|---|
| **root** | **Everything you type.** Cloning, installing, every script, every command in this README. |
| `vhk` | Nothing by hand. It only owns the data and the background service runs as it. Created by the scripts, no password. |

* **Log in as root before you start** (`su -` or `sudo -i`).
* **Never run the scripts as `vhk`.** Every script checks this and stops if you are not root.
* Clone to `/opt/vhk-media-rclone`, **never into `/home/vhk`**, which would collide with the data folder. The scripts refuse to run if it does.

---

## Server

All steps as **root**.

### 1. Get the repository

```bash
apt-get update && apt-get install -y git
git clone https://github.com/jdmf78/vhk-media-rclone.git /opt/vhk-media-rclone
cd /opt/vhk-media-rclone
```

### 2. Create the user `vhk`

```bash
./scripts/01-create-user.sh
```

### 3. Install rclone

```bash
./scripts/02-install-rclone.sh
```

### 4. Configure rclone

```bash
./scripts/03-configure-rclone.sh
```

It asks for the client secret. Paste it and press Enter (input is hidden). It then tests that reading works and writing is refused.

### 5. First sync

```bash
tmux                                     # keeps running if SSH drops
./scripts/04-initial-sync.sh --full
```

### 6. Install the hourly service

```bash
./scripts/05-install-service.sh
```

Steps 2 to 6 in one go: `./install.sh`

### 7. Allow clients (only if you have clients)

```bash
./scripts/06-setup-distribution.sh       # note the fingerprint it prints
```

---

## Client

All steps as **root**.

### 1. Get the repository

```bash
apt-get update && apt-get install -y git
git clone https://github.com/jdmf78/vhk-media-rclone.git /opt/vhk-media-rclone
cd /opt/vhk-media-rclone
```

### 2. Install

```bash
./client/install-client.sh --host <server> --method rsync
```

The installer creates the user `vhk` first, then:

1. Shows the server fingerprint. Confirm it matches server step 7.
2. Prints a command. **Run it on the server as root** (in `/opt/vhk-media-rclone`), then press Enter on the client:

   ```bash
   ./scripts/07-add-client.sh <client-name> rsync '<public key>'
   ```

3. Tests the connection, does the first pull and installs the hourly service.

Use `--method rclone` instead of `rsync` if you prefer rclone.

---

## Day to day

As **root**.

| Task | Server | Client |
|---|---|---|
| Next run | `systemctl list-timers vhk-sync.timer` | `systemctl list-timers vhk-client-sync.timer` |
| Log | `journalctl -u vhk-sync -f` | `journalctl -u vhk-client-sync -f` |
| Run now | `systemctl start vhk-sync` | `systemctl start vhk-client-sync` |
| Verify copy | `./scripts/04-initial-sync.sh --check` | `vhk-client-sync.sh --dry-run` |

Manage clients (on the server):

```bash
./scripts/08-list-remove-client.sh --list
./scripts/08-list-remove-client.sh --remove <client-name>
```

---

## Settings

| File | Machine | Controls |
|---|---|---|
| `/etc/vhk-media-rclone/settings.env` | server | SharePoint folder, destination, schedule |
| `/etc/vhk-media-rclone/distribution.env` | server | exported folder, client accounts |
| `/etc/vhk-media-client/client.env` | client | server, method, destination, schedule |

Edit with your own editor (e.g. `vi`). Defaults come from `config/` and `client/` in the repository. After editing, apply with `./scripts/05-install-service.sh` (server) or `./client/install-client.sh --service-only` (client).

---

## Security

* **SharePoint access.** App `vhk-media-rclone` has only `Sites.Selected` with `read` on the VHK Video [EXT] site. `03-configure-rclone.sh` checks that writing is refused.
* **Secret.** Only in `/home/vhk/.config/rclone/rclone.conf` (mode 600). Never commit it. The repository is public.
* **Client access.** Two SSH accounts on the server, no password, no shell, no forwarding.
  * `vhk-mirror` (rsync). Keys forced to `rrsync -ro`, confined to the folder.
  * `vhk-mirror-sftp` (rclone). Chrooted, read-only sftp over a read-only bind mount.
* **Keys.** Stored in `/etc/ssh/vhk-mirror/`, owned by root. Clients pin the server host key.

### Rotate the client secret

1. Entra, App registrations, `vhk-media-rclone`, Certificates & secrets, New client secret.
2. As root: `./scripts/03-configure-rclone.sh`, answer yes, paste the new value.
3. Delete the old secret in Entra.

---

## Troubleshooting

| Problem | Fix |
|---|---|
| Server sync auth error | Secret expired. Rotate it (above). |
| `ls` shows `$'\303\270'` instead of ø | Shell not UTF-8. Log in again or `export LANG=C.UTF-8`. |
| Client `Permission denied (publickey)` | Client not added on server. Check `08-list-remove-client.sh --list`. |
| Client `Host key verification failed` | Server reinstalled. Verify fingerprint, delete `/home/vhk/.ssh/known_hosts_vhk-media-rclone`, rerun installer. |
| rclone client sees empty folder | On server: `mount /srv/vhk-mirror/General` |
| Office files give checksum errors | Server: set `EXTRA_FLAGS="--ignore-checksum --ignore-size"` in settings.env, run `05-install-service.sh`. |

## Uninstall

```bash
./uninstall.sh        # removes service, keeps user, config and data
```
