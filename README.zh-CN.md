# VPS 初始化与安全加固

[English](./README.md) | **简体中文**

适用于全新 Debian（12/13+）和 Ubuntu（22.04/24.04+）VPS 实例的可复现初始化与安全加固脚本。

## 文件说明

- [`index.html`](./index.html) — 部署在 Cloudflare Pages（`https://vps-bootstrap.pages.dev/?lang=zh-cn`，支持 `?lang=zh-cn` / `?lang=en` 直链切换）的双语项目展示页与交互式命令行生成器。
- [`vps-setup.sh`](./vps-setup.sh) — 主初始化与配置脚本（在 VPS 上以 `root` 或通过 `sudo` 运行；`--dry-run` 演练模式也可由普通用户执行）。
- [`preset/`](./preset) — 预设配置目录（`PRESET_BASE_URL` 保持默认值且脚本同级存在 `./preset/` 时优先本地加载，否则通过 `--preset` 动态获取，例如 [`recommended.conf`](./preset/recommended.conf)）。
- [`lang/`](./lang) — 可选语言包目录（`LANG_BASE_URL` 保持默认值且脚本同级存在 `./lang/` 时优先本地加载，否则通过 `LANG_BASE_URL` 动态获取，例如 [`zh-cn.lang`](./lang/zh-cn.lang)）；默认使用内置英文。
- [`vps.conf.example`](./vps.conf.example) — 用于可复现部署的配置文件模板。
- [`deploy-vps.ps1`](./deploy-vps.ps1) — Windows PowerShell 辅助脚本：统一转换换行符为 LF、上传 `vps-setup.sh`（及可选配置文件）、通过 `ssh -t` 执行脚本（支持交互模式、`-NonInteractive`、`-DryRun`、`-Port`、`-ExtraArgs` 等参数），并在退出时清理本地和远端临时文件。

## 快速开始

在全新 VPS 上以 `root` 身份直接运行：

(Cloudflare)
```bash
bash <(curl -fsSL 'https://vps-bootstrap.pages.dev/vps-setup.sh')
```

(Cloudflare + `recommended` 预设 —— 自动启用推荐加固、调优与在线 IP 时区识别，仅在需要时交互提示管理员密码和缺失的 SSH 公钥；如需中文界面可追加 `--lang zh-cn`)
```bash
bash <(curl -fsSL 'https://vps-bootstrap.pages.dev/vps-setup.sh') --preset recommended
```

(GitHub raw)
```bash
bash <(curl -fsSL 'https://raw.githubusercontent.com/SodaWithoutSparkles/vps-bootstrap/refs/heads/main/vps-setup.sh')
```

如果你当前是以具备 `sudo` 权限的普通用户登录（或希望先查看脚本内容再运行），请先使用 `curl -fsSLO` 下载到本地再通过 `sudo` 执行：

```bash
curl -fsSLO 'https://vps-bootstrap.pages.dev/vps-setup.sh'
sudo bash vps-setup.sh
```

> [!TIP]
> - 建议保留 `curl` 的 `-fsSL` / `-fsSLO` 参数：`-L` 用于跟随 HTTP/CDN 重定向（在使用镜像源或 `http://` 跳转 `https://` 时尤为关键）；`-f` 在 HTTP 错误时直接失败，避免把错误页传给 `bash`；`-sS` 隐藏进度条以免干扰交互提示同时保留错误输出；`-O` 将文件保存为当前目录下的 `vps-setup.sh`。
> - 请勿在普通用户下直接运行 `sudo bash <(curl ...)`：大多数 Linux 发行版的 `sudo` 默认会关闭 `/dev/fd/*` 文件描述符，导致进程替换失效；非 `root` 用户请使用 `curl -fsSLO` 搭配 `sudo bash vps-setup.sh`。

## 快速开始（从 Windows 部署）

### 1. 交互模式（带默认值提示；自动检测 `SUDO_USER` 的 `~/.ssh/authorized_keys` 或 `/root/.ssh/authorized_keys`，缺失时提示粘贴公钥）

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

`vps-setup.sh` 运行时会依次检查 `SUDO_USER` 的 `~/.ssh/authorized_keys`（通过 `sudo` 运行时）和 `/root/.ssh/authorized_keys`。若未检测到有效公钥，会提示你粘贴一条公钥（并在禁用密码登录前通过 `ssh-keygen` 校验格式）。

### 2. 可复用配置文件模式（适合管理多台 VPS）

将 `vps.conf.example` 复制为 `vps.conf`，按需修改默认值后运行：

```powershell
# 以配置文件作为默认值进行交互式确认：
.\deploy-vps.ps1 -TargetHost 203.0.113.10 -Config .\vps.conf

# 全自动无人值守运行（需目标用户或 /root/.ssh/authorized_keys 中已有公钥、配置 SSH_PUBLIC_KEY，或通过 -ExtraArgs 传入 --pubkey）：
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
  --upgrade-tz Asia/Singapore \
  --upgrade-start 04:00 \
  --reboot-time 05:30
```

运行 `bash vps-setup.sh --help`（或搭配 `--lang zh-cn`）可查看全部支持的参数说明。

## 核心可配置特性

- **管理员用户与密码**：根据系统自动识别默认管理员用户名（Debian 为 `debian`，Ubuntu 为 `ubuntu`），也支持通过 `--user` 自定义；支持可选登录密码（交互输入、`--password-file` 或配置文件）以及免密 `NOPASSWD` / 密码验证 `sudo`。
- **无特权 `deploy` 部署用户**：可开关是否创建、自定义用户名，以及选择是否共享 SSH 公钥和/或设置密码。
- **SSH 加固**会自动读取 `SUDO_USER` 或 `/root/.ssh/authorized_keys`（跳过 cloud-init 的 root 拦截提示行），确保已安装 `openssh-server` 并校验公钥，若缺失则提示粘贴，确认有效后才强制启用仅密钥登录（`PasswordAuthentication no`，可配置 `PermitRootLogin` 与 `SSH_PORT`）。同时会对用户公钥及生效的主机公钥进行非阻断检查，针对 `ed25519`、`ecdsa < 384` 及 `rsa < 3072` 输出 NSA `PP-26-4956` 过渡建议提示。标准配置以通配符 Include 开头时，使用 `00-vps-hardening.conf`。其他布局则在开头单独引入 `/etc/ssh/vps-setup-hardening.inc`，保留管理员和服务商配置的原有顺序。脚本通过 `sshd -t` 和 `sshd -T` 校验配置。更改端口时会保留套接字原有的监听地址。如果 SSH 未在指定端口监听，脚本会回滚配置。
  - 通过 `SSH_PQ_KEX` / `--pq-kex` 选择密钥交换策略。默认模式 `disable_unsafe` 从已安装的 OpenSSH 默认算法中排除 SHA-1、`<=2048` 位与 `group-exchange` Diffie-Hellman 以及 256 位曲线（`nistp256`、`curve25519`），保留默认提供的后量子混合算法、`ecdh-sha2-nistp384`、`ecdh-sha2-nistp521` 以及（当 OpenSSH 默认包含时）`diffie-hellman-group16-sha512` / `diffie-hellman-group18-sha512`，并随 OpenSSH 升级采用新的默认配置。仅支持已排除算法的客户端将无法连接。请先在新终端测试登录，再关闭当前会话。

    ```text
    KexAlgorithms -diffie-hellman-group1-sha1,diffie-hellman-group14-sha1,diffie-hellman-group14-sha256,diffie-hellman-group-exchange-sha1,diffie-hellman-group-exchange-sha256,ecdh-sha2-nistp256,curve25519-sha256,curve25519-sha256@libssh.org
    ```

  - `strict` 仅允许脚本识别且服务端支持的后量子混合算法。`prepend` 将这些算法加入主机当时生效的算法列表。脚本通过 `sshd -t` 检测支持情况，不可用时回退到 `ssh -Q kex`。OpenSSH 采用第一个 `KexAlgorithms` 指令，因此脚本生成的策略可能优先于管理员或服务商配置。选择 `off` 可沿用站点已有策略或 OpenSSH 的默认配置。如果保存的初始化配置设为 `SSH_PQ_KEX=prepend`，请将其改为 `disable_unsafe`，或在应用新策略时传入 `--pq-kex disable_unsafe`。
- **基于 IP 的时区自动检测**：支持查询 `https://api.ipapi.is` 与 `http://ip-api.com/json`（交互模式下先征求同意，或通过 `--auto-timezone` 启用），展示检测到的 IP、地理位置与时区并支持确认后应用。
- **防火墙模式选择**：
  - `ufw`：安装并启用 UFW（默认拒绝入站、放行出站，开放 SSH 及 `--ports` 指定的额外端口；省略 `/tcp` 或 `/udp` 的纯端口号会同时放行 TCP 与 UDP）。
  - `nftables-setup`：配置简洁的 IPv4/IPv6 双栈 `/etc/nftables.conf` 规则集（纯端口号同样放行 TCP+UDP；**注意**：配置包含 `flush ruleset`，会清空 Docker 等已有防火墙规则）。
  - `nftables-keep`：跳过 UFW，保持现有 `nftables` 规则不变。
  - `none`：跳过防火墙配置。
- **Fail2ban 防暴力破解**：默认针对 SSH 启用（显式安装 `python3-systemd` 并配置 `backend = systemd`，写入 `/etc/fail2ban/jail.d/99-vps-setup.conf` 以免覆盖自定义的 `/etc/fail2ban/jail.local`，可配置 `bantime`/`findtime`/`maxretry`；在 `nftables-setup` 和 `nftables-keep` 模式下自动配置 `nftables[type=multiport]` 封禁动作；可通过 `--no-fail2ban` 禁用并清理）。
- **常用 CLI 工具**：默认安装 `curl`、`wget`、`nano`、`vim`、`tmux`、`htop`、`git`、`unzip`、`ca-certificates`、`jq`、`rsync` 和 `lsof`（可通过 `--tools` 自定义或 `--no-common-tools` 跳过），并在软件源更新后优先自动安装 `fastfetch`，不可用时降级安装 `neofetch`（可通过 `--no-fetch-tool` 跳过）。
- **无人值守自动更新与维护窗口换算**：支持包含全部更新源（`origin=*`，可通过 `--no-all-origins` 仅保留安全更新）、自动清理旧内核与无用依赖、自动重启（可通过 `--no-reboot-with-users` 在存在活跃会话时跳过重启），并支持将参考维护时间窗口（默认 `Asia/Singapore` / UTC+8 的 `04:00`–`05:30`）自动换算为服务器本地时区（默认 `America/Los_Angeles`），并通过独立辅助脚本（`/usr/local/lib/vps-setup/refresh-reboot-time.sh`）在每次运行前同步夏令时。
- **系统调优**：
  - **网络**：默认启用 TCP BBR 与 `fq_codel`（可通过 `--qdisc fq` 切换为 `fq`），启用默认安全的并发连接 sysctl（`ip_local_port_range=10240 65535` 并自动合并现有保留端口及 `SSH_PORT`/`EXTRA_PORTS` 监听端口至 `ip_local_reserved_ports`、`tcp_tw_reuse=1`、`tcp_syncookies=1`），并根据内存容量（`256M`、`512M`、`1G`、`2G+` 四档）自动配置 TCP 缓冲区及 `somaxconn`、`tcp_max_syn_backlog`、`netdev_max_backlog`、`nf_conntrack_max`，写入 `/etc/sysctl.d/99-zzz-network-tuning.conf` 以避免被云厂商默认 sysctl 覆盖。再次运行时会释放脚本此前添加且已不再需要的预留端口。网络和内存调优会保留当前生效的预留端口，迁移时也会保留旧配置文件中未标记归属的预留端口。
  - **文件描述符上限（可选开启）**：默认关闭（`ENABLE_NOFILE_TUNING="false"`），避免在低内存 VPS 上意外改动 systemd 的 `1024:524288` 默认值；可通过 `--nofile-tuning` 或 `--nofile-limit N`（默认软限制 `65535`、硬限制 `1048576` 且受 `fs.nr_open` 约束）显式写入 `/etc/security/limits.d/99-vps-nofile.conf`。
  - **内存与 Swap**：支持幂等的磁盘 Swap 容量设置（`--swap 2G`，分配前检查磁盘剩余空间、兼容 btrfs `mkswapfile`/`chattr +C`，在容器环境中自动安全跳过），以及通过 `systemd-zram-generator`（支持 `zram-tools` 回退）配置 Fedora 风格的 zram 压缩内存交换，默认算法为 `lz4`、容量为 `min(ram * 1.0, 4096)`（`--zram auto|true|false`、`--zram-fraction 1.0`、`--zram-max 4G`）。`vm.swappiness` 默认为 `auto`（启用 zram 时设为 `60` 并设置 `vm.page-cluster=0`；未启用 zram 时设为 `10`）。
  - **日志与磁盘保护**：限制 `systemd-journald` 占用上限（`SystemMaxUse=50M`、`SystemMaxFileSize=10M`、`RuntimeMaxUse=20M`），为 `logrotate` 开启压缩并对 `btmp`/`wtmp` 增加 `maxsize 10M` 限制，同时限制 APT 下载缓存大小（启用无人值守更新时配置 `APT::Periodic::MaxSize` 并执行 `apt-get clean`）。
  - **时间与 NTP**：保留已运行的 `chrony`（例如 Oracle Cloud 环境），或在裸金属/KVM 虚拟机上启用 `systemd-timesyncd`，无 systemd PID 1 时回退至 `/etc/localtime` 并尊重容器宿主机时钟管理（注：完整服务编排需基于 systemd 的系统）。
- **预设配置（`--preset`、`--preset-base-url`）**：支持从 [`preset/`](./preset)（默认 `PRESET_BASE_URL` 下同级 `./preset/` 本地优先，否则通过 `https://vps-bootstrap.pages.dev/preset/` 获取并自动回退至 GitHub Raw）、本地文件路径或 `https://` URL 加载预设（禁止明文 `http://` 及向 HTTP 的跳转），且可继续被 `--config` 与 CLI 参数覆盖。预设通过 `PRESET_VERSION`（`1.0.0`）进行语义化版本控制：主版本号不匹配时会拒绝加载，次版本号不同且遇到未识别选项时会发出警告并跳过。出于安全考虑，预设文件严禁包含密码配置项（`ADMIN_PASSWORD`、`DEPLOY_PASSWORD`），而本地 `--config` 配置文件仍可正常使用密码字段。注意 `--save-config` 不会写入密码与 `SSH_PUBLIC_KEY`。例如 `--preset recommended`（[`recommended.conf`](./preset/recommended.conf)）会设置 `INTERACTIVE="false"` 并自动开启全部推荐加固、工具安装、BBR、zram、Swap、日志限制及在线 IP 时区检测，仅提示设置管理员密码并在未找到现有密钥时提示粘贴 SSH 公钥（无 TTY 环境可配合 `--non-interactive` 或 `--password-file`；如需中文输出请追加 `--lang zh-cn`）。
- **多语言支持（`--lang`、`--lang-base-url`）**：交互模式下提示选择界面语言（默认内置英文 `en`），`INTERACTIVE="false"` 时（如 `--non-interactive` 或 `--preset recommended`）默认使用 `en`。选择其他语言（例如 `--lang zh-cn`）时，若 `LANG_BASE_URL` 保持默认值且 `vps-setup.sh` 同级存在 `./lang/<lang>.lang`，将直接读取本地语言包；否则优先从 `https://vps-bootstrap.pages.dev/lang/` 通过 HTTPS 下载 `<lang>.lang`（主线路不可用时自动回退至 GitHub Raw；禁止明文 `http://`）并安全解析（不执行任何 Shell 代码），若均不可用则自动回退至英文。可通过覆盖 `LANG_BASE_URL` 使用 GitHub 镜像、自定义 HTTPS CDN 或本地目录。

## 从旧版本升级与迁移指南

如果服务器此前曾运行过早期版本的 `vps-setup.sh`，请参阅[迁移指南（2026-12-06）](./docs/migration_20261206.zh-CN.md)，了解默认值与行为变更（`SSH_PQ_KEX`、Fail2ban `jail.d`、自动更新受管标记、仅限 HTTPS 的预设/语言包、纯端口号同时放行 TCP/UDP）以及升级覆盖与手动回退旧版残留的方法。
