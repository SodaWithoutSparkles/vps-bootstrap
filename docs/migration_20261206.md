# Upgrading & Migration Guide (2026-12-06)

**English** | [简体中文](./migration_20261206.zh-CN.md) | [← Back to README](../README.md)

If your VPS was provisioned with an earlier revision of [`vps-setup.sh`](../vps-setup.sh) (for example, when `SSH_PQ_KEX=prepend` was the default, Fail2ban wrote `/etc/fail2ban/jail.local`, or systemd drop-ins lacked `# Managed by vps-setup.sh` markers), use the guide below to bring the host under full current management or cleanly revert legacy leftovers.

## What changed

- **SSH key exchange default (`prepend` → `disable_unsafe`)**: `disable_unsafe` subtracts SHA-1, `<=2048`-bit / `group-exchange` DH, `ecdh-sha2-nistp256`, `curve25519-sha256`, and `curve25519-sha256@libssh.org` from OpenSSH defaults while preserving PQ hybrids plus `ecdh-sha2-nistp384`, `ecdh-sha2-nistp521`, and `diffie-hellman-group16-sha512`/`group18-sha512` (when in defaults). Saved configs from earlier runs (e.g. `/root/vps.conf`) still carry `SSH_PQ_KEX=prepend`.
- **Fail2ban (`jail.local` → `jail.d/99-vps-setup.conf`)**: Managed config now installs `python3-systemd` alongside `fail2ban` and writes `/etc/fail2ban/jail.d/99-vps-setup.conf`. When re-running on an older host whose `/etc/fail2ban/jail.local` begins with `# Managed by vps-setup.sh`, the script moves the old file to `/etc/fail2ban/jail.local.bak.<timestamp>` (preserved rather than deleted in case you added custom jails) and checks both `jail.d/*.conf` (excluding stock `defaults-debian.conf`) and `jail.d/*.local` when disabling.
- **Unattended upgrades & markers**: Writes a standalone DST helper at `/usr/local/lib/vps-setup/refresh-reboot-time.sh` instead of inline `/bin/sh -c` in `apt-daily-upgrade.service.d/override.conf`, and tags `20auto-upgrades`, `99unattended-upgrades-custom`, and all `apt-daily*.d/override.conf` drop-ins with managed markers so `--no-unattended` / `--no-auto-reboot` never deletes admin-written overrides.
- **Presets & language packs**: Plain `http://` URLs and HTTP redirects are rejected (`https://` or local directory required).
- **Bare firewall ports (`--ports 80`)**: Both `ufw` and `nftables-setup` now open bare ports on both TCP and UDP (use `80/tcp` for TCP-only).

## Bring an older server under current coverage

1. If reusing an older saved `/root/vps.conf`, update `SSH_PQ_KEX=prepend` to `SSH_PQ_KEX=disable_unsafe` (or pass `--pq-kex disable_unsafe` on the command line).
2. Re-run `vps-setup.sh` with your saved config or desired flags (if `/etc/fail2ban/jail.local` was previously modified by hand while keeping the `# Managed by vps-setup.sh` header, copy your custom jails back out of `/etc/fail2ban/jail.local.bak.<timestamp>` into `/etc/fail2ban/jail.local` and run `systemctl reload fail2ban`).
3. Re-running with `ENABLE_UNATTENDED="true"` overwrites the older timer/service drop-ins and stamps the managed markers so future `--no-unattended` runs clean them up automatically.

## Manually reverting legacy leftovers

- **Pre-marker unattended upgrades** (if running `--no-unattended` on a box last configured before markers were added):

  ```bash
  sudo rm -f /etc/apt/apt.conf.d/20auto-upgrades \
             /etc/apt/apt.conf.d/99unattended-upgrades-custom \
             /etc/systemd/system/apt-daily.timer.d/override.conf \
             /etc/systemd/system/apt-daily-upgrade.timer.d/override.conf \
             /etc/systemd/system/apt-daily-upgrade.service.d/override.conf \
             /usr/local/lib/vps-setup/refresh-reboot-time.sh
  sudo systemctl daemon-reload
  sudo systemctl disable --now unattended-upgrades
  ```

- **Logrotate edits after `--no-log-limits`**: `--no-log-limits` removes `/etc/systemd/journald.conf.d/99-vps-limit.conf` and restarts `systemd-journald`, but leaves logrotate edits untouched. To revert those manually, re-comment `#compress` in `/etc/logrotate.conf` and remove the `maxsize 10M` line added to `/etc/logrotate.d/btmp` and `/etc/logrotate.d/wtmp`.
- **Legacy sysctl / swap files**: Older `99-bbr.conf` and `99-swappiness.conf` files are removed automatically when tuning or swap setup runs; to remove a previously created disk swapfile completely, run `sudo swapoff /swapfile`, remove the `/swapfile` line from `/etc/fstab`, and delete `/swapfile` (and `/swapfile-extra*` if present).
- **`nftables-keep`**: Installing `fail2ban` with `nftables-keep` installs the `nftables` package (`nftables.service` stays `disabled` by default on Debian/Ubuntu; verify with `systemctl is-enabled nftables` if running a derivative release).
