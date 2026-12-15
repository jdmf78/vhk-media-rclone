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
| Server address | `10.15.2.30` (fallback: host name `vhk-media-rclone`) |
| Allowed network | `10.15.2.0/24` (clients, SSH trigger and webhook) |

## Which installer?

| Machine | Installer | Pulls from |
|---|---|---|
| **The server** (one) | `./install-server.sh` | SharePoint (needs the client secret) |
| **Each client** (any number) | `./install-client.sh` | The server `10.15.2.30`, over the local network (no secret) |

The client always fetches from the server. The server never pushes.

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

### 2. Install

```bash
tmux                                     # keeps running if SSH drops
./install-server.sh
```

In this order, it:

1. creates the user `vhk`
2. installs rclone
3. asks for `client_secret:` (paste, hidden), then tests that read works and write is refused
4. runs the first sync (full, dry run or skip)
5. installs the hourly service
6. sets up read-only rsync/sftp access for clients on `10.15.2.0/24` and prints the server fingerprint. Note it.
7. sets up the remote trigger (SSH and HTTPS webhook) and prints how to use it.

### Or step by step instead of `install-server.sh`

```bash
./scripts/01-create-user.sh
```

```bash
./scripts/02-install-rclone.sh
./scripts/03-configure-rclone.sh         # paste secret
./scripts/04-initial-sync.sh --full
./scripts/05-install-service.sh
./scripts/06-setup-distribution.sh       # client access
./trigger/setup-trigger.sh               # remote trigger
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
./install-client.sh
```

Defaults: server `10.15.2.30`, fallback host name `vhk-media-rclone`, local user `vhk`, method rsync. Use `--host <ip>` only for a different server.

The installer creates the user `vhk` first, then:

1. Shows the server fingerprint. Confirm it matches the one the server printed.
2. Prints a command. **Run it on the server as root** (in `/opt/vhk-media-rclone`), then press Enter on the client:

   ```bash
   ./scripts/07-add-client.sh <client-name> rsync '<public key>'
   ```

3. Tests the connection, does the first pull and installs the hourly service.
4. Sets up the remote trigger on the client too. The server command in step 2 already contains the client's webhook values, so the server triggers the client after every sync (cascade).

rsync is the default and recommended. Add `--method rclone` if you prefer rclone.

Deletions are mirrored. A file removed on the server is removed on the client at the next pull.

The client pulls from `10.15.2.30` first. If that fails, it tries the host name `vhk-media-rclone`. The server's host key is pinned for both.

**Why the client does not log in as `vhk` on the server.** On the server, `vhk` owns the data with write access and holds the SharePoint secret. Clients use the read-only account `vhk-mirror` instead. On the client itself, `vhk` is the default user and owns the copy.

### Client without this repository (copy-paste)

For a client where you do not want the repository. Everything as **root**.

On the **client**:

```bash
# 1. User, folder, packages
useradd --create-home --shell /bin/bash --user-group vhk
install -d -o vhk -g vhk -m 750 /home/vhk/vhk-media-rclone /home/vhk/vhk-media-rclone/General
apt-get update && apt-get install -y rsync openssh-client

# 2. Key for this client, print it
runuser -u vhk -- ssh-keygen -q -t ed25519 -N "" -f /home/vhk/.ssh/vhk-media-rclone_ed25519
cat /home/vhk/.ssh/vhk-media-rclone_ed25519.pub
```

On the **server**, with the key printed above:

```bash
cd /opt/vhk-media-rclone
./scripts/07-add-client.sh <client-name> rsync '<public key>'
```

Back on the **client** (set `SERVER` to the server IP or name):

```bash
SERVER=10.15.2.30

# 3. First pull. Answer yes to the fingerprint after checking it matches the server.
runuser -u vhk -- rsync -a --delete \
  -e "ssh -i /home/vhk/.ssh/vhk-media-rclone_ed25519" \
  vhk-mirror@${SERVER}:./ /home/vhk/vhk-media-rclone/General/

# 4. Hourly pull at half past
printf '%s\n' '[Service]' 'Type=oneshot' 'User=vhk' \
  "ExecStart=/usr/bin/rsync -a --delete -e \"ssh -i /home/vhk/.ssh/vhk-media-rclone_ed25519 -o BatchMode=yes\" vhk-mirror@${SERVER}:./ /home/vhk/vhk-media-rclone/General/" \
  > /etc/systemd/system/vhk-client-sync.service
printf '%s\n' '[Timer]' 'OnCalendar=*:30' 'Persistent=true' '[Install]' 'WantedBy=timers.target' \
  > /etc/systemd/system/vhk-client-sync.timer
systemctl daemon-reload && systemctl enable --now vhk-client-sync.timer
```

---

## Day to day

As **root**.

| Task | Server | Client |
|---|---|---|
| Next run | `systemctl list-timers vhk-sync.timer` | `systemctl list-timers vhk-client-sync.timer` |
| Log | `journalctl -u vhk-sync -f` | `journalctl -u vhk-client-sync -f` |
| Run now | `systemctl start vhk-sync` | `systemctl start vhk-client-sync` |
| Trigger details | `./trigger/show-trigger.sh` | `./trigger/show-trigger.sh` |
| Trigger log | `journalctl -t vhk-trigger -f` | `journalctl -t vhk-trigger -f` |
| Verify copy | `./scripts/04-initial-sync.sh --check` | `vhk-client-sync.sh --dry-run` |

Manage clients (on the server):

```bash
./scripts/08-list-remove-client.sh --list
./scripts/08-list-remove-client.sh --remove <client-name>
```

---

## Remote trigger (sync now)

Installed automatically on the server and on every client. A trigger on the **server** starts the SharePoint sync. A trigger on a **client** starts the pull from the server.

```
SSH / webhook / Power Automate ──> touch /var/lib/vhk-trigger/request ──> systemd starts the sync
```

* A sync never runs twice at once. A trigger that arrives during a running sync causes one extra run straight after.
* **Cascade.** When the server's sync finishes, it triggers every client through its webhook, so changes reach the clients within minutes.

Show the URL, token and commands for a machine (as root):

```bash
./trigger/show-trigger.sh
```

### 1. SSH trigger

On the machine that should be triggered, allow a key (as root):

```bash
./trigger/manage-keys.sh --add <name> '<ssh public key>' [--from <ip/cidr>]
./trigger/manage-keys.sh --list
./trigger/manage-keys.sh --remove <name>
```

Trigger it from anywhere with SSH access:

```bash
ssh -i <private key> vhk-trigger@<host>
```

The key can only request a sync. No shell, no files, no forwarding.

### 2. HTTPS webhook

```bash
curl -X POST -k --pinnedpubkey 'sha256//<pin>' -H 'X-Token: <token>' https://<host>:9443/hooks/vhk-sync
```

* Port 9443, TLS with a self-signed certificate. `--pinnedpubkey` checks it is the right machine.
* Wrong or missing token returns 403. Only POST is accepted.
* New token (old stops working): `./trigger/manage-keys.sh --new-token`

### 3. Power Automate (sync when SharePoint changes)

Power Automate runs in Microsoft's cloud, so the server's webhook must be reachable from the internet. Use a **Cloudflare Tunnel** instead of opening a port in the router (as root on the server):

```bash
# Install cloudflared: https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/
cloudflared tunnel login
cloudflared tunnel create vhk-sync
cloudflared tunnel route dns vhk-sync vhk-sync.<your-domain>
```

`/etc/cloudflared/config.yml`:

```yaml
tunnel: vhk-sync
credentials-file: /root/.cloudflared/<tunnel-id>.json
ingress:
  - hostname: vhk-sync.<your-domain>
    path: ^/hooks/vhk-sync$
    service: https://localhost:9443
    originRequest:
      noTLSVerify: true
  - service: http_status:404
```

```bash
cloudflared service install && systemctl enable --now cloudflared
```

Then create the flow at [make.powerautomate.com](https://make.powerautomate.com):

1. **Trigger:** SharePoint "When a file is created or modified (properties only)". Site `https://viiborghk.sharepoint.com/sites/VHKVideoEXT`, library `Documents`.
2. **Action:** HTTP. Method `POST`, URI `https://vhk-sync.<your-domain>/hooks/vhk-sync`, header `X-Token` = the server token from `show-trigger.sh`.
3. Save. Make a second flow with the trigger "When a file is deleted" and the same HTTP action, so deletions also sync straight away.

Notes:

* The HTTP action is a **Premium** connector and needs a Power Automate Premium licence.
* Many uploads at once give many calls. That is fine: they collapse into one sync plus at most one extra run.
* Clients follow automatically through the cascade. They do not need to be reachable from the internet.

---

## Settings

| File | Machine | Controls |
|---|---|---|
| `/etc/vhk-media-rclone/settings.env` | server | SharePoint folder, destination, schedule |
| `/etc/vhk-media-rclone/distribution.env` | server | exported folder, client accounts |
| `/etc/vhk-media-client/client.env` | client | server, method, destination, schedule |
| `/etc/vhk-trigger/trigger.env` | both | SSH trigger and webhook on/off, port, address, allowed network |

Edit with your own editor (e.g. `vi`). Defaults come from `config/` and `client/` in the repository. After editing, apply with `./scripts/05-install-service.sh` (server) or `./install-client.sh --service-only` (client).

---

## Security

* **SharePoint access.** App `vhk-media-rclone` has only `Sites.Selected` with `read` on the VHK Video [EXT] site. `03-configure-rclone.sh` checks that writing is refused.
* **Secret.** Only in `/home/vhk/.config/rclone/rclone.conf` (mode 600). Never commit it. The repository is public.
* **Network.** Client keys, trigger keys and the webhook only accept `10.15.2.0/24` (`ALLOWED_NETWORK`). The webhook also accepts `127.0.0.1` for a Cloudflare Tunnel. If `ufw` is active, the installers open ports 22 and 9443 for that network only.
* **Client access.** Two SSH accounts on the server, no password, no shell, no forwarding.
  * `vhk-mirror` (rsync). Keys forced to `rrsync -ro`, confined to the folder.
  * `vhk-mirror-sftp` (rclone). Chrooted, read-only sftp over a read-only bind mount.
* **Keys.** Stored in `/etc/ssh/vhk-mirror/` and `/etc/ssh/vhk-trigger/`, owned by root. Clients pin the server host key.
* **Trigger.** Account `vhk-trigger` can only touch one file. The webhook runs as that account with systemd hardening, needs a 256-bit token and uses TLS. The server pins each client's certificate for the cascade.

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
| Webhook not reachable | `systemctl status vhk-webhook`, and allow TCP 9443 in the firewall from the LAN. |
| Trigger does nothing | `journalctl -t vhk-trigger -n 20` and `systemctl status vhk-trigger.path` |
| Office files give checksum errors | Server: set `EXTRA_FLAGS="--ignore-checksum --ignore-size"` in settings.env, run `05-install-service.sh`. |

## Uninstall

```bash
./uninstall-server.sh     # server: removes service, keeps user, config and data
./uninstall-client.sh     # client: removes service, keeps user, key and data
```
