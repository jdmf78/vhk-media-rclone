# vhk-media-rclone

One-way mirror of a SharePoint folder to a Linux server, and from there to client servers.

```
SharePoint ──rclone (hourly)──> SERVER 10.15.2.30 ──rsync over SSH (hourly + on change)──> CLIENTS
```

* The source is always the master. New, changed and deleted files are mirrored exactly.
* Nothing is ever written back. Every step is read-only towards its source.
* Clients never contact Microsoft 365 and never get the client secret.

| | |
|---|---|
| Repository | `/opt/vhk-media-rclone` (never inside `/home/vhk`) |
| Data | `/home/vhk/vhk-media-rclone/General`, owned by `vhk` |
| Server | `10.15.2.30`, fallback host name `vhk-media-rclone` |
| rsync pulls allowed from | `10.15.2.0/24` |
| Remote triggers allowed from | anywhere (token or key) |

## Who runs what

* **root runs everything**: cloning, installing, every script and command in this README. Log in as root first (`su -` or `sudo -i`).
* **`vhk` is the default account everywhere.** It owns the data, the services run as it, and clients pull from the server as `vhk`. You never log in as `vhk` by hand. Every script stops if you are not root.

---

## Getting the repository (server and clients)

Two ways, both as root. The repository goes to `/opt/vhk-media-rclone`.

**HTTPS** (no setup, the repository is public):

```bash
git clone https://github.com/jdmf78/vhk-media-rclone.git /opt/vhk-media-rclone
```

**SSH with a read-only deploy key** (one key per machine):

```bash
ssh-keygen -t ed25519             # press Enter for the defaults (skip if root already has a key)
cat /root/.ssh/id_ed25519.pub
```

In GitHub: repository `jdmf78/vhk-media-rclone`, Settings, Deploy keys, Add deploy key. Paste the key, leave **Allow write access unticked** (read-only). Then:

```bash
git clone git@github.com:jdmf78/vhk-media-rclone.git /opt/vhk-media-rclone
```

GitHub accepts each deploy key in only one place, so every server and client needs its own key. To switch an existing HTTPS clone to SSH: `git -C /opt/vhk-media-rclone remote set-url origin git@github.com:jdmf78/vhk-media-rclone.git`

---

## Server

```bash
apt-get update && apt-get install -y git tmux
# clone to /opt/vhk-media-rclone (HTTPS or SSH, see above)
cd /opt/vhk-media-rclone
tmux
./install-server.sh
```

The installer, in order:

1. creates user `vhk` and the data folder
2. installs rclone and rsync
3. asks for `client_secret:` (paste, hidden), tests that read works and write is refused
4. offers the first sync (full, dry run or skip)
5. installs the hourly sync
6. lets clients pull as `vhk` with read-only rsync (10.15.2.0/24) and prints the **server fingerprint**
7. sets up the remote trigger and prints the webhook URL and token

The same steps one by one: `scripts/01` to `scripts/06`, then `./trigger/setup-trigger.sh --role server`.

## Client

```bash
apt-get update && apt-get install -y git
# clone to /opt/vhk-media-rclone (HTTPS or SSH, see above)
cd /opt/vhk-media-rclone
./install-client.sh
```

The installer creates user `vhk`, then:

1. shows the server fingerprint. Confirm it matches the one from the server installation.
2. prints a command. **Run it on the server as root**, then press Enter on the client.
3. tests the connection, offers the first pull and installs the hourly pull and the remote trigger.

The client pulls from `10.15.2.30` as `vhk` and falls back to the host name `vhk-media-rclone`. On the server, every client key is forced to `rrsync -ro`, so a client can only read the data folder: no shell, no writes, no other files.

---

## Remote trigger (sync now)

Installed on the server and on every client. On the server it starts the SharePoint sync, on a client the pull.

* A sync never runs twice at once. A trigger during a running sync gives one extra run afterwards.
* **Cascade:** after each successful server sync, the server triggers all clients, so they update within minutes.
* Accepted from anywhere. The webhook needs the token, SSH needs an allowed key.

Show URL, token and commands: `./trigger/show-trigger.sh`

**SSH.** Allow a key, then trigger with `ssh -i <key> vhk-trigger@<host>`:

```bash
./trigger/manage-keys.sh --add <name> '<ssh public key>'
./trigger/manage-keys.sh --list
./trigger/manage-keys.sh --remove <name>
```

**Webhook.** Port 9443, self-signed TLS, token in a header. Wrong token gives 403.

```bash
curl -X POST -k --pinnedpubkey 'sha256//<pin>' -H 'X-Token: <token>' https://<host>:9443/hooks/vhk-sync
```

New token: `./trigger/manage-keys.sh --new-token`

### Power Automate (sync when SharePoint changes)

Power Automate runs in Microsoft's cloud, so the server webhook must be reachable from the internet. Use a Cloudflare Tunnel instead of opening a router port. On the server:

```bash
# install cloudflared: https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/downloads/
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

At [make.powerautomate.com](https://make.powerautomate.com):

1. Trigger: SharePoint "When a file is created or modified (properties only)", site `https://viiborghk.sharepoint.com/sites/VHKVideoEXT`, library `Documents`.
2. Action: HTTP, `POST`, `https://vhk-sync.<your-domain>/hooks/vhk-sync`, header `X-Token` = server token.
3. A second flow with "When a file is deleted" and the same action.

The HTTP action needs a Power Automate **Premium** licence. Clients follow through the cascade.

---

## Run a sync manually (as root)

Output appears directly in the terminal. The scripts switch to `vhk` by themselves, and skip if a sync is already running.

| | Server (SharePoint to server) | Client (server to client) |
|---|---|---|
| Sync now | `vhk-sync.sh` | `vhk-client-sync.sh` |
| With live progress | `vhk-sync.sh --progress` | `vhk-client-sync.sh --progress` |
| Show what would change | `vhk-sync.sh --dry-run` | `vhk-client-sync.sh --dry-run` |

`systemctl start vhk-sync` (or `vhk-client-sync`) does the same in the background, with the output in `journalctl`.

## Day to day (as root)

| Task | Server | Client |
|---|---|---|
| Run now | `systemctl start vhk-sync` | `systemctl start vhk-client-sync` |
| Log | `journalctl -u vhk-sync -f` | `journalctl -u vhk-client-sync -f` |
| Next run | `systemctl list-timers 'vhk*'` | `systemctl list-timers 'vhk*'` |
| Verify | `./scripts/04-initial-sync.sh --check` | `vhk-client-sync.sh --dry-run` |
| Trigger log | `journalctl -t vhk-trigger` | `journalctl -t vhk-trigger` |

Clients on the server:

```bash
./scripts/08-list-remove-client.sh --list
./scripts/08-list-remove-client.sh --remove <name>
```

Update to the latest version:

```bash
cd /opt/vhk-media-rclone && git pull
# server
./scripts/05-install-service.sh && ./scripts/06-setup-distribution.sh && ./trigger/setup-trigger.sh --role server
# client
./install-client.sh --service-only && ./trigger/setup-trigger.sh --role client
```

## Settings

Edit with `vi`, then rerun `./scripts/05-install-service.sh` (server) or `./install-client.sh --service-only` (client). Updates never overwrite your values, they only add new settings.

| File | Machine | Controls |
|---|---|---|
| `/etc/vhk-media-rclone/settings.env` | server | SharePoint folder, destination, schedule, transfers |
| `/etc/vhk-media-rclone/distribution.env` | server | exported folder, rsync network |
| `/etc/vhk-media-client/client.env` | client | server IP and host name, destination, schedule |
| `/etc/vhk-trigger/trigger.env` | both | webhook port, address |

## Security

* **SharePoint.** The app has only `Sites.Selected` with `read` on VHK Video [EXT]. The installer checks that writing is refused.
* **Secret.** Only in `/home/vhk/.config/rclone/rclone.conf` (mode 600). Never commit it, the repository is public.
* **rsync.** Clients log in as `vhk` with keys only. Each key is forced to `rrsync -ro` on the data folder and limited to `10.15.2.0/24`. No password, no shell, no forwarding for `vhk` over SSH.
* **Trigger.** Account `vhk-trigger` can only touch one file. Webhook: TLS and a 256-bit token, from anywhere. The server pins each client certificate for the cascade.
* **Keys** live in `/etc/ssh/vhk-clients/` and `/etc/ssh/vhk-trigger/`, owned by root. Clients pin the server host key.
* **Firewall.** The scripts never change the firewall. Open port 22 (rsync, SSH trigger) and 9443 (webhook) yourself if needed.

**Rotate the secret:** create a new one in Entra (App registrations, `vhk-media-rclone`, Certificates & secrets), run `./scripts/03-configure-rclone.sh`, paste it, delete the old one.

## Troubleshooting

| Problem | Fix |
|---|---|
| Server sync auth error | Secret expired. Rotate it. |
| `ls` shows `$'\303\270'` instead of ø | Log in again, or `export LANG=C.UTF-8`. |
| Client `Permission denied (publickey)` | Client not added, or not on 10.15.2.x. `08-list-remove-client.sh --list` |
| Client `Host key verification failed` | Server reinstalled. Check fingerprint, delete `/home/vhk/.ssh/known_hosts_vhk-media-rclone`, rerun `./install-client.sh`. |
| Webhook not reachable | `systemctl status vhk-webhook`, and check that your firewall allows port 9443. |
| Office files give checksum errors | Server: `EXTRA_FLAGS="--ignore-checksum --ignore-size"` in settings.env. |

## Uninstall

```bash
./uninstall-server.sh     # or ./uninstall-client.sh. Keeps users, settings and data.
```
