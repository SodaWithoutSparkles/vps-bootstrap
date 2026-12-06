# VPS Bootstrap & Hardening

**English** | [简体中文](./README.zh-CN.md)

Reproducible setup script for fresh Debian (12/13+) and Ubuntu (22.04/24.04+) VPS instances.

## Files

- [`index.html`](./index.html) — Bilingual showcase landing page and interactive CLI command builder hosted on Cloudflare Pages (`https://vps-bootstrap.pages.dev`, supports `?lang=zh-cn` / `?lang=en`).
- [`vps-setup.sh`](./vps-setup.sh) — Main interactive/configurable provisioning script (runs on the VPS as `root` or via `sudo`; `--dry-run` can also run unprivileged).
- [`preset/`](./preset) — Ready-to-use presets (loaded from local `./preset/` when alongside `vps-setup.sh` under default `PRESET_BASE_URL`, or fetched dynamically via `--preset`, e.g. [`recommended.conf`](./preset/recommended.conf)).
- [`lang/`](./lang) — Optional localization packs (loaded from local `./lang/` when alongside `vps-setup.sh` under default `LANG_BASE_URL`, or fetched dynamically from `LANG_BASE_URL`, e.g. [`zh-cn.lang`](./lang/zh-cn.lang)); defaults to built-in English.
- [`vps.conf.example`](./vps.conf.example) — Template configuration file for repeatable runs.
- [`deploy-vps.ps1`](./deploy-vps.ps1) — Windows PowerShell helper that normalizes line endings, uploads `vps-setup.sh` (and optional config), executes it over `ssh -t` (supporting interactive prompts, `-NonInteractive`, `-DryRun`, `-Port`, `-ExtraArgs`, etc.), and cleans up local and remote temporary files on exit.

## Quick Start

Run from a fresh VPS as `root`:

(Cloudflare)
```bash
bash <(curl -fsSL 'https://vps-bootstrap.pages.dev/vps-setup.sh')
```

(Cloudflare + `recommended` preset — enables recommended hardening/tuning and IP timezone detection, only prompts for admin password and a missing SSH key)
```bash
bash <(curl -fsSL 'https://vps-bootstrap.pages.dev/vps-setup.sh') --preset recommended
```

(GitHub raw)
```bash
bash <(curl -fsSL 'https://raw.githubusercontent.com/SodaWithoutSparkles/vps-bootstrap/refs/heads/main/vps-setup.sh')
```

If you are logged in as a non-root `sudo` user (or want to review the script first), download with `-fsSLO` and run with `sudo`:

```bash
curl -fsSLO 'https://vps-bootstrap.pages.dev/vps-setup.sh'
sudo bash vps-setup.sh
```

> [!TIP]
> - Keep `-fsSL` / `-fsSLO` on `curl`: `-L` follows HTTP/CDN redirects (important for custom mirrors or `http://` → `https://`), `-f` fails cleanly instead of feeding an HTML error page into `bash`, `-sS` suppresses progress meters that interfere with interactive prompts while still showing errors, and `-O` saves `vps-setup.sh` locally.
> - Avoid `sudo bash <(curl ...)`: `sudo` closes `/dev/fd/*` file descriptors before invoking `bash` on most Linux distributions, so use `curl -fsSLO` + `sudo bash vps-setup.sh` when not logged in as `root`.

## Quick Start (From Windows)

### 1. Interactive mode (prompts with defaults, detects `SUDO_USER`'s `~/.ssh/authorized_keys` or `/root/.ssh/authorized_keys`, or asks you to paste a public key)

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

When `vps-setup.sh` runs, it checks `SUDO_USER`'s `~/.ssh/authorized_keys` (when invoked via `sudo`) and `/root/.ssh/authorized_keys`. If no valid public key is found, it prompts you to paste one (and validates it with `ssh-keygen` before disabling password authentication).

### 2. Reusable config mode (for multiple VPSes)

Copy `vps.conf.example` to `vps.conf`, edit your defaults, and run:

```powershell
# Interactive review with your config as defaults:
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -Config .\vps.conf

# Fully unattended (requires an authorized key on the VPS, SSH_PUBLIC_KEY in config, or --pubkey via -ExtraArgs):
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
  --upgrade-tz Asia/Singapore \
  --upgrade-start 04:00 \
  --reboot-time 05:30
```

Run `bash vps-setup.sh --help` for all supported flags.

## Configurable Highlights

- **Admin user & password**: Auto-detects the default admin username from OS (`debian` on Debian, `ubuntu` on Ubuntu) or accepts a custom `--user`, optional login password (via prompt, `--password-file`, or config), and `NOPASSWD` vs password-prompted `sudo`.
- **Non-privileged `deploy` user**: Toggle creation on/off, customize name, choose whether to share the SSH key and/or set a password.
- **SSH key discovery and hardening** starts by checking `SUDO_USER`'s or `/root/.ssh/authorized_keys` (skipping cloud-init root blocker lines). Ensures `openssh-server` is installed, validates the discovered keys or prompts you to paste one before enforcing key-only login (`PasswordAuthentication no`, configurable `PermitRootLogin`, configurable `SSH_PORT`). Also audits user and active server host keys for `ed25519`, `ecdsa < 384`, and `rsa < 3072` with a non-blocking NSA `PP-26-4956` interim-stopgap advisory. Uses `00-vps-hardening.conf` for the standard leading wildcard include. For other layouts it includes `/etc/ssh/vps-setup-hardening.inc` first to preserve the order of site and provider settings. It validates the configuration with `sshd -t` and `sshd -T`, preserves the socket’s configured bind addresses when changing ports, and rolls back if SSH fails to listen on the requested port.
  - `SSH_PQ_KEX` / `--pq-kex` selects the key exchange policy. The default, `disable_unsafe`, subtracts SHA-1, `<=2048`-bit / `group-exchange` Diffie-Hellman, and 256-bit curves (`nistp256` and `curve25519`) from the installed OpenSSH defaults. This keeps default post-quantum hybrids, `ecdh-sha2-nistp384`, `ecdh-sha2-nistp521`, and (where included in OpenSSH defaults) `diffie-hellman-group16-sha512`/`diffie-hellman-group18-sha512` available while following future OpenSSH defaults. Clients supporting only excluded algorithms will fail to connect. Test a new login before closing your current session.

    ```text
    KexAlgorithms -diffie-hellman-group1-sha1,diffie-hellman-group14-sha1,diffie-hellman-group14-sha256,diffie-hellman-group-exchange-sha1,diffie-hellman-group-exchange-sha256,ecdh-sha2-nistp256,curve25519-sha256,curve25519-sha256@libssh.org
    ```

  - `strict` allows only known, supported post-quantum hybrids. `prepend` adds those hybrids to a snapshot of the host's current KEX policy. The script probes the daemon with `sshd -t` and falls back to `ssh -Q kex` when needed. OpenSSH uses the first `KexAlgorithms` directive, so the script's managed policy can take precedence over site or provider settings. Select `off` to defer to the site's existing policy or the installed defaults. If your saved bootstrap config sets `SSH_PQ_KEX=prepend`, change it to `disable_unsafe` or pass `--pq-kex disable_unsafe` when applying the new policy.
- **IP-based timezone lookup**: Optionally queries `https://api.ipapi.is` and `http://ip-api.com/json` (after asking consent in interactive mode, or via `--auto-timezone`), shows the detected IP, location, and timezone, and lets you confirm before applying.
- **Firewall choice**:
  - `ufw`: Installs and enables UFW (`deny incoming`, `allow outgoing`, SSH + custom `--ports`; bare ports like `80` open both TCP and UDP—use `80/tcp` for TCP-only).
  - `nftables-setup`: Configures a clean IPv4/IPv6 `/etc/nftables.conf` ruleset (bare ports open both TCP and UDP to match UFW; **warning:** uses `flush ruleset`, which clears pre-existing rules such as Docker's).
  - `nftables-keep`: Skips UFW and leaves existing `nftables` rules untouched.
  - `none`: Skips firewall setup.
- **Fail2ban**: Enabled by default for SSH (`backend = systemd` with `python3-systemd`, written to `/etc/fail2ban/jail.d/99-vps-setup.conf` without overwriting custom `/etc/fail2ban/jail.local`, configurable `bantime`/`findtime`/`maxretry`, automatically sets `nftables[type=multiport]` banaction for `nftables-setup` and `nftables-keep`; disable via `--no-fail2ban`).
- **Common CLI tools**: Installs `curl`, `wget`, `nano`, `vim`, `tmux`, `htop`, `git`, `unzip`, `ca-certificates`, `jq`, `rsync`, and `lsof` by default (customizable via `--tools` or `--no-common-tools`), plus automatically installs `fastfetch` when available in APT or falls back to `neofetch` (`--no-fetch-tool` to skip).
- **Unattended upgrades & window conversion**: Supports all origins (`origin=*`, or `--no-all-origins` for security updates only), automatic cleanup, automatic reboot (`--no-reboot-with-users` to skip when active sessions exist), and converting a reference maintenance window (default `04:00`–`05:30` `Asia/Singapore` / UTC+8) into the server's local timezone (default `America/Los_Angeles`) with a pre-run DST helper (`/usr/local/lib/vps-setup/refresh-reboot-time.sh`).
- **System tuning**:
  - **Network**: TCP BBR with `fq_codel` by default (switchable to `fq` via `--qdisc fq`), default-safe concurrent-connection sysctls (`ip_local_port_range=10240 65535` with `ip_local_reserved_ports` preserving existing reservations and configured listener ports `SSH_PORT`/`EXTRA_PORTS`, `tcp_tw_reuse=1`, `tcp_syncookies=1`), and RAM-tiered TCP buffers plus `somaxconn`, `tcp_max_syn_backlog`, `netdev_max_backlog`, and `nf_conntrack_max` (`256M`, `512M`, `1G`, `2G+` tiers) written to `/etc/sysctl.d/99-zzz-network-tuning.conf` so cloud provider sysctls don't overwrite them. Reruns release listener reservations the script added. Network and memory tuning preserve live reservations, and migration retains reservations recorded in older untracked drop-ins.
  - **Open-file limits (opt-in)**: Disabled by default (`ENABLE_NOFILE_TUNING="false"`) to leave systemd's `1024:524288` defaults untouched on low-RAM boxes; enable via `--nofile-tuning` or `--nofile-limit N` (default `65535` soft, `1048576` hard clamped to `fs.nr_open`) to write `/etc/security/limits.d/99-vps-nofile.conf`.
  - **Memory & Swap**: Idempotent disk swap sizing (`--swap 2G`, checks free disk space, supports btrfs `mkswapfile`/`chattr +C`, skipped safely in containers) and Fedora-style compressed RAM swap via `systemd-zram-generator` (with `zram-tools` fallback), defaulting to `lz4` and `min(ram * 1.0, 4096)` (`--zram auto|true|false`, `--zram-fraction 1.0`, `--zram-max 4G`). `vm.swappiness` defaults to `auto` (`60` + `vm.page-cluster=0` when zram is active; `10` when zram is inactive).
  - **Log & disk protection**: Caps `systemd-journald` (`SystemMaxUse=50M`, `SystemMaxFileSize=10M`, `RuntimeMaxUse=20M`), enables `logrotate` compression and `maxsize 10M` on `btmp`/`wtmp`, and caps APT download cache size (`APT::Periodic::MaxSize` when unattended upgrades are enabled, plus `apt-get clean`).
  - **Time & NTP**: Preserves active `chrony` (e.g. on Oracle Cloud) or enables `systemd-timesyncd` on bare/KVM systems while falling back to `/etc/localtime` if `timedatectl` is unavailable without systemd PID 1 (note: a systemd host is required for full service management).
- **Presets (`--preset`, `--preset-base-url`)**: Load curated defaults from [`preset/`](./preset) (local `./preset/` when present under the default `PRESET_BASE_URL`, `https://vps-bootstrap.pages.dev/preset/` primary, or GitHub Raw fallback), a file path, or an `https://` URL (plain `http://` and HTTP redirects are rejected)—overridable by `--config` and CLI flags. Presets are semantically versioned via `PRESET_VERSION` (`1.0.0`): incompatible major versions are rejected, while differing minor versions warn on and skip unrecognized options. For security, preset files reject password entries (`ADMIN_PASSWORD`, `DEPLOY_PASSWORD`), while local `--config` files continue to accept them. Note that `--save-config` omits passwords and `SSH_PUBLIC_KEY`. For example, `--preset recommended` ([`recommended.conf`](./preset/recommended.conf)) sets `INTERACTIVE="false"` and enables all recommended hardening, tools, BBR, zram, swap, log limits, and online IP timezone detection while only prompting for the admin user's password and (if none is found) an SSH public key (add `--non-interactive` or `--password-file` for headless runs, and `--lang zh-cn` for localized output).
- **Localization (`--lang`, `--lang-base-url`)**: Prompts to choose a language interactively (defaulting to built-in English `en`) and defaults to `en` when `INTERACTIVE="false"` (e.g. `--non-interactive` or `--preset recommended`). Selecting another language (e.g. `--lang zh-cn`) loads `<lang>.lang` from a local `./lang/` directory beside `vps-setup.sh` when using the default `LANG_BASE_URL`, or fetches `<LANG_BASE_URL>/<lang>.lang` over `https://` from `https://vps-bootstrap.pages.dev/lang/` (falling back to GitHub Raw if unavailable; plain `http://` is disallowed) and parses it safely without shell execution, falling back to English if unavailable. Override `LANG_BASE_URL` for GitHub mirrors, custom HTTPS CDNs, or a local directory.

## Upgrading & Migration Guide

If your VPS was provisioned with an earlier revision of `vps-setup.sh`, see the [Migration Guide (2026-12-06)](./docs/migration_20261206.md) for breaking/default changes (`SSH_PQ_KEX`, Fail2ban `jail.d`, unattended-upgrade markers, HTTPS-only presets/lang packs, bare UDP/TCP ports) and steps to bring older hosts under current coverage or manually revert legacy leftovers.
