# 从旧版本升级与迁移指南（2026-12-06）

[English](./migration_20261206.md) | **简体中文** | [← 返回 README](../README.zh-CN.md)

如果服务器此前曾运行过早期版本的 [`vps-setup.sh`](../vps-setup.sh)（例如默认 `SSH_PQ_KEX=prepend`、Fail2ban 写入 `/etc/fail2ban/jail.local`，或早期的 systemd drop-in 未带 `# Managed by vps-setup.sh` 标记），可按以下步骤覆盖升级或彻底清理旧版残留。

## 主要变更说明

- **SSH 密钥交换默认策略（`prepend` → `disable_unsafe`）**：`disable_unsafe` 从 OpenSSH 默认列表中排除 SHA-1、`<=2048` 位与 `group-exchange` DH、`ecdh-sha2-nistp256`、`curve25519-sha256` 与 `curve25519-sha256@libssh.org`，同时保留后量子混合算法以及 `ecdh-sha2-nistp384`、`ecdh-sha2-nistp521` 和（当默认包含时的）`diffie-hellman-group16-sha512`/`group18-sha512`。早期保存的 `/root/vps.conf` 中仍记录为 `SSH_PQ_KEX=prepend`。
- **Fail2ban（`jail.local` → `jail.d/99-vps-setup.conf`）**：现在会显式安装 `python3-systemd` 并写入 `/etc/fail2ban/jail.d/99-vps-setup.conf`。在旧版机器上重跑时，若检测到带 `# Managed by vps-setup.sh` 标记的 `/etc/fail2ban/jail.local`，脚本会将其迁移备份为 `/etc/fail2ban/jail.local.bak.<时间戳>`（保留备份以免丢失手工补充的规则），且禁用时同时检查 `jail.d/*.conf`（排除系统自带的 `defaults-debian.conf`）与 `jail.d/*.local`。
- **无人值守更新与受管标记**：将夏令时自动更新时间逻辑拆分为独立脚本 `/usr/local/lib/vps-setup/refresh-reboot-time.sh`（不再把内联命令塞进 `override.conf`），并为 `20auto-upgrades`、`99unattended-upgrades-custom` 与所有 `apt-daily*.d/override.conf` 添加受管标记，避免 `--no-unattended` / `--no-auto-reboot` 误删管理员自定义文件。
- **预设与语言包下载**：已禁用明文 `http://` 及向 HTTP 的跳转，仅允许 `https://` 或本地目录。
- **防火墙纯端口号（`--ports 80`）**：`ufw` 与 `nftables-setup` 现在一致对未写 `/tcp` 或 `/udp` 的纯端口号同时放行 TCP 与 UDP（仅开放 TCP 请写 `80/tcp`）。

## 让旧版已部署机器重新受新版覆盖管理

1. 若复用早期保存的 `/root/vps.conf`，请将其中的 `SSH_PQ_KEX=prepend` 改为 `SSH_PQ_KEX=disable_unsafe`（或在重跑时追加 `--pq-kex disable_unsafe`）。
2. 使用配置文件或所需参数重新执行 `vps-setup.sh`（如果此前在带 `# Managed by vps-setup.sh` 头的 `/etc/fail2ban/jail.local` 中追加过自定义规则，重跑后可从保留的 `/etc/fail2ban/jail.local.bak.<时间戳>` 中取回并放回 `/etc/fail2ban/jail.local`，再执行 `systemctl reload fail2ban`）。
3. 在开启 `ENABLE_UNATTENDED="true"` 的情况下重跑一次即可覆盖旧版定时器/服务 drop-in 并补全受管标记，后续使用 `--no-unattended` 即可自动清理。

## 手动回退旧版残留项

- **未带受管标记的旧版自动更新配置**（如果在未升级补全标记的机器上直接运行 `--no-unattended`）：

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

- **禁用日志限制（`--no-log-limits`）后的 logrotate 改动**：`--no-log-limits` 会移除 `/etc/systemd/journald.conf.d/99-vps-limit.conf` 并重启 `systemd-journald`，但不会自动还原 logrotate 修改；如需完全回退，可手动将 `/etc/logrotate.conf` 的 `compress` 改回 `#compress`，并删去 `/etc/logrotate.d/btmp` 与 `/etc/logrotate.d/wtmp` 中新增的 `maxsize 10M`。
- **旧版 sysctl 与 Swap 文件**：重跑调优或 Swap 步骤时会自动清理旧版 `99-bbr.conf` 和 `99-swappiness.conf`；若需彻底移除此前创建的磁盘 swapfile，请执行 `sudo swapoff /swapfile`，从 `/etc/fstab` 删除 `/swapfile` 对应行，再删除 `/swapfile`（以及可能存在的 `/swapfile-extra*`）。
- **`nftables-keep` 模式**：搭配 Fail2ban 时会安装 `nftables` 软件包（在 Debian/Ubuntu 上 `nftables.service` 默认保持 `disabled`；如使用其他衍生版，可执行 `systemctl is-enabled nftables` 复核）。
