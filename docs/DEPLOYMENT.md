# Deployment guide

Step-by-step deployment of the whole chain.

```
SharePoint Online                  vhk-media-rclone server              client servers
VHK Video [EXT] / Documents        /home/vhk/vhk-media-rclone/General   /home/vhk/vhk-media-rclone/General
folder "General"
        |                                   |                                   |
        |  rclone sync (hourly, :00)        |  rsync or rclone over SSH         |
        |  app-only, read-only grant        |  (hourly, :30), read-only account |
        +---------------------------------->+---------------------------------->+
                 one way only                         one way only
```

* SharePoint is the master for the server. The server is the master for the clients.
* Every hop is read-only towards its source and an exact mirror at its destination (new, changed and deleted files are all reflected).
* Clients never talk to Microsoft 365 and never need the client secret.

Where the configuration lives:

| File | Machine | Purpose |
|---|---|---|
| `config/settings.env` → `/etc/vhk-media-rclone/settings.env` | server | SharePoint → server |
| `/home/vhk/.config/rclone/rclone.conf` | server | rclone remote incl. client secret (mode 600, never in git) |
| `config/distribution.env` → `/etc/vhk-media-rclone/distribution.env` | server | server → clients (read-only accounts, exported folder, chroot) |
| `/etc/ssh/vhk-mirror/vhk-mirror` | server | allowed rsync client keys, one line per client, owned by root |
| `/etc/ssh/vhk-mirror/vhk-mirror-sftp` | server | allowed rclone client keys, one line per client, owned by root |
| `/etc/ssh/sshd_config.d/vhk-mirror.conf` | server | sshd restrictions for both accounts |
| `client/client-settings.env` → `/etc/vhk-media-client/client.env` | client | which server, rsync or rclone, destination, schedule |

---

## Part A. Microsoft 365 (done once, already completed)

1. Entra ID app registration `vhk-media-rclone`, single tenant.
   Client ID `f1490c26-28bd-479f-9bc4-427d233953ca`, tenant `e8cfff48-b637-4bd2-a304-d0afc723d3f7`.
2. API permission Microsoft Graph, Application, `Sites.Selected`, admin consent granted. No other permissions.
3. Site grant via Graph, role `read`, on `https://viiborghk.sharepoint.com/sites/VHKVideoEXT` only.
4. Library "Documents", drive ID `b!5JprHtQpUUy697u9N-XevWDyXP6Sc9ZHmc7BX68MqB0hJft8yObMS5_PTtqh5cyp`.
5. Client secret created under Certificates & secrets. Keep the **Value** safe. It is entered on the server only.

---

## Part B. The vhk-media-rclone server (SharePoint → server)

Fresh Debian/Ubuntu server, logged in as an admin user with sudo.

### B1. Get the repository

```bash
sudo apt-get update && sudo apt-get install -y git
sudo git clone https://github.com/jdmf78/vhk-media-rclone.git /opt/vhk-media-rclone
cd /opt/vhk-media-rclone
```

### B2. Provide the client secret (choose one)

* Typed at the prompt during step B3 (hidden input), or
* as an environment variable: `sudo CLIENT_SECRET='value' ./install.sh`, or
* as a local file in the clone, which git ignores and never pushes:

  ```bash
  sudo install -m 600 /dev/null config/client-secret.local
  sudo nano config/client-secret.local        # paste the secret value, save
  ```

### B3. Install

```bash
sudo ./install.sh
```

Steps performed (each can also be run alone, see README):

1. `scripts/01-create-user.sh`: user `vhk` (asks for password), UTF-8 locale, data folder.
2. `scripts/02-install-rclone.sh`: latest official rclone, base packages, UTF-8 system locale.
3. `scripts/03-configure-rclone.sh`: settings to `/etc`, rclone config with the secret, then tests: library readable, `General` exists, write refused.
4. `scripts/04-initial-sync.sh`: asks full / dry run / skip. For the full first sync, start `tmux` first.
5. `scripts/05-install-service.sh`: `/usr/local/bin/vhk-sync.sh`, `vhk-sync.service`, `vhk-sync.timer` (hourly).

### B4. Verify

```bash
sudo -iu vhk
systemctl list-timers vhk-sync.timer
journalctl -u vhk-sync.service -n 50
/opt/vhk-media-rclone/scripts/04-initial-sync.sh --check     # 0 differences
```

---

## Part C. Enable distribution on the server (server → clients)

Run on the **vhk-media-rclone server**.

### C1. Set up the read-only account

```bash
cd /opt/vhk-media-rclone
sudo ./scripts/06-setup-distribution.sh
```

This:

* installs `openssh-server`, `rsync`, `acl`
* creates two accounts with locked passwords (key login only):
  * `vhk-mirror` for rsync clients
  * `vhk-mirror-sftp` for rclone clients
* gives both read access to `/home/vhk/vhk-media-rclone/General` with ACLs, including files created later by the SharePoint sync
* creates `/srv/vhk-mirror` (root-owned chroot) with a **read-only bind mount** of the folder at `/srv/vhk-mirror/General` (added to `/etc/fstab`)
* adds `/etc/ssh/sshd_config.d/vhk-mirror.conf`: no password, no terminal, no forwarding for either account. `vhk-mirror-sftp` is chrooted and forced to read-only sftp.
* keeps client keys in `/etc/ssh/vhk-mirror/`, owned by root
* prints the server's **host key fingerprint**. Note it down, clients must confirm it.

### C2. Firewall (if used)

Allow SSH from the client network only, for example:

```bash
sudo ufw allow from 192.168.10.0/24 to any port 22 proto tcp
```

### C3. Add each client

After running Part D on a client, it prints a ready-made command. Run it here:

```bash
sudo ./scripts/07-add-client.sh <client-name> <rsync|rclone> '<public key>' [--from <client-ip>]
```

How each method is locked down:

| Method | Account | Restriction | Client can |
|---|---|---|---|
| `rsync` | `vhk-mirror` | key forced to `rrsync -ro /home/vhk/vhk-media-rclone/General` | read that folder with rsync, nothing else (`..` and other paths are refused) |
| `rclone` | `vhk-mirror-sftp` | `ChrootDirectory /srv/vhk-mirror`, `ForceCommand internal-sftp -R -d /General`, read-only bind mount | read that folder over sftp, nothing else (the rest of the server is invisible) |

No shell, no writes, no deletes, no port forwarding. `--from` additionally locks the key to the client's IP. Re-running `07-add-client.sh` with the same name replaces the entry, also when switching method.

### C4. Manage clients

```bash
sudo ./scripts/08-list-remove-client.sh --list
sudo ./scripts/08-list-remove-client.sh --remove <client-name>
```

Removing a client takes effect immediately.

---

## Part D. Each client server (server → client)

Fresh Debian/Ubuntu server, admin user with sudo. Repeat for every client.

### D1. Get the repository

```bash
sudo apt-get update && sudo apt-get install -y git
sudo git clone https://github.com/jdmf78/vhk-media-rclone.git /opt/vhk-media-rclone
cd /opt/vhk-media-rclone
```

### D2. Optional: review client settings

```bash
nano client/client-settings.env
```

Defaults: user `vhk`, destination `/home/vhk/vhk-media-rclone/General`, method `rsync`, pull at half past every hour. `SERVER_USER` is chosen automatically (`vhk-mirror` for rsync, `vhk-mirror-sftp` for rclone).

### D3. Install

```bash
sudo ./client/install-client.sh --host <server-name-or-ip> --method rsync
```

Use `--method rclone` if you prefer rclone. rsync is recommended: it needs nothing extra on the client and is very efficient on large media folders.

The installer:

1. installs settings to `/etc/vhk-media-client/client.env`
2. creates user `vhk` (asks for password), UTF-8 locale, data folder
3. installs rsync and ssh (and rclone if method is rclone)
4. creates the client's SSH key `/home/vhk/.ssh/vhk-media-rclone_ed25519`
5. shows the server's host key fingerprint. **Compare it with C1** and confirm. It is then pinned, so a fake server is refused.
6. prints the exact `07-add-client.sh` command. Run it on the server (Part C3), then press Enter on the client.
7. tests the connection, offers the first pull (full / dry run / skip)
8. installs `/usr/local/bin/vhk-client-sync.sh`, `vhk-client-sync.service`, `vhk-client-sync.timer`

### D4. Verify (as vhk on the client)

```bash
sudo -iu vhk
systemctl list-timers vhk-client-sync.timer
journalctl -u vhk-client-sync.service -n 50
/usr/local/bin/vhk-client-sync.sh --dry-run     # should list no changes
```

### D5. Manual pull from a client without the installer

rsync:

```bash
rsync -a --delete -e "ssh -i ~/.ssh/vhk-media-rclone_ed25519" \
  vhk-mirror@<server>:./ /home/vhk/vhk-media-rclone/General/
```

The path `./` is the exported folder itself (rrsync anchors it).

rclone (`~/.config/rclone/rclone.conf`):

```ini
[vhk-media-server]
type = sftp
host = <server>
user = vhk-mirror-sftp
key_file = /home/vhk/.ssh/vhk-media-rclone_ed25519
known_hosts_file = /home/vhk/.ssh/known_hosts_vhk-media-rclone
shell_type = none
disable_hashcheck = true
```

```bash
rclone sync vhk-media-server: /home/vhk/vhk-media-rclone/General --create-empty-src-dirs
```

---

## Timing

| Time | What runs |
|---|---|
| :00 (+ up to 2 min) | server pulls changes from SharePoint |
| :30 (+ up to 2 min) | clients pull from the server |

If a client pulls while the server is still syncing, it gets a partial update that is completed on the next run. Change `SCHEDULE` on either side to suit (systemd `OnCalendar` syntax).

## Troubleshooting

| Symptom | Check |
|---|---|
| Server sync fails with auth errors | Secret expired or wrong. Rotate (README) and rerun `03-configure-rclone.sh`. |
| `Permission denied (publickey)` on client | Client not added, wrong name, or `--from` IP does not match. `08-list-remove-client.sh --list` on the server. |
| `Host key verification failed` on client | Server was reinstalled or it is not the right server. Verify fingerprint, then delete `/home/vhk/.ssh/known_hosts_vhk-media-rclone` and rerun the installer. |
| Client gets `Permission denied` reading files | Rerun `06-setup-distribution.sh` on the server to reapply ACLs. |
| rclone client sees an empty folder | Bind mount missing after reboot. On the server: `findmnt /srv/vhk-mirror/General`, then `sudo mount /srv/vhk-mirror/General`. |
| æøå shown as `$'\303\270'` | Shell not UTF-8. Log in again, or `export LANG=C.UTF-8`. |
