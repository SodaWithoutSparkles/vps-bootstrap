# VPS 初始化与安全加固

[English](./README.md) | **简体中文**

适用于全新 Debian（12/13+）和 Ubuntu（22.04/24.04+）VPS 实例的可复现初始化与安全加固脚本。

## 文件说明

- [`index.html`](./index.html) — 部署在 Cloudflare Pages（`https://vps-bootstrap.pages.dev`）的项目展示页与交互式命令行生成器。
- [`vps-setup.sh`](./vps-setup.sh) — 主初始化与配置脚本（在 VPS 上以 `root` 或通过 `sudo` 运行；`--dry-run` 演练模式也可由普通用户执行）。
- [`lang/`](./lang) — 可选语言包目录（若脚本同级存在 `./lang/` 则优先本地加载，否则通过 `LANG_BASE_URL` 动态获取，例如 [`zh-cn.lang`](./lang/zh-cn.lang)）；默认使用内置英文。
- [`vps.conf.example`](./vps.conf.example) — 用于可复现部署的配置文件模板。
- [`deploy-vps.ps1`](./deploy-vps.ps1) — Windows PowerShell 辅助脚本：统一转换换行符为 LF、上传 `vps-setup.sh`（及可选配置文件）、通过 `ssh -t` 执行脚本（支持交互模式、`-NonInteractive`、`-DryRun`、`-Port`、`-ExtraArgs` 等参数），并在退出时清理本地和远端临时文件。

## 快速开始

在全新 VPS 上以 `root` 身份直接运行：

(Cloudflare)
```bash
bash <(curl -fsSL 'https://vps-bootstrap.pages.dev/vps-setup.sh')
```

(GitHub raw)
```bash
bash <(curl -fsSL 'https://raw.githubusercontent.com/SodaWithoutSparkles/vps-bootstrap/refs/heads/main/vps-setup.sh')
```

## 快速开始（从 Windows 部署）

### 1. 交互模式（带默认值提示；自动检测 `/root/.ssh/authorized_keys`，缺失时提示粘贴公钥）

```powershell
# 使用 IP/主机名 + SSH 私钥：
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -User root -KeyPath C:\Users\user\.ssh\id_ed25519

# 或使用 ~/.ssh/config 中配置的主机别名（自动读取 User/IdentityFile）：
.\deploy-vps.ps1 -TargetHost my-vps
```

如果新购 VPS 目前仅有 `root` 密码（尚未配置 SSH 密钥），请传入 `-User root` 并省略 `-KeyPath`：

```powershell
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -User root
```

`vps-setup.sh` 运行时会检查 `/root/.ssh/authorized_keys`。若未检测到有效公钥，会提示你粘贴一条公钥（并在禁用密码登录前通过 `ssh-keygen` 校验格式）。

### 2. 可复用配置文件模式（适合管理多台 VPS）

将 `vps.conf.example` 复制为 `vps.conf`，按需修改默认值后运行：

```powershell
# 以配置文件作为默认值进行交互式确认：
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -Config .\vps.conf

# 全自动无人值守运行（需提前在 /root/.ssh/authorized_keys 中有公钥或设置 SSH_PUBLIC_KEY）：
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -Config .\vps.conf -NonInteractive

# Dry-run 演练模式（仅输出解析后的配置计划，不做任何系统更改）：
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -Config .\vps.conf -NonInteractive -DryRun
```

## 在 VPS 本地直接运行

```bash
sudo bash vps-setup.sh
```

或搭配命令行参数运行：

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

运行 `bash vps-setup.sh --help`（或搭配 `--lang zh-cn`）可查看全部支持的参数说明。

## 核心可配置特性

- **管理员用户与密码**：根据系统自动识别默认管理员用户名（Debian 为 `debian`，Ubuntu 为 `ubuntu`），也支持通过 `--user` 自定义；支持可选登录密码（交互输入、`--password-file` 或配置文件）以及免密 `NOPASSWD` / 密码验证 `sudo`。
- **无特权 `deploy` 部署用户**：可开关是否创建、自定义用户名，以及选择是否共享 SSH 公钥和/或设置密码。
- **SSH 公钥自动发现与加固**：自动读取 `SUDO_USER` 或 `/root/.ssh/authorized_keys`（跳过 cloud-init 的 root 拦截提示行）并校验公钥，若缺失则提示粘贴，确认有效后才强制启用仅密钥登录（`PasswordAuthentication no`，可配置 `PermitRootLogin` 与 `SSH_PORT`）。配置写入 `/etc/ssh/sshd_config.d/00-vps-hardening.conf`（并确保 `/etc/ssh/sshd_config` 中的 `Include` 位于指令行之前），防止 `01-*.conf` 或 `50-cloud-init.conf` 等服务商配置覆盖；若系统启用了 `ssh.socket` 则同步更新端口覆盖配置，并通过 `sshd -t` / `sshd -T` 验证实际生效策略。
- **基于 IP 的时区自动检测**：支持查询 `https://api.ipapi.is` 与 `http://ip-api.com/json`（交互模式下先征求同意，或通过 `--auto-timezone` 启用），展示检测到的 IP、地理位置与时区并支持确认后应用。
- **防火墙模式选择**：
  - `ufw`：安装并启用 UFW（默认拒绝入站、放行出站，开放 SSH 及 `--ports` 指定的额外端口）。
  - `nftables-setup`：配置简洁的 IPv4/IPv6 双栈 `/etc/nftables.conf` 规则集。
  - `nftables-keep`：跳过 UFW，保持现有 `nftables` 规则不变。
  - `none`：跳过防火墙配置。
- **Fail2ban 防暴力破解**：默认针对 SSH 启用（`backend = systemd`，可配置 `bantime`/`findtime`/`maxretry`；在 `nftables-setup` 和 `nftables-keep` 模式下自动配置 `nftables[type=multiport]` 封禁动作；可通过 `--no-fail2ban` 禁用）。
- **常用 CLI 工具**：默认安装 `curl`、`wget`、`nano`、`vim`、`tmux`、`htop`、`git`、`unzip`、`ca-certificates`、`jq`、`rsync` 和 `lsof`（可通过 `--tools` 自定义或 `--no-common-tools` 跳过），并在软件源更新后优先自动安装 `fastfetch`，不可用时降级安装 `neofetch`（可通过 `--no-fetch-tool` 跳过）。
- **无人值守自动更新与维护窗口换算**：支持包含全部更新源（`origin=*`）、自动清理旧内核与无用依赖、自动重启，并支持将参考维护时间窗口（默认 `Asia/Tokyo` / UTC+9 的 `04:00`–`05:30`）自动换算为服务器本地时区（默认 `America/Los_Angeles`）。
- **系统调优**：
  - **网络**：默认启用 TCP BBR 与 `fq_codel`（可通过 `--qdisc fq` 切换为 `fq`），并根据内存容量（`256M`、`512M`、`1G`、`2G+` 四档）自动配置 TCP 缓冲区，写入 `/etc/sysctl.d/99-zzz-network-tuning.conf` 以避免被云厂商默认 sysctl 覆盖。
  - **内存与 Swap**：支持幂等的磁盘 Swap 容量设置（`--swap 2G`，在容器环境中自动安全跳过），以及通过 `systemd-zram-generator`（支持 `zram-tools` 回退）配置 Fedora 风格的 zram 压缩内存交换，默认算法为 `lz4`、容量为 `min(ram * 1.0, 4096)`（`--zram auto|true|false`、`--zram-fraction 1.0`、`--zram-max 4G`）。`vm.swappiness` 默认为 `auto`（启用 zram 时设为 `60` 并设置 `vm.page-cluster=0`；未启用 zram 时设为 `10`）。
  - **日志与磁盘保护**：限制 `systemd-journald` 占用上限（`SystemMaxUse=50M`、`SystemMaxFileSize=10M`、`RuntimeMaxUse=20M`），为 `logrotate` 开启压缩并对 `btmp`/`wtmp` 增加 `maxsize 10M` 限制，同时限制 APT 下载缓存大小（启用无人值守更新时配置 `APT::Periodic::MaxSize` 并执行 `apt-get clean`）。
  - **时间与 NTP**：保留已运行的 `chrony`（例如 Oracle Cloud 环境），或在裸金属/KVM 虚拟机上启用 `systemd-timesyncd`，并在容器环境中尊重宿主机时钟管理。
- **多语言支持（`--lang`、`--lang-base-url`）**：交互模式下提示选择界面语言（默认内置英文 `en`），`--non-interactive` 模式默认使用 `en`。选择其他语言（例如 `--lang zh-cn`）时，若 `LANG_BASE_URL` 保持默认值且 `vps-setup.sh` 同级存在 `./lang/<lang>.lang`，将直接读取本地语言包；否则优先从 `https://vps-bootstrap.pages.dev/lang/` 下载 `<lang>.lang`（主线路不可用时自动回退至 GitHub Raw）并安全解析（不执行任何 Shell 代码），若均不可用则自动回退至英文。可通过覆盖 `LANG_BASE_URL` 使用 GitHub 镜像、自定义 CDN 或本地目录。
