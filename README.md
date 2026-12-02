# VPS Bootstrap & Hardening

Reproducible setup script for fresh Debian (12/13+) and Ubuntu (22.04/24.04+) VPS instances.

## Files

- [`vps-setup.sh`](./vps-setup.sh) — Main interactive/configurable provisioning script (runs on the VPS as `root` or via `sudo`).
- [`lang/`](./lang) — Optional dynamically-fetched localization packs (e.g. [`zh-cn.lang`](./lang/zh-cn.lang)); defaults to built-in English.
- [`vps.conf.example`](./vps.conf.example) — Template configuration file for repeatable runs.
- [`deploy-vps.ps1`](./deploy-vps.ps1) — Windows PowerShell helper that normalizes line endings, uploads `vps-setup.sh` (and optional config), runs it interactively with `ssh -t`, and cleans up temporary files on exit.

## Quick Start (From Windows)

### 1. Interactive mode (prompts with defaults, detects `/root/.ssh/authorized_keys` or asks you to paste a public key)

```powershell
# Using an IP/hostname + key:
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -User root -KeyPath C:\Users\user\.ssh\id_ed25519

# Or using an SSH config host alias (User/IdentityFile read from ~/.ssh/config):
.\deploy-vps.ps1 -TargetHost my-vps
```

If your fresh VPS only has a `root` password so far (no SSH key installed yet), pass `-User root` and omit `-KeyPath`:

```powershell
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -User root
```

When `vps-setup.sh` runs, it checks `/root/.ssh/authorized_keys`. If no valid public key is found, it prompts you to paste one (and validates it with `ssh-keygen` before disabling password authentication).

### 2. Reusable config mode (for multiple VPSes)

Copy `vps.conf.example` to `vps.conf`, edit your defaults, and run:

```powershell
# Interactive review with your config as defaults:
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -Config .\vps.conf

# Fully unattended (requires key in /root/.ssh/authorized_keys or SSH_PUBLIC_KEY set):
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -Config .\vps.conf -NonInteractive

# Preview resolved plan without making changes:
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -Config .\vps.conf -NonInteractive -DryRun
```

## Direct Execution on the VPS

```bash
sudo bash vps-setup.sh
```

Or with CLI flags:

```bash
sudo bash vps-setup.sh \
  --user debian \
  --nopasswd true \
  --deploy-user deploy \
  --firewall nftables-keep \
  --swap 2G \
  --timezone America/Los_Angeles \
  --upgrade-tz Asia/Tokyo \
  --upgrade-start 04:00 \
  --reboot-time 05:30
```

Run `bash vps-setup.sh --help` for all supported flags.

## Configurable Highlights

- **Admin user & password**: Auto-detects the default admin username from OS (`debian` on Debian, `ubuntu` on Ubuntu) or accepts a custom `--user`, optional login password, and `NOPASSWD` vs password-prompted `sudo`.
- **Non-privileged `deploy` user**: Toggle creation on/off, customize name, choose whether to share the SSH key and/or set a password.
- **SSH key auto-discovery & hardening**: Reads `SUDO_USER`'s or `/root/.ssh/authorized_keys` (skipping cloud-init root blocker lines), validates keys, or prompts you to paste one before enforcing key-only login (`PasswordAuthentication no`, configurable `PermitRootLogin`, configurable `SSH_PORT`). Writes `/etc/ssh/sshd_config.d/00-vps-hardening.conf` (and ensures `Include` precedes directive lines) so provider drop-ins such as `01-*.conf` or `50-cloud-init.conf` cannot shadow it, and verifies via `sshd -T`.
- **IP-based timezone lookup**: Optionally queries `https://api.ipapi.is` and `http://ip-api.com/json` (after asking consent in interactive mode, or via `--auto-timezone`), shows the detected IP, location, and timezone, and lets you confirm before applying.
- **Firewall choice**:
  - `ufw`: Installs and enables UFW (`deny incoming`, `allow outgoing`, SSH + custom `--ports`).
  - `nftables-setup`: Configures a clean IPv4/IPv6 `/etc/nftables.conf` ruleset.
  - `nftables-keep`: Skips UFW and leaves existing `nftables` rules untouched (Fail2ban uses `nftables[type=multiport]`).
  - `none`: Skips firewall setup.
- **Common CLI tools**: Installs `curl`, `wget`, `nano`, `vim`, `tmux`, `htop`, `git`, `unzip`, `ca-certificates`, `jq`, `rsync`, and `lsof` by default (customizable via `--tools` or `--no-common-tools`), plus automatically installs `fastfetch` when available in APT or falls back to `neofetch`.
- **Unattended upgrades & window conversion**: Supports all origins (`origin=*`), automatic cleanup, automatic reboot, and converting a reference maintenance window (default `04:00`–`05:30` `Asia/Tokyo` / UTC+9) into the server's local timezone (default `America/Los_Angeles`).
- **System tuning**:
  - **Network**: TCP BBR with `fq_codel` by default (switchable to `fq` via `--qdisc fq`) and RAM-tiered TCP buffers (`256M`, `512M`, `1G`, `2G+` tiers) written to `/etc/sysctl.d/99-zzz-network-tuning.conf` so cloud provider sysctls don't overwrite them.
  - **Memory & Swap**: Idempotent disk swap sizing (`--swap 2G`, skipped safely in containers) and Fedora-style compressed RAM swap via `systemd-zram-generator` (with `zram-tools` fallback), defaulting to `lz4` and `min(ram * 1.0, 4096)` (`--zram auto|true|false`, `--zram-fraction 1.0`, `--zram-max 4G`). `vm.swappiness` defaults to `auto` (`60` + `vm.page-cluster=0` when zram is active; `10` when only disk/host swap is present).
  - **Log & disk protection**: Caps `systemd-journald` (`SystemMaxUse=50M`, `SystemMaxFileSize=10M`, `RuntimeMaxUse=20M`), enables `logrotate` compression and `maxsize 10M` on `btmp`/`wtmp`, and caps APT download cache size.
  - **Time & NTP**: Preserves active `chrony` (e.g. on Oracle Cloud) or enables `systemd-timesyncd` on bare/KVM systems while respecting container host-managed clocks.
- **Localization (`--lang`, `--lang-base-url`)**: Defaults to built-in English (`en`). Selecting another language (e.g. `--lang zh-cn` or choosing interactively) loads `<LANG_BASE_URL>/<lang>.lang` safely without shell execution, falling back to English if unavailable. Override `LANG_BASE_URL` for GitHub mirrors or custom CDNs.
