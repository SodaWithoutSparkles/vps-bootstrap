#!/usr/bin/env bash
# Reproducible Debian / Ubuntu VPS bootstrap & hardening script.
# Supports interactive prompts, CLI flags, and config files (--config).

set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${PATH:-}"

# ==============================================================================
# Default Configuration (override via config file, env vars, or CLI flags)
# ==============================================================================
ADMIN_USER="${ADMIN_USER:-}" # empty = auto-detect ("debian" on Debian, "ubuntu" on Ubuntu)
ADMIN_PASSWORD="${ADMIN_PASSWORD:-}"
ADMIN_NOPASSWD="${ADMIN_NOPASSWD:-true}"

CREATE_DEPLOY_USER="${CREATE_DEPLOY_USER:-true}"
DEPLOY_USER="${DEPLOY_USER:-deploy}"
DEPLOY_PASSWORD="${DEPLOY_PASSWORD:-}"
DEPLOY_SHARE_SSH_KEY="${DEPLOY_SHARE_SSH_KEY:-true}"

SSH_PUBLIC_KEY="${SSH_PUBLIC_KEY:-}"
SSH_PORT="${SSH_PORT:-22}"
DISABLE_PASSWORD_AUTH="${DISABLE_PASSWORD_AUTH:-true}"
PERMIT_ROOT_LOGIN="${PERMIT_ROOT_LOGIN:-no}" # no | prohibit-password | yes
SSH_PQ_KEX="${SSH_PQ_KEX:-disable_unsafe}" # disable_unsafe | prepend | strict | off

FIREWALL_MODE="${FIREWALL_MODE:-ufw}" # ufw | nftables-setup | nftables-keep | none
EXTRA_PORTS="${EXTRA_PORTS:-}"       # comma-separated, e.g. "80/tcp,443/tcp"

ENABLE_FAIL2BAN="${ENABLE_FAIL2BAN:-true}"
FAIL2BAN_BANTIME="${FAIL2BAN_BANTIME:-1h}"
FAIL2BAN_FINDTIME="${FAIL2BAN_FINDTIME:-10m}"
FAIL2BAN_MAXRETRY="${FAIL2BAN_MAXRETRY:-5}"

RUN_APT_UPGRADE="${RUN_APT_UPGRADE:-true}"
APT_DIST_UPGRADE="${APT_DIST_UPGRADE:-false}"
INSTALL_COMMON_TOOLS="${INSTALL_COMMON_TOOLS:-true}"
COMMON_TOOLS="${COMMON_TOOLS:-curl wget nano vim tmux htop git unzip ca-certificates jq rsync lsof}"
INSTALL_FETCH_TOOL="${INSTALL_FETCH_TOOL:-true}" # prefers fastfetch, falls back to neofetch
ENABLE_UNATTENDED="${ENABLE_UNATTENDED:-true}"
UNATTENDED_ALL_ORIGINS="${UNATTENDED_ALL_ORIGINS:-true}"
UNATTENDED_AUTO_REBOOT="${UNATTENDED_AUTO_REBOOT:-true}"
UNATTENDED_REBOOT_WITH_USERS="${UNATTENDED_REBOOT_WITH_USERS:-true}"

UPGRADE_WINDOW_TZ="${UPGRADE_WINDOW_TZ:-Asia/Singapore}" # UTC+8 (no DST), or "local"
UPGRADE_START_HHMM="${UPGRADE_START_HHMM:-04:00}"
UPGRADE_RANDOM_MIN="${UPGRADE_RANDOM_MIN:-60}"
REBOOT_HHMM="${REBOOT_HHMM:-05:30}"

ENABLE_BBR="${ENABLE_BBR:-true}"
QDISC_ALGO="${QDISC_ALGO:-fq_codel}"           # fq_codel | fq
ENABLE_TCP_BUFFER_TUNING="${ENABLE_TCP_BUFFER_TUNING:-true}"
ENABLE_NOFILE_TUNING="${ENABLE_NOFILE_TUNING:-false}"
NOFILE_LIMIT="${NOFILE_LIMIT:-65535}"
SWAP_SIZE="${SWAP_SIZE:-2G}"                   # target total swap (e.g. 2G, 2048M, 0 to skip)
SWAPPINESS="${SWAPPINESS:-auto}"               # auto (60 w/ zram, 10 w/o) | 0-200 | default
ENABLE_ZRAM="${ENABLE_ZRAM:-auto}"             # auto (VMs w/ zram module) | true | false
ZRAM_FRACTION="${ZRAM_FRACTION:-1.0}"          # Fedora-style RAM fraction (e.g. 1.0, 0.5)
ZRAM_MAX_SIZE="${ZRAM_MAX_SIZE:-4G}"           # Max zram size cap (e.g. 4G, 4096M, 0=uncapped)
ZRAM_ALGO="${ZRAM_ALGO:-lz4}"
ENABLE_LOG_LIMITS="${ENABLE_LOG_LIMITS:-true}" # cap journald + harden logrotate
JOURNAL_MAX_USE="${JOURNAL_MAX_USE:-50M}"
JOURNAL_MAX_FILE="${JOURNAL_MAX_FILE:-10M}"
JOURNAL_RUNTIME_MAX="${JOURNAL_RUNTIME_MAX:-20M}"

TIMEZONE="${TIMEZONE:-America/Los_Angeles}"
AUTO_TIMEZONE="${AUTO_TIMEZONE:-ask}" # ask | true | false
ENABLE_NTP="${ENABLE_NTP:-true}"

INTERACTIVE="${INTERACTIVE:-true}"
PROMPT_ADMIN_PASSWORD="${PROMPT_ADMIN_PASSWORD:-false}"
PROMPT_MISSING_SSH_KEY="${PROMPT_MISSING_SSH_KEY:-false}"
DRY_RUN="${DRY_RUN:-false}"
CONFIG_FILE="${CONFIG_FILE:-}"
SAVE_CONFIG_PATH="${SAVE_CONFIG_PATH:-}"

PRESET_NAME="${PRESET_NAME:-}"
PRESET_SCHEMA_VERSION="1.0.0"
DEFAULT_PRESET_BASE_URL="https://vps-bootstrap.pages.dev/preset/"
FALLBACK_PRESET_BASE_URL="https://raw.githubusercontent.com/SodaWithoutSparkles/vps-bootstrap/main/preset/"
PRESET_BASE_URL="${PRESET_BASE_URL:-$DEFAULT_PRESET_BASE_URL}"

UI_LANG="${UI_LANG:-}"
DEFAULT_LANG_BASE_URL="https://vps-bootstrap.pages.dev/lang/"
FALLBACK_LANG_BASE_URL="https://raw.githubusercontent.com/SodaWithoutSparkles/vps-bootstrap/main/lang/"
LANG_BASE_URL="${LANG_BASE_URL:-$DEFAULT_LANG_BASE_URL}"

RESOLVED_SSH_KEYS=""
REF_DAILY_HHMM=""
LOCAL_UPGRADE_HHMM=""
LOCAL_REBOOT_HHMM=""
LOADED_UI_LANG=""
LOADED_LANG_BASE=""
LOADED_LANG_SOURCE=""
LOADED_PRESET_SOURCE=""
LOADED_PRESET_VERSION=""
declare -A L10N=()

# ==============================================================================
# Logging & Utility Helpers
# ==============================================================================
if [[ -t 1 ]]; then
  C_BLUE='\033[1;34m'
  C_GREEN='\033[1;32m'
  C_YELLOW='\033[1;33m'
  C_RED='\033[1;31m'
  C_BOLD='\033[1m'
  C_RESET='\033[0m'
else
  C_BLUE='' C_GREEN='' C_YELLOW='' C_RED='' C_BOLD='' C_RESET=''
fi

info()  { printf "${C_BLUE}[INFO]${C_RESET} %s\n" "$*"; }
ok()    { printf "${C_GREEN}[OK]${C_RESET} %s\n" "$*"; }
warn()  { printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$*" >&2; }
die()   { printf "${C_RED}[ERROR]${C_RESET} %s\n" "$*" >&2; exit 1; }
step()  { printf "\n${C_BOLD}=== %s ===${C_RESET}\n" "$*"; }

fmt_msg() {
  local _fm_out="$1" _fm_key="$2" _fm_tpl="$3"
  shift 3
  _fm_tpl="${L10N[$_fm_key]:-$_fm_tpl}"
  if (( $# == 0 )) || [[ "$_fm_tpl" != *'{'* ]]; then
    printf -v "$_fm_out" '%s' "$_fm_tpl"
    return 0
  fi
  local -a _fm_args=("$@")
  local _fm_res="" _fm_head _fm_idx
  while [[ "$_fm_tpl" == *'{'* ]]; do
    _fm_head="${_fm_tpl%%\{*}"
    _fm_res+="$_fm_head"
    _fm_tpl="${_fm_tpl:${#_fm_head}}"
    if [[ "$_fm_tpl" =~ ^\{([1-9][0-9]*)\} ]]; then
      _fm_idx="${BASH_REMATCH[1]}"
      _fm_tpl="${_fm_tpl:${#BASH_REMATCH[0]}}"
      if (( _fm_idx <= ${#_fm_args[@]} )); then
        _fm_res+="${_fm_args[$((_fm_idx - 1))]}"
      else
        _fm_res+="{${_fm_idx}}"
      fi
    else
      _fm_res+="{"
      _fm_tpl="${_fm_tpl:1}"
    fi
  done
  _fm_res+="$_fm_tpl"
  printf -v "$_fm_out" '%s' "$_fm_res"
}

info_t() { local _msg; fmt_msg _msg "$@"; info "$_msg"; }
ok_t()   { local _msg; fmt_msg _msg "$@"; ok "$_msg"; }
warn_t() { local _msg; fmt_msg _msg "$@"; warn "$_msg"; }
die_t()  { local _msg; fmt_msg _msg "$@"; die "$_msg"; }
step_t() { local _msg; fmt_msg _msg "$@"; step "$_msg"; }
echo_t() { local _msg; fmt_msg _msg "$@"; printf '%s\n' "$_msg"; }

normalize_bool() {
  local val="${1,,}"
  case "$val" in
    true|t|yes|y|1|on)  echo "true" ;;
    false|f|no|n|0|off) echo "false" ;;
    *) return 1 ;;
  esac
}

validate_username() {
  local name="$1"
  [[ "$name" =~ ^[a-z_][a-z0-9_-]{0,31}$ ]] && [[ "$name" != "root" ]]
}

validate_port() {
  local p="$1"
  [[ "$p" =~ ^[1-9][0-9]*$ ]] && (( p >= 1 && p <= 65535 ))
}

validate_port_spec() {
  local spec="$1" mode="${2:-ufw}"
  if [[ "$spec" =~ ^([0-9]+)/(tcp|udp)$ ]]; then
    validate_port "${BASH_REMATCH[1]}"
  elif [[ "$spec" =~ ^([0-9]+)$ ]]; then
    validate_port "${BASH_REMATCH[1]}"
  elif [[ "$mode" == "ufw" && "$spec" =~ ^([0-9]+):([0-9]+)/(tcp|udp)$ ]]; then
    local start="${BASH_REMATCH[1]}" end="${BASH_REMATCH[2]}"
    validate_port "$start" && validate_port "$end" && (( start < end ))
  else
    return 1
  fi
}

parse_extra_ports() {
  local _pep_str="$1" _pep_mode="${2:-ufw}"
  local -n _pep_out="$3"
  _pep_out=()
  [[ -z "$_pep_str" ]] && return 0
  [[ "$_pep_str" != *$'\n'* ]] || return 1

  local -a _pep_raw=()
  local _pep_item
  IFS=',' read -ra _pep_raw <<< "$_pep_str"
  for _pep_item in "${_pep_raw[@]}"; do
    _pep_item="${_pep_item//[[:space:]]/}"
    [[ -z "$_pep_item" ]] && continue
    validate_port_spec "$_pep_item" "$_pep_mode" || return 1
    _pep_out+=("$_pep_item")
  done
}

validate_fail2ban_duration() {
  local val="$1" allow_perm="${2:-false}"
  [[ -n "$val" && "$val" != *$'\n'* ]] || return 1
  if [[ "$allow_perm" == "true" && "$val" == "-1" ]]; then
    return 0
  fi
  [[ "$val" =~ [1-9] ]] || return 1
  if [[ "$val" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    return 0
  fi
  local unit_re='(s|sec|secs|second|seconds|m|min|mins|minute|minutes|h|hr|hrs|hour|hours|d|da|day|days|w|ww|week|weeks|mo|mon|month|months|y|yr|yrs|year|years)'
  local full_re="^([0-9]+([.][0-9]+)?${unit_re})([[:space:]]*[0-9]+([.][0-9]+)?${unit_re})*$"
  [[ "$val" =~ $full_re ]]
}

validate_fail2ban_maxretry() {
  [[ "$1" =~ ^[1-9][0-9]*$ ]]
}

validate_hhmm() {
  [[ "$1" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]]
}

validate_nofile_limit() {
  [[ "$1" =~ ^[1-9][0-9]{3,7}$ ]] && (( 10#$1 >= 1024 && 10#$1 <= 10485760 ))
}

validate_journal_size() {
  local val="$1"
  [[ -n "$val" && "$val" != *$'\n'* ]] || return 1
  [[ "$val" =~ ^[1-9][0-9]*([.][0-9]+)?([KMGTkmgt][Bb]?|[Bb])?$ ]]
}

has_systemd_pid1() {
  [[ -d /run/systemd/system ]]
}

user_has_usable_password() {
  local user="$1"
  id "$user" >/dev/null 2>&1 || return 1
  [[ "$(passwd -S "$user" 2>/dev/null | awk '{print $2}')" == "P" ]]
}

zram_algo_supported() {
  local algo="$1" comp_file="/sys/block/zram0/comp_algorithm"
  [[ -r "$comp_file" ]] || return 0
  local algos=""
  algos="$(tr -d '[]' < "$comp_file" 2>/dev/null || true)"
  [[ -n "$algos" ]] || return 0
  [[ " $algos " == *" $algo "* ]]
}

file_has_managed_marker() {
  local file="$1"
  [[ -f "$file" ]] || return 1
  grep -Fq -e '# Managed by vps-setup.sh' -e '// Managed by vps-setup.sh' "$file"
}

resolve_tz_alias() {
  local tz="$1"
  case "${tz^^}" in
    UTC+0|UTC-0|GMT+0|GMT-0) echo "UTC" ;;
    UTC+[1-9]|UTC+1[0-4])
      local off="${tz#*[+]}"
      echo "Etc/GMT-${off}"
      ;;
    UTC-[1-9]|UTC-1[0-2])
      local off="${tz#*-}"
      echo "Etc/GMT+${off}"
      ;;
    *) echo "$tz" ;;
  esac
}

tz_exists() {
  local tz="$1"
  [[ "$tz" == "UTC" ]] && return 0
  [[ -f "/usr/share/zoneinfo/$tz" ]]
}

convert_hhmm_tz() {
  local hhmm="$1" from_tz="$2" to_tz="$3"
  if [[ "$from_tz" == "local" || "$from_tz" == "$to_tz" ]]; then
    echo "$hhmm"
    return 0
  fi
  local from_date
  from_date="$(TZ="$from_tz" date +%F)"
  TZ="$to_tz" date -d "TZ=\"$from_tz\" $from_date $hhmm" +%H:%M
}

shift_hhmm() {
  local hhmm="$1" offset_sec="$2" tz="$3"
  local ref_date epoch
  ref_date="$(TZ="$tz" date +%F)"
  epoch="$(TZ="$tz" date -d "$ref_date $hhmm" +%s)"
  TZ="$tz" date -d "@$(( epoch + offset_sec ))" +%H:%M
}

http_get() {
  local url="$1" require_https="${2:-false}"
  if [[ "$require_https" == "true" ]]; then
    [[ "$url" =~ ^https://[^[:space:]]+$ ]] || return 1
  fi
  if command -v curl >/dev/null 2>&1; then
    if [[ "$require_https" == "true" ]]; then
      curl -fsSL --proto =https --proto-redir =https --max-time 6 "$url" 2>/dev/null
    else
      curl -fsSL --max-time 6 "$url" 2>/dev/null
    fi
  elif command -v wget >/dev/null 2>&1; then
    if [[ "$require_https" == "true" ]]; then
      wget -qO- -T 6 --https-only "$url" 2>/dev/null
    else
      wget -qO- -T 6 "$url" 2>/dev/null
    fi
  elif command -v python3 >/dev/null 2>&1; then
    if [[ "$require_https" == "true" ]]; then
      python3 -c '
import sys, urllib.request
class HttpsOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        if not newurl.lower().startswith("https://"):
            raise ValueError("HTTP redirect disallowed")
        return super().redirect_request(req, fp, code, msg, headers, newurl)
opener = urllib.request.build_opener(HttpsOnly())
with opener.open(sys.argv[1], timeout=6) as r:
    if not r.geturl().lower().startswith("https://"):
        raise ValueError("HTTP disallowed")
    print(r.read().decode())
' "$url" 2>/dev/null
    else
      python3 -c 'import sys,urllib.request; print(urllib.request.urlopen(sys.argv[1], timeout=6).read().decode())' "$url" 2>/dev/null
    fi
  else
    return 1
  fi
}

parse_geoip_json() {
  local json="$1"
  if command -v python3 >/dev/null 2>&1; then
    GEOIP_JSON="$json" python3 - <<'PYEOF' 2>/dev/null
import json, os
d = json.loads(os.environ["GEOIP_JSON"])
tz = d.get("timezone") or (d.get("location") or {}).get("timezone") or ""
ip = d.get("ip") or d.get("query") or ""
city = d.get("city") or ""
region = d.get("regionName") or d.get("region") or ""
country = d.get("country") or ""
print("\t".join([str(ip), str(city), str(region), str(country), str(tz)]))
PYEOF
  elif command -v jq >/dev/null 2>&1; then
    local jq_filter='[(.ip // .query // ""), (.city // ""), (.regionName // .region // ""), (.country // ""), (.timezone // .location.timezone // "")] | @tsv'
    jq -r "$jq_filter" <<< "$json" 2>/dev/null
  else
    local tz ip city region country
    tz=$(printf '%s' "$json" | sed -nE 's/.*"timezone"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' | head -n1)
    ip=$(printf '%s' "$json" | sed -nE 's/.*"(ip|query)"[[:space:]]*:[[:space:]]*"([^"]+)".*/\2/p' | head -n1)
    city=$(printf '%s' "$json" | sed -nE 's/.*"city"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' | head -n1)
    region=$(printf '%s' "$json" | sed -nE 's/.*"region(Name)?"[[:space:]]*:[[:space:]]*"([^"]+)".*/\2/p' | head -n1)
    country=$(printf '%s' "$json" | sed -nE 's/.*"country"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' | head -n1)
    printf '%s\t%s\t%s\t%s\t%s\n' "$ip" "$city" "$region" "$country" "$tz"
  fi
}

detect_timezone_by_ip() {
  local raw1="" raw2="" parsed1="" parsed2=""
  local ip1="" city1="" region1="" country1="" tz1=""
  local ip2="" city2="" region2="" country2="" tz2=""

  info_t L10N_INFO_GEOIP_QUERY "Querying external IP geolocation services..."
  if raw1="$(http_get "https://api.ipapi.is")"; then
    parsed1="$(parse_geoip_json "$raw1" || true)"
    IFS=$'\t' read -r ip1 city1 region1 country1 tz1 <<< "$parsed1"
    tz1="$(resolve_tz_alias "${tz1:-}")"
    tz_exists "$tz1" || tz1=""
  fi

  if raw2="$(http_get "http://ip-api.com/json")"; then
    parsed2="$(parse_geoip_json "$raw2" || true)"
    IFS=$'\t' read -r ip2 city2 region2 country2 tz2 <<< "$parsed2"
    tz2="$(resolve_tz_alias "${tz2:-}")"
    tz_exists "$tz2" || tz2=""
  fi

  if [[ -z "$tz1" && -z "$tz2" ]]; then
    warn_t L10N_WARN_GEOIP_FAILED "Could not determine a valid timezone from api.ipapi.is or ip-api.com."
    return 1
  fi

  [[ -n "$tz1" ]] && echo_t L10N_GEOIP_RESULT_LINE "  [{1}] IP={2} | {3}, {4}, {5} | Timezone={6}" "api.ipapi.is" "${ip1:-?}" "${city1:-?}" "${region1:-?}" "${country1:-?}" "${tz1}"
  [[ -n "$tz2" ]] && echo_t L10N_GEOIP_RESULT_LINE "  [{1}] IP={2} | {3}, {4}, {5} | Timezone={6}" "ip-api.com" "${ip2:-?}" "${city2:-?}" "${region2:-?}" "${country2:-?}" "${tz2}"

  local candidate="${tz1:-$tz2}"
  if [[ -n "$tz1" && -n "$tz2" && "$tz1" != "$tz2" ]]; then
    warn_t L10N_WARN_GEOIP_MISMATCH "The two IP services returned different timezones ({1} vs {2})." "$tz1" "$tz2"
  fi

  if [[ "$INTERACTIVE" == "true" ]]; then
    local accept="true"
    prompt_bool_t accept "true" L10N_PROMPT_USE_GEOIP_TZ "Use detected timezone '{1}'?" "$candidate"
    if [[ "$accept" == "true" ]]; then
      TIMEZONE="$candidate"
      return 0
    fi
    return 1
  else
    TIMEZONE="$candidate"
    ok_t L10N_OK_AUTO_TIMEZONE "Auto-detected timezone: {1}" "$TIMEZONE"
    return 0
  fi
}

parse_size_to_mib() {
  local raw="${1^^}"
  raw="${raw//[[:space:]]/}"
  if [[ "$raw" == "0" || "$raw" == "0M" || "$raw" == "0G" ]]; then
    echo 0
    return 0
  fi
  if [[ "$raw" =~ ^([0-9]+)G(B|IB)?$ ]]; then
    echo $(( BASH_REMATCH[1] * 1024 ))
  elif [[ "$raw" =~ ^([0-9]+)M(B|IB)?$ ]]; then
    echo "${BASH_REMATCH[1]}"
  elif [[ "$raw" =~ ^([0-9]+)$ ]]; then
    echo "$raw"
  else
    return 1
  fi
}

detect_default_admin_user() {
  local os_id="" os_like=""
  if [[ -r /etc/os-release ]]; then
    os_id="$(. /etc/os-release && printf '%s' "${ID:-}")"
    os_like="$(. /etc/os-release && printf '%s' "${ID_LIKE:-}")"
  fi
  case "${os_id,,}" in
    ubuntu) echo "ubuntu" ;;
    debian) echo "debian" ;;
    *)
      if [[ " ${os_like,,} " == *" ubuntu "* ]]; then
        echo "ubuntu"
      else
        echo "debian"
      fi
      ;;
  esac
}

apt_pkg_available() {
  local pkg="$1"
  apt-cache policy "$pkg" 2>/dev/null | awk '/Candidate:/ {found=1; exit ($2 == "(none)" || $2 == "") ? 1 : 0} END {if (!found) exit 1}'
}

is_container() {
  systemd-detect-virt --quiet --container 2>/dev/null
}

detect_mem_total_mib() {
  awk '/^MemTotal:/ {printf "%d\n", ($2 + 1023) / 1024; exit}' /proc/meminfo
}

should_enable_zram() {
  case "${ENABLE_ZRAM,,}" in
    false) return 1 ;;
    true)
      is_container && return 1
      return 0
      ;;
    auto)
      is_container && return 1
      modprobe -n zram >/dev/null 2>&1 || return 1
      return 0
      ;;
    *) return 1 ;;
  esac
}

compute_zram_size_mib() {
  local mem_mib max_mib
  mem_mib="$(detect_mem_total_mib)"
  max_mib="$(parse_size_to_mib "$ZRAM_MAX_SIZE")"
  awk -v ram="$mem_mib" -v frac="$ZRAM_FRACTION" -v max="$max_mib" '
    BEGIN {
      v = int(ram * frac);
      if (v < 1) v = 1;
      if (max > 0 && v > max) v = max;
      printf "%.0f\n", v;
    }'
}

resolve_swappiness() {
  local zram_on="$1"
  if [[ "${SWAPPINESS,,}" != "auto" ]]; then
    echo "$SWAPPINESS"
    return 0
  fi
  if [[ "$zram_on" == "true" ]]; then
    echo 60
  else
    echo 10
  fi
}

get_tcp_buffer_tier_values() {
  # Prints: tier_label \t rmem_max \t wmem_max \t buf_default \t tcp_rmem \t tcp_wmem \t conntrack_max \t somaxconn \t syn_backlog \t netdev_backlog
  local mem_mib="$1"
  if (( mem_mib <= 384 )); then
    printf '256M\t4194304\t4194304\t262144\t4096 131072 4194304\t4096 65536 4194304\t32768\t4096\t1024\t1000\n'
  elif (( mem_mib <= 768 )); then
    printf '512M\t16777216\t8388608\t262144\t4096 131072 16777216\t4096 65536 8388608\t65536\t4096\t2048\t2048\n'
  elif (( mem_mib <= 1536 )); then
    printf '1G\t33554432\t16777216\t524288\t4096 131072 33554432\t4096 65536 16777216\t65536\t8192\t4096\t4096\n'
  else
    printf '2G+\t67108864\t33554432\t1048576\t4096 131072 67108864\t4096 65536 33554432\t131072\t16384\t8192\t8192\n'
  fi
}

resolve_nofile_limits() {
  # Prints: eff_soft \t eff_hard \t clamped_from
  local eff_soft="$(( 10#$1 ))" eff_hard=1048576 clamped_from=""
  (( eff_soft > eff_hard )) && eff_hard="$eff_soft"

  if [[ -r /proc/sys/fs/nr_open ]]; then
    local nr_open=""
    nr_open="$(< /proc/sys/fs/nr_open)"
    if [[ "$nr_open" =~ ^[0-9]+$ ]] && (( nr_open > 0 )); then
      (( eff_hard > nr_open )) && eff_hard="$nr_open"
      if (( eff_soft > nr_open )); then
        clamped_from="$eff_soft"
        eff_soft="$nr_open"
      fi
    fi
  fi

  # Unprivileged containers may cap RLIMIT_NOFILE below fs.nr_open; avoid pam_limits login failure.
  if (( EUID == 0 )) && ! ( ulimit -Hn "$eff_hard" ) 2>/dev/null; then
    local cur_hn=""
    cur_hn="$(ulimit -Hn 2>/dev/null || true)"
    if [[ "$cur_hn" =~ ^[0-9]+$ ]] && (( cur_hn > 0 )); then
      (( eff_hard > cur_hn )) && eff_hard="$cur_hn"
      if (( eff_soft > cur_hn )); then
        clamped_from="${clamped_from:-$eff_soft}"
        eff_soft="$cur_hn"
      fi
    fi
  fi

  (( eff_soft > eff_hard )) && eff_soft="$eff_hard"
  printf '%s\t%s\t%s\n' "$eff_soft" "$eff_hard" "$clamped_from"
}

plan_reserved_ports() {
  # An older drop-in may contain reservations that never reached the kernel.
  local live="$1" previous_owned="$2" ssh_port="$3" extra_ports="$4" legacy="${5:-}"
  awk -v live="$live" -v owned="$previous_owned" -v listeners="${ssh_port},${extra_ports}" -v legacy="$legacy" '
    function add_ranges(list, counts, floor,   tokens, n, i, bounds, first, last) {
      gsub(/[[:space:]]/, "", list)
      n = split(list, tokens, ",")
      for (i = 1; i <= n; i++) {
        sub(/\/(tcp|udp)$/, "", tokens[i])
        if (tokens[i] !~ /^[0-9]+([:-][0-9]+)?$/) continue
        split(tokens[i], bounds, /[:-]/)
        first = bounds[1] + 0
        last = (2 in bounds) ? bounds[2] + 0 : first
        if (first < floor) first = floor
        if (first > last || last > 65535) continue
        counts[first]++
        counts[last + 1]--
        if (floor == 10240) has_listener = 1
      }
    }

    function collect(set, present, port,   first, last, interval) {
      if (present) {
        if (!(set in starts)) starts[set] = port
      } else if (set in starts) {
        first = starts[set]
        last = port - 1
        interval = (first == last) ? first : first "-" last
        result[set] = result[set] (length(result[set]) ? "," : "") interval
        delete starts[set]
      }
    }

    BEGIN {
      add_ranges(live, live_changes, 0)
      add_ranges(owned, owned_changes, 0)
      add_ranges(listeners, listener_changes, 10240)
      add_ranges(legacy, legacy_changes, 0)
      for (port = 0; port <= 65536; port++) {
        if (port in live_changes) active += live_changes[port]
        if (port in owned_changes) previous += owned_changes[port]
        if (port in listener_changes) wanted += listener_changes[port]
        if (port in legacy_changes) inherited += legacy_changes[port]
        external = (active > 0 || inherited > 0) && previous == 0
        added = wanted > 0 && !external
        collect("effective", external || added, port)
        collect("added", added, port)
        collect("pending", previous > 0 || added, port)
        collect("legacy", inherited > 0 && previous == 0, port)
      }
      printf "%s|%s|%s|%d|%s\n", result["effective"], result["added"], result["pending"], has_listener, result["legacy"]
    }
  '
}

detect_pq_kex_algorithms() {
  local -a candidates=(mlkem768x25519-sha256 sntrup761x25519-sha512 sntrup761x25519-sha512@openssh.com)
  local algo="" pq_list=""

  # Prefer probing the installed sshd daemon directly; fall back to ssh -Q kex when sshd -t cannot run (e.g. non-root dry-run).
  if command -v sshd >/dev/null 2>&1; then
    [[ -d /run/sshd ]] || mkdir -p /run/sshd 2>/dev/null || true
    if sshd -t >/dev/null 2>&1; then
      for algo in "${candidates[@]}"; do
        if sshd -t -o "KexAlgorithms=${algo}" >/dev/null 2>&1; then
          pq_list="${pq_list:+${pq_list},}${algo}"
        fi
      done
      printf '%s' "$pq_list"
      return 0
    fi
  fi

  command -v ssh >/dev/null 2>&1 || return 0
  local avail_kex=""
  avail_kex="$(ssh -Q kex 2>/dev/null || true)"
  for algo in "${candidates[@]}"; do
    if grep -Fxq "$algo" <<< "$avail_kex"; then
      pq_list="${pq_list:+${pq_list},}${algo}"
    fi
  done
  printf '%s' "$pq_list"
}

validate_pubkey_line() {
  local line="$1"
  [[ -n "$line" ]] || return 1
  [[ "$line" =~ ^[[:space:]]*# ]] && return 1
  if command -v ssh-keygen >/dev/null 2>&1; then
    printf '%s\n' "$line" | ssh-keygen -lf - >/dev/null 2>&1
  else
    [[ "$line" =~ (ssh-(ed25519|rsa|dss|mldsa44-ed25519)|ecdsa-sha2-nistp(256|384|521)|sk-(ssh-ed25519|ecdsa-sha2-nistp256)@openssh\.com)[[:space:]]+[A-Za-z0-9+/=]+ ]]
  fi
}

extract_valid_keys_from_file() {
  local file="$1"
  [[ -r "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    [[ -z "${line//[[:space:]]/}" ]] && continue
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    [[ "$line" == *"Please login as the user"* ]] && continue
    if validate_pubkey_line "$line"; then
      printf '%s\n' "$line"
    fi
  done < "$file"
}

show_key_fingerprints() {
  local keys="$1"
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    if command -v ssh-keygen >/dev/null 2>&1; then
      printf '  - %s\n' "$(printf '%s\n' "$line" | ssh-keygen -lf - 2>/dev/null || echo "$line")"
    else
      printf '  - %.60s...\n' "$line"
    fi
  done <<< "$keys"
}

classify_ssh_key_strength() {
  local line="$1"
  local fp_out="" bits="" ktype="" reason_key="" reason_tpl=""
  if command -v ssh-keygen >/dev/null 2>&1; then
    fp_out="$(printf '%s\n' "$line" | ssh-keygen -lf - 2>/dev/null || true)"
    if [[ "$fp_out" =~ ^([0-9]+)[[:space:]]+.*[(]([A-Za-z0-9_-]+)[)][[:space:]]*$ ]]; then
      bits="${BASH_REMATCH[1]}"
      ktype="${BASH_REMATCH[2]}"
      case "$ktype" in
        ED25519)
          reason_key="L10N_WARN_KEY_ED25519"
          reason_tpl="Ed25519 (256-bit curve)"
          ;;
        ED25519-SK)
          reason_key="L10N_WARN_KEY_ED25519_SK"
          reason_tpl="Ed25519-SK (256-bit FIDO2 hardware-bound curve)"
          ;;
        ECDSA)
          if (( bits < 384 )); then
            reason_key="L10N_WARN_KEY_ECDSA_LT384"
            reason_tpl="ECDSA < 384 bits ({1}-bit)"
          fi
          ;;
        ECDSA-SK)
          if (( bits < 384 )); then
            reason_key="L10N_WARN_KEY_ECDSA_SK_LT384"
            reason_tpl="ECDSA-SK < 384 bits ({1}-bit FIDO2 hardware-bound curve)"
          fi
          ;;
        RSA)
          if (( bits < 3072 )); then
            reason_key="L10N_WARN_KEY_RSA_LT3072"
            reason_tpl="RSA < 3072 bits ({1}-bit)"
          fi
          ;;
        DSA)
          reason_key="L10N_WARN_KEY_DSA"
          reason_tpl="DSA (deprecated, {1}-bit)"
          ;;
      esac
      if [[ -n "$reason_key" ]]; then
        local reason_msg=""
        fmt_msg reason_msg "$reason_key" "$reason_tpl" "$bits"
        printf '%s\t%s\n' "$fp_out" "$reason_msg"
        return 0
      fi
      return 1
    fi
  fi

  # Fallback token inspection when ssh-keygen is unavailable (e.g. unprivileged --dry-run)
  if [[ "$line" =~ (sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com|ssh-ed25519|ecdsa-sha2-nistp256|ssh-dss)[[:space:]]+[A-Za-z0-9+/=]+ ]]; then
    local tok="${BASH_REMATCH[1]}"
    local summary="" reason_msg=""
    case "$tok" in
      ssh-ed25519)
        summary="256 ${tok}"
        fmt_msg reason_msg L10N_WARN_KEY_ED25519 "Ed25519 (256-bit curve)"
        ;;
      sk-ssh-ed25519@openssh.com)
        summary="256 ${tok}"
        fmt_msg reason_msg L10N_WARN_KEY_ED25519_SK "Ed25519-SK (256-bit FIDO2 hardware-bound curve)"
        ;;
      ecdsa-sha2-nistp256)
        summary="256 ${tok}"
        fmt_msg reason_msg L10N_WARN_KEY_ECDSA_LT384 "ECDSA < 384 bits ({1}-bit)" "256"
        ;;
      sk-ecdsa-sha2-nistp256@openssh.com)
        summary="256 ${tok}"
        fmt_msg reason_msg L10N_WARN_KEY_ECDSA_SK_LT384 "ECDSA-SK < 384 bits ({1}-bit FIDO2 hardware-bound curve)" "256"
        ;;
      ssh-dss)
        summary="1024 ${tok}"
        fmt_msg reason_msg L10N_WARN_KEY_DSA "DSA (deprecated, {1}-bit)" "1024"
        ;;
    esac
    printf '%s\t%s\n' "$summary" "$reason_msg"
    return 0
  fi
  return 1
}

audit_ssh_keys_advisory() {
  local -a findings=()
  local item="" label="" key_line="" parsed="" summary="" reason=""
  for item in "$@"; do
    [[ -n "$item" ]] || continue
    label="${item%%$'\t'*}"
    key_line="${item#*$'\t'}"
    if parsed="$(classify_ssh_key_strength "$key_line")"; then
      summary="${parsed%%$'\t'*}"
      reason="${parsed#*$'\t'}"
      findings+=("  - [${label}] ${summary} -> ${reason}")
    fi
  done

  (( ${#findings[@]} > 0 )) || return 0

  warn_t L10N_WARN_SSH_WEAK_KEYS_DETECTED "SSH keys below NSA PP-26-4956 interim baseline detected! Consider switching to RSA >= 3072 (e.g. RSA-4096), ECDSA-384, or ECDSA-521."
  local f=""
  for f in "${findings[@]}"; do
    printf '%s\n' "$f" >&2
  done
  warn_t L10N_WARN_SSH_KEY_ADVISORY "Advisory: RSA >= 3072 and ECDSA > 256 (P-384/P-521) are interim stopgaps recommended by NSA PP-26-4956, NOT post-quantum safe. Migrate to mldsa44-ed25519 (ssh-mldsa44-ed25519, OpenSSH 10.6+) when draft-ietf-sshm-composite-sigs is finalized."
}

audit_user_ssh_keys_advisory() {
  local keys="$1"
  [[ -n "$keys" ]] || return 0
  local -a key_items=()
  local line=""
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    key_items+=("$(printf 'user\t%s' "$line")")
  done <<< "$keys"
  if (( ${#key_items[@]} > 0 )); then
    audit_ssh_keys_advisory "${key_items[@]}"
  fi
}

audit_host_ssh_keys_advisory() {
  local -a pub_files=() host_items=()
  local f="" line=""
  if command -v sshd >/dev/null 2>&1; then
    while IFS= read -r f; do
      [[ -n "$f" ]] || continue
      [[ -r "${f}.pub" ]] && pub_files+=("${f}.pub")
    done < <(sshd -T 2>/dev/null | awk '$1=="hostkey"{print $2}')
  fi
  if (( ${#pub_files[@]} == 0 )); then
    shopt -s nullglob
    pub_files=(/etc/ssh/ssh_host_*_key.pub)
    shopt -u nullglob
  fi
  for f in "${pub_files[@]}"; do
    [[ -r "$f" ]] || continue
    while IFS= read -r line || [[ -n "$line" ]]; do
      line="${line%$'\r'}"
      [[ -z "${line//[[:space:]]/}" ]] && continue
      [[ "$line" =~ ^[[:space:]]*# ]] && continue
      host_items+=("$(printf 'host:%s\t%s' "$f" "$line")")
    done < "$f"
  done
  if (( ${#host_items[@]} > 0 )); then
    audit_ssh_keys_advisory "${host_items[@]}"
  fi
}

# ==============================================================================
# Interactive Prompt Helpers
# ==============================================================================
prompt_val() {
  local var_name="$1" prompt_text="$2" default_val="$3"
  local input=""
  if [[ -n "$default_val" ]]; then
    read -r -p "$prompt_text [$default_val]: " input
    input="${input:-$default_val}"
  else
    read -r -p "$prompt_text: " input
  fi
  printf -v "$var_name" '%s' "$input"
}

prompt_bool() {
  local var_name="$1" prompt_text="$2" default_bool="$3"
  local hint="y/N"
  [[ "$default_bool" == "true" ]] && hint="Y/n"
  while true; do
    local input="" parsed=""
    read -r -p "$prompt_text [$hint]: " input
    input="${input:-$default_bool}"
    if parsed=$(normalize_bool "$input"); then
      printf -v "$var_name" '%s' "$parsed"
      return 0
    fi
    warn_t L10N_WARN_ENTER_YN "Please enter y or n."
  done
}

prompt_secret() {
  local var_name="$1" prompt_text="$2" required="${3:-false}"
  local confirm_text=""
  fmt_msg confirm_text L10N_PROMPT_CONFIRM_PASSWORD "Confirm password"
  while true; do
    local p1="" p2=""
    read -r -s -p "$prompt_text: " p1
    echo ""
    if [[ -z "$p1" ]]; then
      if [[ "$required" == "true" ]]; then
        warn_t L10N_WARN_PASSWORD_REQUIRED "A password is required."
        continue
      fi
      printf -v "$var_name" '%s' ""
      return 0
    fi
    read -r -s -p "${confirm_text}: " p2
    echo ""
    if [[ "$p1" != "$p2" ]]; then
      warn_t L10N_WARN_PASSWORD_MISMATCH "Passwords did not match. Try again."
      continue
    fi
    printf -v "$var_name" '%s' "$p1"
    return 0
  done
}

prompt_val_t()    { local _v="$1" _d="$2" _msg; shift 2; fmt_msg _msg "$@"; prompt_val "$_v" "$_msg" "$_d"; }
prompt_bool_t()   { local _v="$1" _d="$2" _msg; shift 2; fmt_msg _msg "$@"; prompt_bool "$_v" "$_msg" "$_d"; }
prompt_secret_t() { local _v="$1" _r="$2" _msg; shift 2; fmt_msg _msg "$@"; prompt_secret "$_v" "$_msg" "$_r"; }

read_secret_file() {
  local var_name="$1" path="$2"
  [[ -n "$path" ]] || die_t L10N_ERR_PASSWORD_FILE_NEED_PATH "--password-file requires a path or descriptor"
  if [[ "$path" == "-" ]]; then
    path="/dev/stdin"
  else
    [[ -r "$path" ]] || die_t L10N_ERR_PASSWORD_FILE_UNREADABLE "Password file is not readable: {1}" "$path"
  fi
  if [[ -f "$path" ]]; then
    local meta uid mode
    meta="$(stat -L -c '%u %a' "$path")" || die_t L10N_ERR_PASSWORD_FILE_STAT "Cannot stat password file: {1}" "$path"
    read -r uid mode <<< "$meta"
    if (( uid != 0 && uid != EUID )) || (( (8#$mode & 8#077) != 0 )); then
      die_t L10N_ERR_PASSWORD_FILE_PERMS "Password file '{1}' must be owned by you or root with mode 0600 or 0400 (got uid={2} mode={3})." "$path" "$uid" "$mode"
    fi
  fi
  local secret=""
  IFS= read -r secret < "$path" || true
  secret="${secret%$'\r'}"
  [[ -n "$secret" ]] || die_t L10N_ERR_PASSWORD_FILE_EMPTY "Password file '{1}' is empty." "$path"
  printf -v "$var_name" '%s' "$secret"
}

is_allowed_config_key() {
  case "$1" in
    ADMIN_USER|ADMIN_PASSWORD|ADMIN_NOPASSWD|\
    CREATE_DEPLOY_USER|DEPLOY_USER|DEPLOY_PASSWORD|DEPLOY_SHARE_SSH_KEY|\
    SSH_PUBLIC_KEY|SSH_PORT|DISABLE_PASSWORD_AUTH|PERMIT_ROOT_LOGIN|SSH_PQ_KEX|\
    FIREWALL_MODE|EXTRA_PORTS|\
    ENABLE_FAIL2BAN|FAIL2BAN_BANTIME|FAIL2BAN_FINDTIME|FAIL2BAN_MAXRETRY|\
    RUN_APT_UPGRADE|APT_DIST_UPGRADE|INSTALL_COMMON_TOOLS|COMMON_TOOLS|INSTALL_FETCH_TOOL|\
    ENABLE_UNATTENDED|UNATTENDED_ALL_ORIGINS|UNATTENDED_AUTO_REBOOT|UNATTENDED_REBOOT_WITH_USERS|\
    UPGRADE_WINDOW_TZ|UPGRADE_START_HHMM|UPGRADE_RANDOM_MIN|REBOOT_HHMM|\
    ENABLE_BBR|QDISC_ALGO|ENABLE_TCP_BUFFER_TUNING|ENABLE_NOFILE_TUNING|NOFILE_LIMIT|\
    SWAP_SIZE|SWAPPINESS|ENABLE_ZRAM|ZRAM_FRACTION|ZRAM_MAX_SIZE|ZRAM_ALGO|\
    ENABLE_LOG_LIMITS|JOURNAL_MAX_USE|JOURNAL_MAX_FILE|JOURNAL_RUNTIME_MAX|\
    TIMEZONE|AUTO_TIMEZONE|ENABLE_NTP|\
    UI_LANG|LANG_BASE_URL|PRESET_BASE_URL|PRESET_VERSION|\
    INTERACTIVE|PROMPT_ADMIN_PASSWORD|PROMPT_MISSING_SSH_KEY|DRY_RUN)
      return 0 ;;
    *)
      return 1 ;;
  esac
}

parse_config_value() {
  local _pcv_out="$1" _pcv_rhs="$2" _pcv_file="$3" _pcv_lineno="$4"
  if [[ "$_pcv_rhs" =~ ^[[:space:]]*(#.*)?$ ]]; then
    printf -v "$_pcv_out" '%s' ""
    return 0
  fi
  if [[ "$_pcv_rhs" == [[:space:]]* ]]; then
    die_t L10N_ERR_CFG_WHITESPACE "Unexpected whitespace after '=' in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
  fi

  local _pcv_val="" _pcv_i=0 _pcv_len=${#_pcv_rhs} _pcv_ch
  while (( _pcv_i < _pcv_len )); do
    _pcv_ch="${_pcv_rhs:_pcv_i:1}"
    if [[ "$_pcv_ch" == " " || "$_pcv_ch" == $'\t' ]]; then
      [[ "${_pcv_rhs:_pcv_i}" =~ ^[[:space:]]*(#.*)?$ ]] || die_t L10N_ERR_CFG_TRAILING "Invalid trailing content or unquoted space in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
      break
    elif [[ "$_pcv_ch" == '"' ]]; then
      ((++_pcv_i))
      local _pcv_closed=0 _pcv_c _pcv_esc
      while (( _pcv_i < _pcv_len )); do
        _pcv_c="${_pcv_rhs:_pcv_i:1}"
        if [[ "$_pcv_c" == '"' ]]; then
          _pcv_closed=1
          ((++_pcv_i))
          break
        elif [[ "$_pcv_c" == '\' ]]; then
          ((++_pcv_i))
          (( _pcv_i < _pcv_len )) || die_t L10N_ERR_CFG_ESCAPE "Unterminated escape in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
          _pcv_esc="${_pcv_rhs:_pcv_i:1}"
          case "$_pcv_esc" in
            '"'|'\'|'$'|'`') _pcv_val+="$_pcv_esc" ;;
            *) _pcv_val+="\\$_pcv_esc" ;;
          esac
        else
          _pcv_val+="$_pcv_c"
        fi
        ((++_pcv_i))
      done
      (( _pcv_closed )) || die_t L10N_ERR_CFG_DQUOTE "Unterminated double quote in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
    elif [[ "$_pcv_ch" == "'" ]]; then
      ((++_pcv_i))
      local _pcv_closed=0 _pcv_c
      while (( _pcv_i < _pcv_len )); do
        _pcv_c="${_pcv_rhs:_pcv_i:1}"
        if [[ "$_pcv_c" == "'" ]]; then
          _pcv_closed=1
          ((++_pcv_i))
          break
        fi
        _pcv_val+="$_pcv_c"
        ((++_pcv_i))
      done
      (( _pcv_closed )) || die_t L10N_ERR_CFG_SQUOTE "Unterminated single quote in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
    elif [[ "${_pcv_rhs:_pcv_i:2}" == "\$'" ]]; then
      (( _pcv_i += 2 ))
      local _pcv_closed=0 _pcv_c _pcv_esc
      while (( _pcv_i < _pcv_len )); do
        _pcv_c="${_pcv_rhs:_pcv_i:1}"
        if [[ "$_pcv_c" == "'" ]]; then
          _pcv_closed=1
          ((++_pcv_i))
          break
        elif [[ "$_pcv_c" == '\' ]]; then
          ((++_pcv_i))
          (( _pcv_i < _pcv_len )) || die_t L10N_ERR_CFG_ESCAPE "Unterminated escape in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
          _pcv_esc="${_pcv_rhs:_pcv_i:1}"
          case "$_pcv_esc" in
            a) _pcv_val+=$'\a' ;;
            b) _pcv_val+=$'\b' ;;
            e|E) _pcv_val+=$'\e' ;;
            f) _pcv_val+=$'\f' ;;
            n) _pcv_val+=$'\n' ;;
            r) _pcv_val+=$'\r' ;;
            t) _pcv_val+=$'\t' ;;
            v) _pcv_val+=$'\v' ;;
            \\|\'|\"|\?) _pcv_val+="$_pcv_esc" ;;
            x)
              local _pcv_hex="" _pcv_h _pcv_dec=""
              while (( _pcv_i + 1 < _pcv_len && ${#_pcv_hex} < 2 )); do
                _pcv_h="${_pcv_rhs:_pcv_i+1:1}"
                [[ "$_pcv_h" =~ [0-9a-fA-F] ]] || break
                _pcv_hex+="$_pcv_h"
                ((++_pcv_i))
              done
              [[ -n "$_pcv_hex" && "$_pcv_hex" != "0" && "$_pcv_hex" != "00" ]] || die_t L10N_ERR_CFG_HEX "Invalid hex escape in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
              printf -v _pcv_dec '%b' "\\x${_pcv_hex}"
              _pcv_val+="$_pcv_dec"
              ;;
            [0-7])
              local _pcv_oct="$_pcv_esc" _pcv_o _pcv_dec=""
              while (( _pcv_i + 1 < _pcv_len && ${#_pcv_oct} < 3 )); do
                _pcv_o="${_pcv_rhs:_pcv_i+1:1}"
                [[ "$_pcv_o" =~ [0-7] ]] || break
                _pcv_oct+="$_pcv_o"
                ((++_pcv_i))
              done
              (( 8#$_pcv_oct != 0 )) || die_t L10N_ERR_CFG_NUL "NUL byte not allowed in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
              printf -v _pcv_dec '%b' "\\0${_pcv_oct}"
              _pcv_val+="$_pcv_dec"
              ;;
            *) _pcv_val+="\\$_pcv_esc" ;;
          esac
        else
          _pcv_val+="$_pcv_c"
        fi
        ((++_pcv_i))
      done
      (( _pcv_closed )) || die_t L10N_ERR_CFG_ANSIC "Unterminated ANSI-C quote in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
    elif [[ "$_pcv_ch" == '\' ]]; then
      ((++_pcv_i))
      (( _pcv_i < _pcv_len )) || die_t L10N_ERR_CFG_BSLASH "Trailing backslash in '{1}' line {2}" "$_pcv_file" "$_pcv_lineno"
      _pcv_val+="${_pcv_rhs:_pcv_i:1}"
      ((++_pcv_i))
    else
      case "$_pcv_ch" in
        '$'|'`'|';'|'&'|'|'|'('|')'|'<'|'>')
          die_t L10N_ERR_CFG_UNQUOTED_CHAR "Disallowed unquoted character '{1}' in '{2}' line {3} (quote or escape value)" "$_pcv_ch" "$_pcv_file" "$_pcv_lineno"
          ;;
      esac
      _pcv_val+="$_pcv_ch"
      ((++_pcv_i))
    fi
  done

  printf -v "$_pcv_out" '%s' "$_pcv_val"
}

parse_semver_major_minor() {
  local ver="$1" out_maj="$2" out_min="$3"
  [[ "$ver" =~ ^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$ ]] || return 1
  printf -v "$out_maj" '%s' "${BASH_REMATCH[1]}"
  printf -v "$out_min" '%s' "${BASH_REMATCH[2]}"
}

parse_config_stream() {
  local _pcs_src_label="$1" _pcs_mode="${2:-apply}" _pcs_secret_var="${3:-}" _pcs_allow_passwords="${4:-true}" _pcs_is_preset="${5:-false}"
  local _pcs_line _pcs_lineno=0 _pcs_key _pcs_rhs _pcs_val _pcs_has_secret=0
  local _pcs_preset_ver="" _pcs_seen_ver=0
  local -a _pcs_unknown=() _pcs_apply_keys=() _pcs_apply_vals=()

  while IFS= read -r _pcs_line || [[ -n "$_pcs_line" ]]; do
    (( ++_pcs_lineno ))
    _pcs_line="${_pcs_line%$'\r'}"
    [[ "$_pcs_line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$_pcs_line" =~ ^[[:space:]]*([A-Z_][A-Z0-9_]*)=(.*)$ ]] || die_t L10N_ERR_CFG_SYNTAX "Invalid config syntax in '{1}' line {2}" "$_pcs_src_label" "$_pcs_lineno"
    _pcs_key="${BASH_REMATCH[1]}"
    _pcs_rhs="${BASH_REMATCH[2]}"

    if [[ "$_pcs_allow_passwords" != "true" && ( "$_pcs_key" == "ADMIN_PASSWORD" || "$_pcs_key" == "DEPLOY_PASSWORD" ) ]]; then
      die_t L10N_ERR_PRESET_PASSWORD "Password key '{1}' is not allowed in presets ('{2}' line {3}); use --config or --password-file." "$_pcs_key" "$_pcs_src_label" "$_pcs_lineno"
    fi

    parse_config_value _pcs_val "$_pcs_rhs" "$_pcs_src_label" "$_pcs_lineno"

    if [[ "$_pcs_key" == "PRESET_VERSION" ]]; then
      _pcs_preset_ver="$_pcs_val"
      _pcs_seen_ver=1
      continue
    fi

    if ! is_allowed_config_key "$_pcs_key"; then
      if [[ "$_pcs_is_preset" == "true" ]]; then
        _pcs_unknown+=("${_pcs_lineno}"$'\t'"${_pcs_key}")
        continue
      fi
      die_t L10N_ERR_CFG_BAD_KEY "Unknown or disallowed config key '{1}' in '{2}' line {3}" "$_pcs_key" "$_pcs_src_label" "$_pcs_lineno"
    fi

    if [[ "$_pcs_mode" == "apply" ]]; then
      _pcs_apply_keys+=("$_pcs_key")
      _pcs_apply_vals+=("$_pcs_val")
      if [[ ( "$_pcs_key" == "ADMIN_PASSWORD" || "$_pcs_key" == "DEPLOY_PASSWORD" ) && -n "$_pcs_val" ]]; then
        _pcs_has_secret=1
      fi
    fi
  done

  if [[ "$_pcs_is_preset" == "true" ]]; then
    local _pcs_req_maj="" _pcs_req_min="" _pcs_p_maj="" _pcs_p_min=""
    parse_semver_major_minor "$PRESET_SCHEMA_VERSION" _pcs_req_maj _pcs_req_min || die "Internal error: invalid PRESET_SCHEMA_VERSION '$PRESET_SCHEMA_VERSION'"
    if (( ! _pcs_seen_ver )) || [[ -z "$_pcs_preset_ver" ]]; then
      die_t L10N_ERR_PRESET_NO_VERSION "Preset '{1}' is missing PRESET_VERSION (expected {2}.x.y)." "$_pcs_src_label" "$_pcs_req_maj"
    fi
    if ! parse_semver_major_minor "$_pcs_preset_ver" _pcs_p_maj _pcs_p_min; then
      die_t L10N_ERR_PRESET_BAD_VERSION "Preset '{1}' has invalid PRESET_VERSION '{2}' (expected semantic version MAJOR.MINOR.PATCH)." "$_pcs_src_label" "$_pcs_preset_ver"
    fi
    if (( 10#$_pcs_p_maj != 10#$_pcs_req_maj )); then
      die_t L10N_ERR_PRESET_MAJOR_MISMATCH "Preset '{1}' version '{2}' has incompatible major version (expected {3}.x.y; refusing to install)." "$_pcs_src_label" "$_pcs_preset_ver" "$_pcs_req_maj"
    fi
    if (( ${#_pcs_unknown[@]} > 0 )); then
      local _pcs_u _pcs_u_line _pcs_u_key
      if (( 10#$_pcs_p_min == 10#$_pcs_req_min )); then
        _pcs_u="${_pcs_unknown[0]}"
        _pcs_u_line="${_pcs_u%%$'\t'*}"
        _pcs_u_key="${_pcs_u#*$'\t'}"
        die_t L10N_ERR_CFG_BAD_KEY "Unknown or disallowed config key '{1}' in '{2}' line {3}" "$_pcs_u_key" "$_pcs_src_label" "$_pcs_u_line"
      fi
      if [[ "$_pcs_mode" == "apply" ]]; then
        for _pcs_u in "${_pcs_unknown[@]}"; do
          _pcs_u_line="${_pcs_u%%$'\t'*}"
          _pcs_u_key="${_pcs_u#*$'\t'}"
          warn_t L10N_WARN_PRESET_UNKNOWN_KEY "Preset '{1}' (v{2}, script supports v{3}) contains unrecognized option '{4}' at line {5}; skipping." "$_pcs_src_label" "$_pcs_preset_ver" "$PRESET_SCHEMA_VERSION" "$_pcs_u_key" "$_pcs_u_line"
        done
      fi
    fi
    [[ "$_pcs_mode" == "apply" ]] && LOADED_PRESET_VERSION="$_pcs_preset_ver"
  fi

  if [[ "$_pcs_mode" == "apply" ]]; then
    local _pcs_idx
    for (( _pcs_idx = 0; _pcs_idx < ${#_pcs_apply_keys[@]}; _pcs_idx++ )); do
      printf -v "${_pcs_apply_keys[$_pcs_idx]}" '%s' "${_pcs_apply_vals[$_pcs_idx]}"
    done
  fi

  if [[ -n "$_pcs_secret_var" ]]; then
    printf -v "$_pcs_secret_var" '%s' "$_pcs_has_secret"
  fi
}

validate_preset_stream() {
  parse_config_stream "$1" "validate" "" "false" "true"
}

load_config_file() {
  local file="$1"
  [[ -f "$file" && -r "$file" ]] || die_t L10N_ERR_CFG_NOT_FOUND "Config file not found or not a readable regular file: {1}" "$file"

  local has_secret=0
  parse_config_stream "$file" "apply" has_secret "true" < "$file"

  if (( has_secret )) && [[ -f "$file" ]]; then
    local mode=""
    mode="$(stat -L -c '%a' "$file" 2>/dev/null || true)"
    if [[ -n "$mode" ]] && (( (8#$mode & 8#077) != 0 )); then
      warn_t L10N_WARN_CFG_SECRET_PERMS "Config file '{1}' contains a password and has mode {2} (recommended: 0600)." "$file" "$mode"
    fi
  fi
}

normalize_lang_code() {
  local raw="${1,,}"
  raw="${raw//_/-}"
  raw="${raw%%.*}"
  [[ "$raw" =~ ^[a-z0-9][a-z0-9-]{0,15}$ ]] || return 1
  printf '%s' "$raw"
}

parse_l10n_stream() {
  local src_label="$1"
  local line lineno=0 key rhs val
  while IFS= read -r line || [[ -n "$line" ]]; do
    (( ++lineno ))
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$line" =~ ^[[:space:]]*(L10N_[A-Z0-9_]+)=(.*)$ ]] || die "Invalid language syntax in '$src_label' line $lineno"
    key="${BASH_REMATCH[1]}"
    rhs="${BASH_REMATCH[2]}"
    parse_config_value val "$rhs" "$src_label" "$lineno"
    L10N["$key"]="$val"
  done
}

fetch_pack_payload() {
  local _fp_subdir="$1" _fp_filename="$2" _fp_base="$3" _fp_def="$4" _fp_fb="$5" _fp_validator="$6"
  local _fp_payload_var="$7" _fp_src_var="$8" _fp_err_var="$9"
  local _fp_payload="" _fp_src="" _fp_err="" _fp_local=""

  if [[ -n "${BASH_SOURCE[0]:-}" ]]; then
    local _fp_dir
    _fp_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)"
    [[ -n "$_fp_dir" ]] && _fp_local="${_fp_dir}/${_fp_subdir}/${_fp_filename}"
  fi

  if [[ -d "$_fp_base" ]]; then
    _fp_src="${_fp_base%/}/${_fp_filename}"
    if [[ -r "$_fp_src" ]]; then
      _fp_payload="$(<"$_fp_src")"
    else
      printf -v "$_fp_src_var" '%s' "$_fp_src"
      return 1
    fi
  elif [[ "${_fp_base%/}" == "${_fp_def%/}" && -n "$_fp_local" && -r "$_fp_local" ]]; then
    _fp_src="$_fp_local"
    _fp_payload="$(<"$_fp_src")"
  elif [[ "$_fp_base" =~ ^http:// ]]; then
    printf -v "$_fp_src_var" '%s' "$_fp_base"
    return 4
  elif [[ "$_fp_base" =~ ^https://[^[:space:]]+$ ]]; then
    _fp_src="${_fp_base%/}/${_fp_filename}"
    local _fp_primary_valid_fail=0
    _fp_payload="$(http_get "$_fp_src" "true")" || _fp_payload=""
    if [[ -n "$_fp_payload" ]] && ! _fp_err="$("$_fp_validator" "$_fp_src" <<< "$_fp_payload" 2>&1 >/dev/null)"; then
      _fp_primary_valid_fail=1
    fi
    if [[ -z "$_fp_payload" ]] || (( _fp_primary_valid_fail )); then
      if [[ "${_fp_base%/}" == "${_fp_def%/}" && -n "$_fp_fb" ]]; then
        local _fp_fb_src="${_fp_fb%/}/${_fp_filename}" _fp_fb_payload="" _fp_fb_err=""
        _fp_fb_payload="$(http_get "$_fp_fb_src" "true")" || _fp_fb_payload=""
        if [[ -n "$_fp_fb_payload" ]] && _fp_fb_err="$("$_fp_validator" "$_fp_fb_src" <<< "$_fp_fb_payload" 2>&1 >/dev/null)"; then
          warn "Could not load '${_fp_src}'; using fallback '${_fp_fb_src}'."
          _fp_src="$_fp_fb_src"
          _fp_payload="$_fp_fb_payload"
          _fp_err=""
        else
          if [[ -n "$_fp_fb_payload" ]]; then
            printf -v "$_fp_src_var" '%s' "$_fp_fb_src"
            printf -v "$_fp_err_var" '%s' "$_fp_fb_err"
            return 3
          elif (( _fp_primary_valid_fail )); then
            printf -v "$_fp_src_var" '%s' "$_fp_src"
            printf -v "$_fp_err_var" '%s' "$_fp_err"
            return 3
          fi
          printf -v "$_fp_src_var" '%s' "$_fp_src"
          printf -v "$_fp_err_var" '%s' "${_fp_fb_err:-$_fp_err}"
          return 1
        fi
      else
        printf -v "$_fp_src_var" '%s' "$_fp_src"
        printf -v "$_fp_err_var" '%s' "$_fp_err"
        (( _fp_primary_valid_fail )) && return 3
        return 1
      fi
    fi
  else
    printf -v "$_fp_src_var" '%s' "$_fp_base"
    return 2
  fi

  if ! _fp_err="$("$_fp_validator" "$_fp_src" <<< "$_fp_payload" 2>&1 >/dev/null)"; then
    printf -v "$_fp_src_var" '%s' "$_fp_src"
    printf -v "$_fp_err_var" '%s' "$_fp_err"
    return 3
  fi

  printf -v "$_fp_payload_var" '%s' "$_fp_payload"
  printf -v "$_fp_src_var" '%s' "$_fp_src"
  printf -v "$_fp_err_var" '%s' ""
  return 0
}

load_language_pack() {
  local requested="$1"
  local code=""
  if ! code="$(normalize_lang_code "$requested")"; then
    warn "Invalid language code '$requested'; using built-in English."
    UI_LANG="en"
    unset L10N
    declare -gA L10N=()
    LOADED_UI_LANG="en"
    LOADED_LANG_BASE="$LANG_BASE_URL"
    LOADED_LANG_SOURCE=""
    return 0
  fi

  UI_LANG="$code"
  unset L10N
  declare -gA L10N=()
  LOADED_UI_LANG="$code"
  LOADED_LANG_BASE="$LANG_BASE_URL"
  LOADED_LANG_SOURCE=""
  [[ "$code" == "en" ]] && return 0

  local payload="" src_label="" err_msg="" rc=0
  fetch_pack_payload "lang" "${code}.lang" "$LANG_BASE_URL" "$DEFAULT_LANG_BASE_URL" "$FALLBACK_LANG_BASE_URL" parse_l10n_stream payload src_label err_msg || rc=$?
  case "$rc" in
    0) ;;
    2)
      warn "Invalid LANG_BASE_URL '$LANG_BASE_URL'; falling back to English."
      return 0
      ;;
    3)
      warn "Failed to parse language pack '$src_label' (${err_msg:-invalid format}); falling back to English."
      return 0
      ;;
    4)
      warn "Plain HTTP is not allowed for LANG_BASE_URL '$LANG_BASE_URL' (HTTPS required); falling back to English."
      return 0
      ;;
    *)
      warn "Could not load language pack '$src_label'${err_msg:+ ($err_msg)}; falling back to English."
      return 0
      ;;
  esac

  parse_l10n_stream "$src_label" <<< "$payload"
  LOADED_LANG_SOURCE="$src_label"
}

load_preset() {
  local requested="$1"
  local payload="" src_label="" err_msg="" rc=0

  if [[ "$requested" =~ ^http:// ]]; then
    die_t L10N_ERR_PRESET_HTTP "Plain HTTP is not allowed for presets ('{1}'); use an HTTPS URL." "$requested"
  elif [[ "$requested" =~ ^https://[^[:space:]]+$ ]]; then
    src_label="$requested"
    if ! payload="$(http_get "$src_label" "true")" || [[ -z "$payload" ]]; then
      die_t L10N_ERR_PRESET_NOT_FOUND "Could not load preset '{1}' from '{2}'." "$requested" "$src_label"
    fi
    if ! err_msg="$(validate_preset_stream "$src_label" <<< "$payload" 2>&1 >/dev/null)"; then
      die_t L10N_ERR_PRESET_PARSE "Invalid preset '{1}': {2}" "$src_label" "$err_msg"
    fi
  elif [[ "$requested" == */* ]]; then
    [[ -f "$requested" && -r "$requested" ]] || die_t L10N_ERR_PRESET_NOT_FOUND "Could not load preset '{1}' from '{2}'." "$requested" "$requested"
    src_label="$requested"
    payload="$(<"$src_label")"
    if ! err_msg="$(validate_preset_stream "$src_label" <<< "$payload" 2>&1 >/dev/null)"; then
      die_t L10N_ERR_PRESET_PARSE "Invalid preset '{1}': {2}" "$src_label" "$err_msg"
    fi
  else
    local code="${requested%.conf}"
    [[ "$code" =~ ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$ ]] || die_t L10N_ERR_PRESET_NAME "Invalid preset name: {1}" "$requested"
    fetch_pack_payload "preset" "${code}.conf" "$PRESET_BASE_URL" "$DEFAULT_PRESET_BASE_URL" "$FALLBACK_PRESET_BASE_URL" validate_preset_stream payload src_label err_msg || rc=$?
    case "$rc" in
      0) ;;
      2) die_t L10N_ERR_PRESET_URL "Invalid PRESET_BASE_URL: {1}" "$PRESET_BASE_URL" ;;
      3) die_t L10N_ERR_PRESET_PARSE "Invalid preset '{1}': {2}" "$src_label" "$err_msg" ;;
      4) die_t L10N_ERR_PRESET_HTTP "Plain HTTP is not allowed for PRESET_BASE_URL ('{1}'); use an HTTPS URL." "$PRESET_BASE_URL" ;;
      *) die_t L10N_ERR_PRESET_NOT_FOUND "Could not load preset '{1}' from '{2}'." "$requested" "$src_label" ;;
    esac
  fi

  parse_config_stream "$src_label" "apply" "" "false" "true" <<< "$payload"
  LOADED_PRESET_SOURCE="$src_label"
}

prompt_select_language() {
  [[ -z "$UI_LANG" ]] || return 0
  echo "Select language / 选择语言:"
  echo "  1) English (default)"
  echo "  2) 简体中文 (zh-cn)"
  local choice="" code=""
  while true; do
    read -r -p "Language / 语言 [1]: " choice
    choice="${choice:-1}"
    case "${choice,,}" in
      1|en|english)
        UI_LANG="en"
        return 0
        ;;
      2|zh-cn|zh_cn|zh)
        load_language_pack "zh-cn"
        return 0
        ;;
      *)
        if code="$(normalize_lang_code "$choice")"; then
          load_language_pack "$code"
          return 0
        fi
        warn "Enter 1, 2, or a language code (e.g. zh-cn) / 请输入 1、2 或语言代码（如 zh-cn）。"
        ;;
    esac
  done
}

# ==============================================================================
# CLI Usage & Argument Parsing
# ==============================================================================
usage_opt() {
  local flags="$1" key="$2" fallback="$3" desc=""
  fmt_msg desc "$key" "$fallback"
  printf '  %-27s %s\n' "$flags" "$desc"
}

usage() {
  echo_t L10N_USAGE_HEADER "Usage: sudo bash vps-setup.sh [OPTIONS]"
  echo ""
  echo_t L10N_USAGE_INTRO "Configurable Debian/Ubuntu VPS bootstrap script."
  echo_t L10N_USAGE_DEFAULT_MODE "By default, runs interactively with defaults shown in [brackets]."
  echo ""
  echo_t L10N_USAGE_SEC_OPTIONS "Options:"
  usage_opt "-c, --config FILE"             L10N_USAGE_OPT_CONFIG          "Load defaults from a config file (see vps.conf.example)"
  usage_opt "    --preset NAME|FILE|URL"    L10N_USAGE_OPT_PRESET          "Load preset from preset/ (e.g. recommended), file, or URL"
  usage_opt "    --preset-base-url URL"     L10N_USAGE_OPT_PRESET_BASE_URL "Base URL or directory for <name>.conf presets"
  usage_opt "    --non-interactive"         L10N_USAGE_OPT_NON_INTERACTIVE "Use config/flags/defaults without prompting"
  usage_opt "    --dry-run"                 L10N_USAGE_OPT_DRY_RUN         "Print resolved configuration and exit without changes"
  usage_opt "    --lang CODE"               L10N_USAGE_OPT_LANG            "UI language pack code (e.g. en, zh-cn; default: prompt/en)"
  usage_opt "    --lang-base-url URL"       L10N_USAGE_OPT_LANG_BASE_URL   "Base URL or directory for <lang>.lang packs"
  echo ""
  echo_t L10N_USAGE_SEC_USERS "  Users & Auth:"
  usage_opt "    --user NAME"               L10N_USAGE_OPT_USER            "Admin sudo username (default: auto from OS: debian/ubuntu)"
  usage_opt "    --password-file PATH"      L10N_USAGE_OPT_PASSWORD_FILE   "Read admin password from protected file or /dev/fd/N"
  usage_opt "    --nopasswd BOOL"           L10N_USAGE_OPT_NOPASSWD        "Passwordless sudo for admin user (true|false, default: true)"
  usage_opt "    --deploy-user NAME"        L10N_USAGE_OPT_DEPLOY_USER     "Non-privileged deploy username (default: deploy)"
  usage_opt "    --no-deploy-user"          L10N_USAGE_OPT_NO_DEPLOY_USER  "Skip creating a non-privileged deploy user"
  usage_opt "    --pubkey KEY"              L10N_USAGE_OPT_PUBKEY          "SSH public key string (or path to .pub file)"
  usage_opt "    --ssh-port PORT"           L10N_USAGE_OPT_SSH_PORT        "SSH port (default: 22)"
  usage_opt "    --disable-password-auth BOOL" L10N_USAGE_OPT_DISABLE_PW_AUTH "Ban SSH password auth (default: true)"
  usage_opt "    --root-login MODE"         L10N_USAGE_OPT_ROOT_LOGIN      "PermitRootLogin: no | prohibit-password | yes (default: no)"
  usage_opt "    --pq-kex MODE"             L10N_USAGE_OPT_PQ_KEX          "SSH key exchange mode (disable_unsafe | prepend | strict | off, default disable_unsafe)"
  echo ""
  echo_t L10N_USAGE_SEC_FIREWALL "  Firewall & Fail2ban:"
  usage_opt "    --firewall MODE"           L10N_USAGE_OPT_FIREWALL        "ufw | nftables-setup (flushes existing rules) | nftables-keep | none (default: ufw)"
  usage_opt "    --ports LIST"              L10N_USAGE_OPT_PORTS           "Extra ports to allow, e.g. \"80/tcp,443/tcp\" (bare port opens TCP+UDP)"
  usage_opt "    --no-fail2ban"             L10N_USAGE_OPT_NO_FAIL2BAN     "Do not install/configure fail2ban"
  echo ""
  echo_t L10N_USAGE_SEC_UPDATES "  Updates & Maintenance:"
  usage_opt "    --no-upgrade"              L10N_USAGE_OPT_NO_UPGRADE      "Skip initial apt-get update/upgrade"
  usage_opt "    --dist-upgrade"            L10N_USAGE_OPT_DIST_UPGRADE    "Use dist-upgrade instead of upgrade initially"
  usage_opt "    --no-common-tools"         L10N_USAGE_OPT_NO_COMMON_TOOLS "Skip installing common CLI tools"
  usage_opt "    --tools LIST"              L10N_USAGE_OPT_TOOLS           "Space-separated common tools to install"
  usage_opt "    --no-fetch-tool"           L10N_USAGE_OPT_NO_FETCH_TOOL   "Skip installing fastfetch/neofetch"
  usage_opt "    --no-unattended"           L10N_USAGE_OPT_NO_UNATTENDED   "Skip unattended-upgrades configuration"
  usage_opt "    --no-all-origins"          L10N_USAGE_OPT_NO_ALL_ORIGINS  "Only install security updates in unattended-upgrades (disable origin=*)"
  usage_opt "    --no-auto-reboot"          L10N_USAGE_OPT_NO_AUTO_REBOOT  "Disable automatic reboot after unattended upgrades"
  usage_opt "    --no-reboot-with-users"    L10N_USAGE_OPT_NO_REBOOT_USERS "Skip automatic reboot when users have active login sessions"
  usage_opt "    --upgrade-tz TZ"           L10N_USAGE_OPT_UPGRADE_TZ      "Reference timezone for upgrade window (default: Asia/Singapore)"
  usage_opt "    --upgrade-start HH:MM"     L10N_USAGE_OPT_UPGRADE_START   "Unattended upgrade start time in upgrade-tz (default: 04:00)"
  usage_opt "    --upgrade-delay MIN"       L10N_USAGE_OPT_UPGRADE_DELAY   "Random delay in minutes (default: 60)"
  usage_opt "    --reboot-time HH:MM"       L10N_USAGE_OPT_REBOOT_TIME     "Auto-reboot time in upgrade-tz (default: 05:30)"
  echo ""
  echo_t L10N_USAGE_SEC_SYSTEM "  System:"
  usage_opt "    --no-bbr"                  L10N_USAGE_OPT_NO_BBR          "Skip enabling TCP BBR"
  usage_opt "    --qdisc ALGO"              L10N_USAGE_OPT_QDISC           "Queue discipline: fq_codel | fq (default: fq_codel)"
  usage_opt "    --no-tcp-tuning"           L10N_USAGE_OPT_NO_TCP_TUNING   "Skip RAM-adaptive TCP buffers and connection sysctls"
  usage_opt "    --nofile-tuning"           L10N_USAGE_OPT_NOFILE_TUNING   "Configure PAM open-file limits in /etc/security/limits.d/ (default: false)"
  usage_opt "    --nofile-limit N"          L10N_USAGE_OPT_NOFILE_LIMIT    "Enable PAM nofile tuning and set soft limit (default: 65535)"
  usage_opt "    --swap SIZE"               L10N_USAGE_OPT_SWAP            "Target total swap size, e.g. 2G, 512M, 0 (default: 2G)"
  usage_opt "    --swappiness N"            L10N_USAGE_OPT_SWAPPINESS      "vm.swappiness: auto (60 w/ zram, 10 w/o), 0-200, or 'default'"
  usage_opt "    --zram MODE"               L10N_USAGE_OPT_ZRAM            "Compressed RAM swap: auto | true | false (default: auto)"
  usage_opt "    --zram-fraction F"         L10N_USAGE_OPT_ZRAM_FRACTION   "Fedora-style RAM fraction for zram (default: 1.0)"
  usage_opt "    --zram-max SIZE"           L10N_USAGE_OPT_ZRAM_MAX        "Maximum zram size cap (default: 4G)"
  usage_opt "    --no-log-limits"           L10N_USAGE_OPT_NO_LOG_LIMITS   "Skip journald (50M) and logrotate size caps"
  usage_opt "    --timezone TZ"             L10N_USAGE_OPT_TIMEZONE        "System timezone (default: America/Los_Angeles)"
  usage_opt "    --auto-timezone"           L10N_USAGE_OPT_AUTO_TIMEZONE   "Detect timezone via external IP lookup (api.ipapi.is / ip-api.com)"
  usage_opt "    --no-ntp"                  L10N_USAGE_OPT_NO_NTP          "Skip NTP setup"
  usage_opt "    --save-config FILE"        L10N_USAGE_OPT_SAVE_CONFIG     "Save resolved non-secret settings to FILE (omits passwords and SSH_PUBLIC_KEY)"
  usage_opt "-h, --help"                    L10N_USAGE_OPT_HELP            "Show this help"
}

parse_args() {
  # Pre-scan for --lang/--preset/--config so CLI flags override preset/config and messages localize early.
  local cli_lang="" cli_lang_base="" cli_preset_base=""
  local -a args=("$@")
  local i=0
  for ((i = 0; i < ${#args[@]}; i++)); do
    case "${args[$i]}" in
      -c|--config)
        (( i + 1 < ${#args[@]} )) || die_t L10N_ERR_ARG_CONFIG "--config requires a file path"
        CONFIG_FILE="${args[$((i + 1))]}"
        ((++i))
        ;;
      --config=*)
        CONFIG_FILE="${args[$i]#*=}"
        ;;
      --preset)
        (( i + 1 < ${#args[@]} )) || die_t L10N_ERR_ARG_PRESET "--preset requires a preset name, file path, or URL"
        PRESET_NAME="${args[$((i + 1))]}"
        ((++i))
        ;;
      --preset=*)
        PRESET_NAME="${args[$i]#*=}"
        ;;
      --preset-base-url)
        (( i + 1 < ${#args[@]} )) || die_t L10N_ERR_ARG_PRESET_BASE "--preset-base-url requires a URL or directory path"
        cli_preset_base="${args[$((i + 1))]}"
        ((++i))
        ;;
      --preset-base-url=*)
        cli_preset_base="${args[$i]#*=}"
        ;;
      --lang)
        (( i + 1 < ${#args[@]} )) || die_t L10N_ERR_ARG_LANG "--lang requires a language code"
        cli_lang="${args[$((i + 1))]}"
        ((++i))
        ;;
      --lang=*)
        cli_lang="${args[$i]#*=}"
        ;;
      --lang-base-url)
        (( i + 1 < ${#args[@]} )) || die_t L10N_ERR_ARG_LANG_BASE "--lang-base-url requires a URL or directory path"
        cli_lang_base="${args[$((i + 1))]}"
        ((++i))
        ;;
      --lang-base-url=*)
        cli_lang_base="${args[$i]#*=}"
        ;;
    esac
  done

  [[ -n "$cli_lang_base" ]] && LANG_BASE_URL="$cli_lang_base"
  [[ -n "$cli_preset_base" ]] && PRESET_BASE_URL="$cli_preset_base"
  [[ -n "$cli_lang" ]] && load_language_pack "$cli_lang"

  if [[ -n "$PRESET_NAME" ]]; then
    load_preset "$PRESET_NAME"
    [[ -n "$cli_preset_base" ]] && PRESET_BASE_URL="$cli_preset_base"
  fi

  if [[ -n "$CONFIG_FILE" ]]; then
    load_config_file "$CONFIG_FILE"
  fi

  [[ -n "$cli_lang_base" ]] && LANG_BASE_URL="$cli_lang_base"
  [[ -n "$cli_preset_base" ]] && PRESET_BASE_URL="$cli_preset_base"
  [[ -n "$cli_lang" ]] && UI_LANG="$cli_lang"

  if [[ -n "$UI_LANG" ]]; then
    local norm_lang=""
    norm_lang="$(normalize_lang_code "$UI_LANG" || printf '%s' "$UI_LANG")"
    if [[ "$norm_lang" != "$LOADED_UI_LANG" || "$LANG_BASE_URL" != "$LOADED_LANG_BASE" ]]; then
      load_language_pack "$UI_LANG"
    fi
  fi

  require_arg() {
    (( $2 >= 2 )) || die_t L10N_ERR_ARG_MISSING "Option '{1}' requires a value" "$1"
  }

  while [[ $# -gt 0 ]]; do
    case "$1" in
      -c|--config) shift 2 ;;
      --config=*) shift ;;
      --preset) shift 2 ;;
      --preset=*) shift ;;
      --preset-base-url) shift 2 ;;
      --preset-base-url=*) shift ;;
      --lang) shift 2 ;;
      --lang=*) shift ;;
      --lang-base-url) shift 2 ;;
      --lang-base-url=*) shift ;;
      --non-interactive)
        INTERACTIVE="false"
        PROMPT_ADMIN_PASSWORD="false"
        PROMPT_MISSING_SSH_KEY="false"
        shift
        ;;
      --dry-run) DRY_RUN="true"; shift ;;
      --user) require_arg "$1" $#; ADMIN_USER="$2"; shift 2 ;;
      --password|--password=*)
        die_t L10N_ERR_ARG_PASSWORD_DISABLED "--password is disabled because CLI arguments expose credentials in process listings and shell history; use --password-file PATH (or /dev/fd/N), or omit for TTY prompt."
        ;;
      --password-file)
        [[ $# -ge 2 ]] || die_t L10N_ERR_PASSWORD_FILE_NEED_PATH "--password-file requires a path or descriptor"
        read_secret_file ADMIN_PASSWORD "$2"
        shift 2
        ;;
      --password-file=*)
        read_secret_file ADMIN_PASSWORD "${1#*=}"
        shift
        ;;
      --nopasswd) require_arg "$1" $#; ADMIN_NOPASSWD="$(normalize_bool "$2")" || die_t L10N_ERR_ARG_INVALID_NOPASSWD "Invalid --nopasswd: {1}" "$2"; shift 2 ;;
      --deploy-user) require_arg "$1" $#; CREATE_DEPLOY_USER="true"; DEPLOY_USER="$2"; shift 2 ;;
      --no-deploy-user) CREATE_DEPLOY_USER="false"; shift ;;
      --pubkey) require_arg "$1" $#; SSH_PUBLIC_KEY="$2"; shift 2 ;;
      --ssh-port) require_arg "$1" $#; SSH_PORT="$2"; shift 2 ;;
      --disable-password-auth) require_arg "$1" $#; DISABLE_PASSWORD_AUTH="$(normalize_bool "$2")" || die_t L10N_ERR_ARG_INVALID_BOOL "Invalid bool: {1}" "$2"; shift 2 ;;
      --root-login) require_arg "$1" $#; PERMIT_ROOT_LOGIN="$2"; shift 2 ;;
      --pq-kex)
        [[ $# -ge 2 ]] || die_t L10N_ERR_VAL_SSH_PQ_KEX "Invalid SSH_PQ_KEX '{1}'. Choose disable_unsafe, prepend, strict, or off." ""
        SSH_PQ_KEX="$2"; shift 2
        ;;
      --pq-kex=*) SSH_PQ_KEX="${1#*=}"; shift ;;
      --firewall) require_arg "$1" $#; FIREWALL_MODE="$2"; shift 2 ;;
      --ports) require_arg "$1" $#; EXTRA_PORTS="$2"; shift 2 ;;
      --no-fail2ban) ENABLE_FAIL2BAN="false"; shift ;;
      --no-upgrade) RUN_APT_UPGRADE="false"; shift ;;
      --dist-upgrade) APT_DIST_UPGRADE="true"; shift ;;
      --no-common-tools) INSTALL_COMMON_TOOLS="false"; shift ;;
      --tools) require_arg "$1" $#; COMMON_TOOLS="$2"; INSTALL_COMMON_TOOLS="true"; shift 2 ;;
      --no-fetch-tool) INSTALL_FETCH_TOOL="false"; shift ;;
      --no-unattended) ENABLE_UNATTENDED="false"; shift ;;
      --no-all-origins) UNATTENDED_ALL_ORIGINS="false"; shift ;;
      --no-auto-reboot) UNATTENDED_AUTO_REBOOT="false"; shift ;;
      --no-reboot-with-users) UNATTENDED_REBOOT_WITH_USERS="false"; shift ;;
      --upgrade-tz) require_arg "$1" $#; UPGRADE_WINDOW_TZ="$2"; shift 2 ;;
      --upgrade-start) require_arg "$1" $#; UPGRADE_START_HHMM="$2"; shift 2 ;;
      --upgrade-delay) require_arg "$1" $#; UPGRADE_RANDOM_MIN="$2"; shift 2 ;;
      --reboot-time) require_arg "$1" $#; REBOOT_HHMM="$2"; shift 2 ;;
      --no-bbr) ENABLE_BBR="false"; shift ;;
      --qdisc) require_arg "$1" $#; QDISC_ALGO="$2"; shift 2 ;;
      --no-tcp-tuning) ENABLE_TCP_BUFFER_TUNING="false"; shift ;;
      --nofile-tuning) ENABLE_NOFILE_TUNING="true"; shift ;;
      --no-nofile-tuning) ENABLE_NOFILE_TUNING="false"; shift ;;
      --nofile-limit)
        [[ $# -ge 2 ]] || die_t L10N_ERR_VAL_NOFILE_LIMIT "Invalid NOFILE_LIMIT: {1} (expected integer 1024..10485760)" ""
        NOFILE_LIMIT="$2"; ENABLE_NOFILE_TUNING="true"; shift 2
        ;;
      --nofile-limit=*) NOFILE_LIMIT="${1#*=}"; ENABLE_NOFILE_TUNING="true"; shift ;;
      --swap) require_arg "$1" $#; SWAP_SIZE="$2"; shift 2 ;;
      --swappiness) require_arg "$1" $#; SWAPPINESS="$2"; shift 2 ;;
      --zram) require_arg "$1" $#; ENABLE_ZRAM="$2"; shift 2 ;;
      --zram-fraction) require_arg "$1" $#; ZRAM_FRACTION="$2"; shift 2 ;;
      --zram-max) require_arg "$1" $#; ZRAM_MAX_SIZE="$2"; shift 2 ;;
      --no-log-limits) ENABLE_LOG_LIMITS="false"; shift ;;
      --timezone) require_arg "$1" $#; TIMEZONE="$2"; AUTO_TIMEZONE="false"; shift 2 ;;
      --auto-timezone) AUTO_TIMEZONE="true"; shift ;;
      --no-ntp) ENABLE_NTP="false"; shift ;;
      --save-config) require_arg "$1" $#; SAVE_CONFIG_PATH="$2"; shift 2 ;;
      -h|--help) usage; exit 0 ;;
      *) die_t L10N_ERR_ARG_UNKNOWN "Unknown option: {1} (use --help for usage)" "$1" ;;
    esac
  done
}

# ==============================================================================
# SSH Key Discovery & Interactive Prompts
# ==============================================================================
discover_or_prompt_ssh_keys() {
  local found_keys=""
  local source_desc=""

  if [[ -n "$SSH_PUBLIC_KEY" ]]; then
    if [[ -r "$SSH_PUBLIC_KEY" ]]; then
      found_keys="$(extract_valid_keys_from_file "$SSH_PUBLIC_KEY")"
      fmt_msg source_desc L10N_SSH_SOURCE_FILE "file {1}" "$SSH_PUBLIC_KEY"
    elif validate_pubkey_line "$SSH_PUBLIC_KEY"; then
      found_keys="$SSH_PUBLIC_KEY"
      fmt_msg source_desc L10N_SSH_SOURCE_PARAM "provided parameter"
    else
      die_t L10N_ERR_INVALID_PUBKEY "Provided SSH_PUBLIC_KEY is not a valid SSH public key or readable file."
    fi
  fi

  if [[ -z "$found_keys" && -n "${SUDO_USER:-}" && "${SUDO_USER}" != "root" ]]; then
    local sudo_home
    sudo_home="$(getent passwd "$SUDO_USER" | cut -d: -f6 || true)"
    if [[ -n "$sudo_home" && -r "$sudo_home/.ssh/authorized_keys" ]]; then
      found_keys="$(extract_valid_keys_from_file "$sudo_home/.ssh/authorized_keys")"
      [[ -n "$found_keys" ]] && source_desc="$sudo_home/.ssh/authorized_keys"
    fi
  fi

  if [[ -z "$found_keys" && -r /root/.ssh/authorized_keys ]]; then
    found_keys="$(extract_valid_keys_from_file /root/.ssh/authorized_keys)"
    [[ -n "$found_keys" ]] && source_desc="/root/.ssh/authorized_keys"
  fi

  if [[ -n "$found_keys" ]]; then
    info_t L10N_INFO_SSH_KEYS_FOUND "Found SSH public key(s) in {1}:" "$source_desc"
    show_key_fingerprints "$found_keys"
    if [[ "$INTERACTIVE" == "true" ]]; then
      local use_found="true"
      prompt_bool_t use_found "true" L10N_PROMPT_USE_FOUND_KEYS "Use these SSH public key(s) for user login?"
      if [[ "$use_found" != "true" ]]; then
        found_keys=""
      else
        local add_more="false"
        prompt_bool_t add_more "false" L10N_PROMPT_ADD_MORE_KEYS "Paste an additional SSH public key too?"
        if [[ "$add_more" == "true" ]]; then
          found_keys="${found_keys}"$'\n'"$(prompt_paste_pubkey)"
        fi
      fi
    fi
  else
    warn_t L10N_WARN_NO_SSH_KEYS "No existing SSH public key found in /root/.ssh/authorized_keys."
    if [[ "$INTERACTIVE" == "true" ]] || [[ "$PROMPT_MISSING_SSH_KEY" == "true" && -t 0 ]]; then
      found_keys="$(prompt_paste_pubkey)"
    elif [[ "$DISABLE_PASSWORD_AUTH" == "true" ]]; then
      die_t L10N_ERR_NO_PUBKEY_NONINTERACTIVE "No SSH public key found and running non-interactively; provide --pubkey to safely disable password login."
    fi
  fi

  RESOLVED_SSH_KEYS="$found_keys"
  audit_user_ssh_keys_advisory "$RESOLVED_SSH_KEYS"
}

prompt_paste_pubkey() {
  local keys="" prompt_msg=""
  fmt_msg prompt_msg L10N_PROMPT_PASTE_PUBKEY "Paste an SSH public key (e.g. ssh-ed25519 AAAA...): "
  while true; do
    printf '%s' "$prompt_msg" >&2
    local line=""
    IFS= read -r line || true
    line="${line%$'\r'}"
    if validate_pubkey_line "$line"; then
      keys="$line"
      ok_t L10N_OK_PUBKEY_ACCEPTED "Valid SSH key accepted." >&2
      break
    fi
    warn_t L10N_WARN_INVALID_PUBKEY_FORMAT "Invalid SSH public key format. Please paste a valid public key line."
  done
  printf '%s' "$keys"
}

prompt_admin_password_if_needed() {
  if [[ -z "$ADMIN_PASSWORD" ]]; then
    local set_pw="false"
    local pw_required="false"
    if [[ "$ADMIN_NOPASSWD" == "false" ]] && ! user_has_usable_password "$ADMIN_USER"; then
      info_t L10N_INFO_SUDO_NEEDS_PW "Since passwordless sudo is disabled, '{1}' needs a password for sudo." "$ADMIN_USER"
      set_pw="true"
      pw_required="true"
    fi
    prompt_bool_t set_pw "$set_pw" L10N_PROMPT_ADMIN_SET_PW "Set/update login password for '{1}'?" "$ADMIN_USER"
    if [[ "$set_pw" == "true" ]]; then
      prompt_secret_t ADMIN_PASSWORD "$pw_required" L10N_PROMPT_ENTER_PW "Enter password for '{1}'" "$ADMIN_USER"
    elif [[ "$pw_required" == "true" ]]; then
      die_t L10N_ERR_NOPASSWD_NEEDS_PW "Cannot disable NOPASSWD sudo for '{1}' without a password." "$ADMIN_USER"
    fi
  fi
}

gather_interactive_options() {
  step_t L10N_STEP_INTERACTIVE_CONFIG "Interactive Configuration"

  while true; do
    prompt_val_t ADMIN_USER "$ADMIN_USER" L10N_PROMPT_ADMIN_USER "Admin sudo username"
    validate_username "$ADMIN_USER" && break
    warn_t L10N_WARN_INVALID_USERNAME "Invalid username '{1}' (lowercase alphanumeric/underscore/hyphen, not root)." "$ADMIN_USER"
  done

  prompt_bool_t ADMIN_NOPASSWD "$ADMIN_NOPASSWD" L10N_PROMPT_ADMIN_NOPASSWD "Grant passwordless sudo (NOPASSWD) to '{1}'?" "$ADMIN_USER"

  prompt_admin_password_if_needed

  prompt_bool_t CREATE_DEPLOY_USER "$CREATE_DEPLOY_USER" L10N_PROMPT_CREATE_DEPLOY "Create a non-privileged deploy user (no sudo)?"
  if [[ "$CREATE_DEPLOY_USER" == "true" ]]; then
    while true; do
      prompt_val_t DEPLOY_USER "$DEPLOY_USER" L10N_PROMPT_DEPLOY_USER "Deploy username"
      if validate_username "$DEPLOY_USER" && [[ "$DEPLOY_USER" != "$ADMIN_USER" ]]; then
        break
      fi
      warn_t L10N_WARN_INVALID_DEPLOY_USER "Invalid deploy username (must differ from '{1}' and not be 'root')." "$ADMIN_USER"
    done
    local set_dpw="false"
    prompt_bool_t set_dpw "false" L10N_PROMPT_DEPLOY_SET_PW "Set password for '{1}'? (No = SSH key only)" "$DEPLOY_USER"
    if [[ "$set_dpw" == "true" ]]; then
      prompt_secret_t DEPLOY_PASSWORD "false" L10N_PROMPT_ENTER_PW "Enter password for '{1}'" "$DEPLOY_USER"
    fi
  fi

  discover_or_prompt_ssh_keys

  if [[ "$CREATE_DEPLOY_USER" == "true" && -n "$RESOLVED_SSH_KEYS" ]]; then
    prompt_bool_t DEPLOY_SHARE_SSH_KEY "$DEPLOY_SHARE_SSH_KEY" L10N_PROMPT_DEPLOY_SHARE_KEY "Install the same SSH key(s) for '{1}'?" "$DEPLOY_USER"
  fi

  while true; do
    prompt_val_t SSH_PORT "$SSH_PORT" L10N_PROMPT_SSH_PORT "SSH port"
    validate_port "$SSH_PORT" && break
    warn_t L10N_WARN_INVALID_PORT_RANGE "Port must be 1..65535."
  done

  prompt_bool_t DISABLE_PASSWORD_AUTH "$DISABLE_PASSWORD_AUTH" L10N_PROMPT_DISABLE_PW_AUTH "Disable SSH password authentication (key-only)?"

  while true; do
    prompt_val_t PERMIT_ROOT_LOGIN "$PERMIT_ROOT_LOGIN" L10N_PROMPT_ROOT_LOGIN "Root SSH login policy (no | prohibit-password | yes)"
    case "$PERMIT_ROOT_LOGIN" in
      no|prohibit-password|yes) break ;;
      *) warn_t L10N_WARN_CHOOSE_ROOT_LOGIN "Choose: no, prohibit-password, or yes." ;;
    esac
  done

  while true; do
    echo_t L10N_PQ_KEX_MENU_TITLE "SSH key exchange options"
    echo_t L10N_PQ_KEX_MENU_1 "  1) prepend - Offer PQ-hybrid KEX with classical compatibility"
    echo_t L10N_PQ_KEX_MENU_2 "  2) strict  - Require PQ-hybrid KEX only (rejects clients without sntrup761/mlkem768)"
    echo_t L10N_PQ_KEX_MENU_3 "  3) off     - Leave existing KexAlgorithms configuration untouched"
    echo_t L10N_PQ_KEX_MENU_4 "  4) disable_unsafe - Exclude SHA-1, <=2048-bit DH & 256-bit curves (keeps PQ + P-384/P-521) (default)"
    prompt_val_t SSH_PQ_KEX "${SSH_PQ_KEX,,}" L10N_PROMPT_SSH_PQ_KEX "SSH key exchange mode"
    case "${SSH_PQ_KEX,,}" in
      1|prepend) SSH_PQ_KEX="prepend"; break ;;
      2|strict)  SSH_PQ_KEX="strict"; break ;;
      3|off)     SSH_PQ_KEX="off"; break ;;
      4|disable_unsafe) SSH_PQ_KEX="disable_unsafe"; break ;;
      *) warn_t L10N_WARN_CHOOSE_SSH_PQ_KEX "Choose disable_unsafe, prepend, strict, or off." ;;
    esac
  done

  while true; do
    echo_t L10N_FW_MENU_TITLE "Firewall options:"
    echo_t L10N_FW_MENU_1 "  1) ufw            - Install & enable UFW (deny incoming, allow SSH + extra ports)"
    echo_t L10N_FW_MENU_2 "  2) nftables-setup - Install & configure /etc/nftables.conf (WARNING: flushes all existing rulesets)"
    echo_t L10N_FW_MENU_3 "  3) nftables-keep  - Do not install UFW; leave existing nftables untouched"
    echo_t L10N_FW_MENU_4 "  4) none           - Skip firewall configuration"
    prompt_val_t FIREWALL_MODE "$FIREWALL_MODE" L10N_PROMPT_FIREWALL_MODE "Firewall mode"
    case "$FIREWALL_MODE" in
      1) FIREWALL_MODE="ufw"; break ;;
      2) FIREWALL_MODE="nftables-setup"; break ;;
      3) FIREWALL_MODE="nftables-keep"; break ;;
      4) FIREWALL_MODE="none"; break ;;
      ufw|nftables-setup|nftables-keep|none) break ;;
      *) warn_t L10N_WARN_INVALID_FIREWALL "Invalid firewall choice." ;;
    esac
  done

  if [[ "$FIREWALL_MODE" == "ufw" || "$FIREWALL_MODE" == "nftables-setup" ]]; then
    local -a _checked_ports=()
    while true; do
      prompt_val_t EXTRA_PORTS "$EXTRA_PORTS" L10N_PROMPT_EXTRA_PORTS "Extra firewall ports to allow (e.g. 80/tcp,443/tcp or blank)"
      parse_extra_ports "$EXTRA_PORTS" "$FIREWALL_MODE" _checked_ports && break
      warn_t L10N_WARN_INVALID_EXTRA_PORTS "Invalid EXTRA_PORTS '{1}' for {2} (use comma-separated port/proto like 80/tcp,443/tcp)." "$EXTRA_PORTS" "$FIREWALL_MODE"
    done
  fi

  prompt_bool_t ENABLE_FAIL2BAN "$ENABLE_FAIL2BAN" L10N_PROMPT_FAIL2BAN "Install and configure Fail2ban for SSH?"
  prompt_bool_t RUN_APT_UPGRADE "$RUN_APT_UPGRADE" L10N_PROMPT_APT_UPGRADE "Run apt update & upgrade now?"
  prompt_bool_t INSTALL_COMMON_TOOLS "$INSTALL_COMMON_TOOLS" L10N_PROMPT_COMMON_TOOLS "Install common CLI tools ({1})?" "$COMMON_TOOLS"
  prompt_bool_t INSTALL_FETCH_TOOL "$INSTALL_FETCH_TOOL" L10N_PROMPT_FETCH_TOOL "Install system fetch tool (fastfetch or neofetch, auto-selected after apt update)?"
  prompt_bool_t ENABLE_UNATTENDED "$ENABLE_UNATTENDED" L10N_PROMPT_UNATTENDED "Configure unattended-upgrades?"

  if [[ "$ENABLE_UNATTENDED" == "true" ]]; then
    prompt_bool_t UNATTENDED_ALL_ORIGINS "$UNATTENDED_ALL_ORIGINS" L10N_PROMPT_UNATTENDED_ORIGINS "Include non-security updates (origin=*)?"
    prompt_bool_t UNATTENDED_AUTO_REBOOT "$UNATTENDED_AUTO_REBOOT" L10N_PROMPT_AUTO_REBOOT "Enable automatic reboot when required?"
    prompt_val_t UPGRADE_WINDOW_TZ "$UPGRADE_WINDOW_TZ" L10N_PROMPT_UPGRADE_WINDOW_TZ "Reference timezone for upgrade window (e.g. Asia/Singapore for UTC+8, or local)"
    prompt_val_t UPGRADE_START_HHMM "$UPGRADE_START_HHMM" L10N_PROMPT_UPGRADE_START "Unattended upgrade start time (HH:MM in {1})" "$UPGRADE_WINDOW_TZ"
    prompt_val_t UPGRADE_RANDOM_MIN "$UPGRADE_RANDOM_MIN" L10N_PROMPT_UPGRADE_DELAY "Randomized delay in minutes"
    if [[ "$UNATTENDED_AUTO_REBOOT" == "true" ]]; then
      prompt_bool_t UNATTENDED_REBOOT_WITH_USERS "$UNATTENDED_REBOOT_WITH_USERS" L10N_PROMPT_REBOOT_WITH_USERS "Allow automatic reboot even when user sessions are active?"
      prompt_val_t REBOOT_HHMM "$REBOOT_HHMM" L10N_PROMPT_REBOOT_TIME "Automatic reboot time (HH:MM in {1})" "$UPGRADE_WINDOW_TZ"
    fi
  fi

  prompt_bool_t ENABLE_BBR "$ENABLE_BBR" L10N_PROMPT_ENABLE_BBR "Enable TCP BBR congestion control?"
  if [[ "$ENABLE_BBR" == "true" ]]; then
    while true; do
      prompt_val_t QDISC_ALGO "$QDISC_ALGO" L10N_PROMPT_QDISC "Queue discipline for BBR (fq_codel | fq)"
      case "$QDISC_ALGO" in
        fq_codel|fq) break ;;
        *) warn_t L10N_WARN_CHOOSE_QDISC "Choose 'fq_codel' or 'fq'." ;;
      esac
    done
  fi
  prompt_bool_t ENABLE_TCP_BUFFER_TUNING "$ENABLE_TCP_BUFFER_TUNING" L10N_PROMPT_TCP_TUNING "Auto-tune TCP buffers and connection limits based on detected RAM size?"
  prompt_bool_t ENABLE_NOFILE_TUNING "$ENABLE_NOFILE_TUNING" L10N_PROMPT_NOFILE_TUNING "Raise PAM shell/session open-file limits (/etc/security/limits.d/)?"
  if [[ "$ENABLE_NOFILE_TUNING" == "true" ]]; then
    while true; do
      prompt_val_t NOFILE_LIMIT "$NOFILE_LIMIT" L10N_PROMPT_NOFILE_LIMIT "Soft open-file limit (nofile)"
      validate_nofile_limit "$NOFILE_LIMIT" && break
      warn_t L10N_ERR_VAL_NOFILE_LIMIT "Invalid NOFILE_LIMIT: {1} (expected integer 1024..10485760)" "$NOFILE_LIMIT"
    done
  fi
  prompt_val_t SWAP_SIZE "$SWAP_SIZE" L10N_PROMPT_SWAP_SIZE "Target total swap size (e.g. 2G, 512M, or 0 to skip)"
  while true; do
    prompt_val_t ENABLE_ZRAM "$ENABLE_ZRAM" L10N_PROMPT_ZRAM "Install zram compressed RAM swap (auto | true | false)"
    case "${ENABLE_ZRAM,,}" in
      auto|true|false) ENABLE_ZRAM="${ENABLE_ZRAM,,}"; break ;;
      *) warn_t L10N_WARN_CHOOSE_ZRAM "Choose 'auto', 'true', or 'false'." ;;
    esac
  done
  if [[ "$ENABLE_ZRAM" != "false" ]]; then
    prompt_val_t ZRAM_FRACTION "$ZRAM_FRACTION" L10N_PROMPT_ZRAM_FRACTION "Zram RAM fraction (Fedora-style multiplier, e.g. 1.0, 0.5)"
    prompt_val_t ZRAM_MAX_SIZE "$ZRAM_MAX_SIZE" L10N_PROMPT_ZRAM_MAX "Max zram size cap (e.g. 4G, 2048M, or 0 for uncapped)"
  fi
  prompt_val_t SWAPPINESS "$SWAPPINESS" L10N_PROMPT_SWAPPINESS "vm.swappiness (auto = 60 w/ zram or 10 w/o, 0-200, or 'default')"
  prompt_bool_t ENABLE_LOG_LIMITS "$ENABLE_LOG_LIMITS" L10N_PROMPT_LOG_LIMITS "Limit journald ({1}) and tighten logrotate to protect /var/log?" "$JOURNAL_MAX_USE"

  local use_geoip="false"
  [[ "$AUTO_TIMEZONE" == "true" ]] && use_geoip="true"
  if [[ "$AUTO_TIMEZONE" != "false" ]]; then
    prompt_bool_t use_geoip "$use_geoip" L10N_PROMPT_AUTO_GEOIP_TZ "Detect timezone automatically via external IP service (api.ipapi.is / ip-api.com)?"
  fi
  if [[ "$use_geoip" == "true" ]] && detect_timezone_by_ip; then
    ok_t L10N_OK_SELECTED_TZ "Selected timezone: {1}" "$TIMEZONE"
  else
    prompt_val_t TIMEZONE "$TIMEZONE" L10N_PROMPT_TIMEZONE "System timezone (e.g. America/Los_Angeles, UTC)"
  fi

  prompt_bool_t ENABLE_NTP "$ENABLE_NTP" L10N_PROMPT_ENABLE_NTP "Enable systemd-timesyncd NTP time sync?"
}

validate_bool_settings() {
  local _vbs_var _vbs_norm
  for _vbs_var in \
    ADMIN_NOPASSWD \
    CREATE_DEPLOY_USER \
    DEPLOY_SHARE_SSH_KEY \
    DISABLE_PASSWORD_AUTH \
    ENABLE_FAIL2BAN \
    RUN_APT_UPGRADE \
    APT_DIST_UPGRADE \
    INSTALL_COMMON_TOOLS \
    INSTALL_FETCH_TOOL \
    ENABLE_UNATTENDED \
    UNATTENDED_ALL_ORIGINS \
    UNATTENDED_AUTO_REBOOT \
    UNATTENDED_REBOOT_WITH_USERS \
    ENABLE_BBR \
    ENABLE_TCP_BUFFER_TUNING \
    ENABLE_NOFILE_TUNING \
    ENABLE_LOG_LIMITS \
    ENABLE_NTP \
    INTERACTIVE \
    PROMPT_ADMIN_PASSWORD \
    PROMPT_MISSING_SSH_KEY \
    DRY_RUN; do
    if ! _vbs_norm="$(normalize_bool "${!_vbs_var}")"; then
      die_t L10N_ERR_VAL_BOOL "Invalid {1}: {2} (expected true or false)" "$_vbs_var" "${!_vbs_var}"
    fi
    printf -v "$_vbs_var" '%s' "$_vbs_norm"
  done

  if [[ "${AUTO_TIMEZONE,,}" == "ask" ]]; then
    AUTO_TIMEZONE="ask"
  elif _vbs_norm="$(normalize_bool "$AUTO_TIMEZONE")"; then
    AUTO_TIMEZONE="$_vbs_norm"
  else
    die_t L10N_ERR_VAL_AUTO_TIMEZONE "Invalid AUTO_TIMEZONE: {1} (expected ask, true, or false)" "$AUTO_TIMEZONE"
  fi
}

validate_all_inputs() {
  validate_bool_settings
  validate_username "$ADMIN_USER" || die_t L10N_ERR_VAL_ADMIN_USER "Invalid ADMIN_USER: {1}" "$ADMIN_USER"
  if [[ "$CREATE_DEPLOY_USER" == "true" ]]; then
    validate_username "$DEPLOY_USER" || die_t L10N_ERR_VAL_DEPLOY_USER "Invalid DEPLOY_USER: {1}" "$DEPLOY_USER"
    [[ "$DEPLOY_USER" != "$ADMIN_USER" ]] || die_t L10N_ERR_VAL_DEPLOY_EQUALS_ADMIN "DEPLOY_USER cannot equal ADMIN_USER"
  fi
  if [[ "$ADMIN_NOPASSWD" == "false" && -z "$ADMIN_PASSWORD" ]]; then
    if (( EUID == 0 )); then
      user_has_usable_password "$ADMIN_USER" || die_t L10N_ERR_NOPASSWD_NEEDS_PW_CLI "Cannot disable NOPASSWD sudo for '{1}' without a password (provide --password-file or ADMIN_PASSWORD)." "$ADMIN_USER"
    elif ! id "$ADMIN_USER" >/dev/null 2>&1; then
      die_t L10N_ERR_NOPASSWD_NEEDS_PW_CLI "Cannot disable NOPASSWD sudo for '{1}' without a password (provide --password-file or ADMIN_PASSWORD)." "$ADMIN_USER"
    fi
  fi
  validate_port "$SSH_PORT" || die_t L10N_ERR_VAL_SSH_PORT "Invalid SSH_PORT: {1}" "$SSH_PORT"
  case "$PERMIT_ROOT_LOGIN" in
    no|prohibit-password|yes) ;;
    *) die_t L10N_ERR_VAL_ROOT_LOGIN "Invalid PERMIT_ROOT_LOGIN: {1}" "$PERMIT_ROOT_LOGIN" ;;
  esac
  case "${SSH_PQ_KEX,,}" in
    disable_unsafe|prepend|strict|off) SSH_PQ_KEX="${SSH_PQ_KEX,,}" ;;
    *) die_t L10N_ERR_VAL_SSH_PQ_KEX "Invalid SSH_PQ_KEX '{1}'. Choose disable_unsafe, prepend, strict, or off." "$SSH_PQ_KEX" ;;
  esac
  case "$FIREWALL_MODE" in
    ufw|nftables-setup|nftables-keep|none) ;;
    *) die_t L10N_ERR_VAL_FIREWALL "Invalid FIREWALL_MODE: {1}" "$FIREWALL_MODE" ;;
  esac
  if [[ "$FIREWALL_MODE" == "ufw" || "$FIREWALL_MODE" == "nftables-setup" || -n "$EXTRA_PORTS" ]]; then
    local -a _validated_ports=()
    local _port_mode="$FIREWALL_MODE"
    [[ "$_port_mode" == "ufw" || "$_port_mode" == "nftables-setup" ]] || _port_mode="ufw"
    parse_extra_ports "$EXTRA_PORTS" "$_port_mode" _validated_ports || die_t L10N_ERR_VAL_EXTRA_PORTS "Invalid EXTRA_PORTS '{1}' for {2} (expected comma-separated ports like 80/tcp,443/tcp)" "$EXTRA_PORTS" "$FIREWALL_MODE"
  fi
  if [[ "$ENABLE_FAIL2BAN" == "true" ]]; then
    validate_fail2ban_duration "$FAIL2BAN_BANTIME" "true" || die_t L10N_ERR_VAL_F2B_BANTIME "Invalid FAIL2BAN_BANTIME: {1} (expected e.g. 1h, 10m, 3600, or -1)" "$FAIL2BAN_BANTIME"
    validate_fail2ban_duration "$FAIL2BAN_FINDTIME" "false" || die_t L10N_ERR_VAL_F2B_FINDTIME "Invalid FAIL2BAN_FINDTIME: {1} (expected positive duration e.g. 10m, 600)" "$FAIL2BAN_FINDTIME"
    validate_fail2ban_maxretry "$FAIL2BAN_MAXRETRY" || die_t L10N_ERR_VAL_F2B_MAXRETRY "Invalid FAIL2BAN_MAXRETRY: {1} (expected positive integer >= 1)" "$FAIL2BAN_MAXRETRY"
  fi
  if [[ "$INSTALL_COMMON_TOOLS" == "true" && -n "${COMMON_TOOLS// }" ]]; then
    [[ "$COMMON_TOOLS" != *$'\n'* ]] || die_t L10N_ERR_VAL_TOOLS_MULTILINE "Invalid COMMON_TOOLS: multiline values are not allowed"
    local -a _tools=()
    local _t
    read -ra _tools <<< "$COMMON_TOOLS"
    for _t in "${_tools[@]}"; do
      [[ "$_t" =~ ^[a-zA-Z0-9][a-zA-Z0-9.+:=/-]*$ ]] || die_t L10N_ERR_VAL_TOOLS_TOKEN "Invalid package token in COMMON_TOOLS: '{1}'" "$_t"
    done
  fi
  case "$QDISC_ALGO" in
    fq_codel|fq) ;;
    *) die_t L10N_ERR_VAL_QDISC "Invalid QDISC_ALGO: {1} (expected fq_codel or fq)" "$QDISC_ALGO" ;;
  esac
  validate_nofile_limit "$NOFILE_LIMIT" || die_t L10N_ERR_VAL_NOFILE_LIMIT "Invalid NOFILE_LIMIT: {1} (expected integer 1024..10485760)" "$NOFILE_LIMIT"
  NOFILE_LIMIT="$(( 10#$NOFILE_LIMIT ))"
  case "${ENABLE_ZRAM,,}" in
    auto|true|false) ENABLE_ZRAM="${ENABLE_ZRAM,,}" ;;
    *) die_t L10N_ERR_VAL_ZRAM "Invalid ENABLE_ZRAM: {1} (expected auto, true, or false)" "$ENABLE_ZRAM" ;;
  esac
  if ! awk -v f="$ZRAM_FRACTION" 'BEGIN {exit (f ~ /^([0-9]+([.][0-9]+)?|[.][0-9]+)$/ && f > 0 && f <= 2.0) ? 0 : 1}'; then
    die_t L10N_ERR_VAL_ZRAM_FRACTION "Invalid ZRAM_FRACTION: {1} (expected decimal >0 and <=2.0, e.g. 1.0 or 0.5)" "$ZRAM_FRACTION"
  fi
  parse_size_to_mib "$ZRAM_MAX_SIZE" >/dev/null || die_t L10N_ERR_VAL_ZRAM_MAX "Invalid ZRAM_MAX_SIZE: {1} (use e.g. 4G, 2048M, 0)" "$ZRAM_MAX_SIZE"
  [[ "$ZRAM_ALGO" =~ ^[a-zA-Z0-9_-]+$ ]] || die_t L10N_ERR_VAL_ZRAM_ALGO "Invalid ZRAM_ALGO: {1}" "$ZRAM_ALGO"
  if [[ "$ENABLE_ZRAM" != "false" ]] && ! zram_algo_supported "$ZRAM_ALGO"; then
    local avail_zram_algos=""
    avail_zram_algos="$(tr -d '[]' < /sys/block/zram0/comp_algorithm 2>/dev/null || true)"
    die_t L10N_ERR_VAL_ZRAM_ALGO_UNSUPPORTED "Unsupported ZRAM_ALGO '{1}' (kernel supports: {2})." "$ZRAM_ALGO" "${avail_zram_algos:-unknown}"
  fi
  if [[ "${SWAPPINESS,,}" == "auto" || "${SWAPPINESS,,}" == "default" ]]; then
    SWAPPINESS="${SWAPPINESS,,}"
  else
    [[ "$SWAPPINESS" =~ ^[0-9]+$ ]] && (( 10#$SWAPPINESS >= 0 && 10#$SWAPPINESS <= 200 )) || die_t L10N_ERR_VAL_SWAPPINESS "Invalid SWAPPINESS: {1} (expected auto, 0-200, or default)" "$SWAPPINESS"
    SWAPPINESS="$(( 10#$SWAPPINESS ))"
  fi

  validate_journal_size "$JOURNAL_MAX_USE" || die_t L10N_ERR_VAL_JOURNAL_SIZE "Invalid {1}: '{2}' (expected positive systemd size like 50M, 10M, 1G)" "JOURNAL_MAX_USE" "$JOURNAL_MAX_USE"
  validate_journal_size "$JOURNAL_MAX_FILE" || die_t L10N_ERR_VAL_JOURNAL_SIZE "Invalid {1}: '{2}' (expected positive systemd size like 50M, 10M, 1G)" "JOURNAL_MAX_FILE" "$JOURNAL_MAX_FILE"
  validate_journal_size "$JOURNAL_RUNTIME_MAX" || die_t L10N_ERR_VAL_JOURNAL_SIZE "Invalid {1}: '{2}' (expected positive systemd size like 50M, 10M, 1G)" "JOURNAL_RUNTIME_MAX" "$JOURNAL_RUNTIME_MAX"

  [[ ! "$LANG_BASE_URL" =~ ^http:// ]] || die_t L10N_ERR_VAL_HTTPS_URL "Plain HTTP is not allowed for {1}: '{2}' (HTTPS required)" "LANG_BASE_URL" "$LANG_BASE_URL"
  [[ ! "$PRESET_BASE_URL" =~ ^http:// ]] || die_t L10N_ERR_VAL_HTTPS_URL "Plain HTTP is not allowed for {1}: '{2}' (HTTPS required)" "PRESET_BASE_URL" "$PRESET_BASE_URL"

  if [[ -n "$SAVE_CONFIG_PATH" ]]; then
    local save_dir=""
    [[ "$SAVE_CONFIG_PATH" != *$'\n'* && ! -d "$SAVE_CONFIG_PATH" ]] ||
      die_t L10N_ERR_VAL_SAVE_CONFIG "Invalid --save-config path '{1}': parent directory must exist and be writable (and target must not be a directory)" "$SAVE_CONFIG_PATH"
    save_dir="$(dirname -- "$SAVE_CONFIG_PATH")"
    [[ -d "$save_dir" ]] ||
      die_t L10N_ERR_VAL_SAVE_CONFIG "Invalid --save-config path '{1}': parent directory must exist and be writable (and target must not be a directory)" "$SAVE_CONFIG_PATH"
    if (( EUID == 0 )) || [[ "$DRY_RUN" != "true" ]]; then
      [[ -w "$save_dir" ]] ||
        die_t L10N_ERR_VAL_SAVE_CONFIG "Invalid --save-config path '{1}': parent directory must exist and be writable (and target must not be a directory)" "$SAVE_CONFIG_PATH"
    fi
  fi

  TIMEZONE="$(resolve_tz_alias "$TIMEZONE")"
  tz_exists "$TIMEZONE" || die_t L10N_ERR_VAL_TIMEZONE "Unknown TIMEZONE: {1} (check /usr/share/zoneinfo)" "$TIMEZONE"

  if [[ "$ENABLE_UNATTENDED" == "true" ]]; then
    UPGRADE_WINDOW_TZ="$(resolve_tz_alias "$UPGRADE_WINDOW_TZ")"
    if [[ "$UPGRADE_WINDOW_TZ" != "local" ]]; then
      [[ "$UPGRADE_WINDOW_TZ" =~ ^[A-Za-z0-9_+./-]+$ ]] && tz_exists "$UPGRADE_WINDOW_TZ" || die_t L10N_ERR_VAL_UPGRADE_TZ "Unknown UPGRADE_WINDOW_TZ: {1}" "$UPGRADE_WINDOW_TZ"
      if command -v systemd-analyze >/dev/null 2>&1; then
        systemd-analyze calendar "*-*-* 00:00 ${UPGRADE_WINDOW_TZ}" >/dev/null 2>&1 || die_t L10N_ERR_VAL_UPGRADE_TZ "Unknown UPGRADE_WINDOW_TZ: {1}" "$UPGRADE_WINDOW_TZ"
      fi
    fi
    validate_hhmm "$UPGRADE_START_HHMM" || die_t L10N_ERR_VAL_UPGRADE_START "Invalid UPGRADE_START_HHMM: {1}" "$UPGRADE_START_HHMM"
    validate_hhmm "$REBOOT_HHMM" || die_t L10N_ERR_VAL_REBOOT_HHMM "Invalid REBOOT_HHMM: {1}" "$REBOOT_HHMM"
    [[ "$UPGRADE_RANDOM_MIN" =~ ^[0-9]+$ ]] || die_t L10N_ERR_VAL_UPGRADE_DELAY "Invalid UPGRADE_RANDOM_MIN: {1}" "$UPGRADE_RANDOM_MIN"

    local src_tz="$UPGRADE_WINDOW_TZ"
    [[ "$src_tz" == "local" ]] && src_tz="$TIMEZONE"
    REF_DAILY_HHMM="$(shift_hhmm "$UPGRADE_START_HHMM" -3600 "$src_tz")"
    LOCAL_UPGRADE_HHMM="$(convert_hhmm_tz "$UPGRADE_START_HHMM" "$src_tz" "$TIMEZONE")"
    LOCAL_REBOOT_HHMM="$(convert_hhmm_tz "$REBOOT_HHMM" "$src_tz" "$TIMEZONE")"
  fi

  parse_size_to_mib "$SWAP_SIZE" >/dev/null || die_t L10N_ERR_VAL_SWAP_SIZE "Invalid SWAP_SIZE: {1} (use e.g. 2G, 512M, 0)" "$SWAP_SIZE"
}

# ==============================================================================
# Provisioning Steps
# ==============================================================================
setup_user_account() {
  local username="$1" password="$2" ssh_keys="$3" grant_sudo="$4" nopasswd="$5" lock_when_empty="${6:-false}"

  if ! id "$username" >/dev/null 2>&1; then
    adduser --disabled-password --gecos "" "$username"
    ok_t L10N_OK_USER_CREATED "Created user '{1}'." "$username"
  else
    info_t L10N_INFO_USER_EXISTS "User '{1}' already exists." "$username"
  fi

  if [[ -n "$password" ]]; then
    printf '%s:%s\n' "$username" "$password" | chpasswd
    ok_t L10N_OK_USER_PW_UPDATED "Updated password for '{1}'." "$username"
  elif [[ "$lock_when_empty" == "true" ]]; then
    passwd -l "$username" >/dev/null
    ok_t L10N_OK_USER_PW_LOCKED "Locked password for '{1}' (SSH key only)." "$username"
  fi

  local home_dir
  home_dir="$(getent passwd "$username" | cut -d: -f6)"

  if [[ -n "$ssh_keys" ]]; then
    mkdir -p "$home_dir/.ssh"
    touch "$home_dir/.ssh/authorized_keys"
    while IFS= read -r k; do
      [[ -z "$k" ]] && continue
      if ! grep -qxF "$k" "$home_dir/.ssh/authorized_keys"; then
        printf '%s\n' "$k" >> "$home_dir/.ssh/authorized_keys"
      fi
    done <<< "$ssh_keys"
    chown -R "$username:$username" "$home_dir/.ssh"
    chmod 700 "$home_dir/.ssh"
    chmod 600 "$home_dir/.ssh/authorized_keys"
    ok_t L10N_OK_USER_SSH_KEYS "Configured SSH authorized_keys for '{1}'." "$username"
  fi

  local sudoers_file="/etc/sudoers.d/90-${username}"
  if [[ "$grant_sudo" == "true" ]]; then
    usermod -aG sudo "$username"
    if [[ "$nopasswd" == "true" ]]; then
      local tmp_sudoers=""
      tmp_sudoers="$(mktemp)"
      printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$username" > "$tmp_sudoers"
      chmod 440 "$tmp_sudoers"
      if ! visudo -cf "$tmp_sudoers" >/dev/null; then
        rm -f "$tmp_sudoers"
        die "Generated sudoers entry failed visudo validation for '$username'."
      fi
      install -m 0440 -- "$tmp_sudoers" "$sudoers_file"
      rm -f "$tmp_sudoers"
      ok_t L10N_OK_SUDO_NOPASSWD "Granted passwordless sudo to '{1}'." "$username"
    else
      rm -f "$sudoers_file"
      ok_t L10N_OK_SUDO_PASSWD "Added '{1}' to sudo group (password-prompted)." "$username"
    fi
  else
    if id -nG "$username" | grep -w sudo >/dev/null; then
      gpasswd -d "$username" sudo >/dev/null || true
    fi
    rm -f "$sudoers_file"
    ok_t L10N_OK_NO_SUDO "Confirmed '{1}' has no sudo privileges." "$username"
  fi
}

configure_users() {
  step_t L10N_STEP_USERS "Users & Sudoers"
  setup_user_account "$ADMIN_USER" "$ADMIN_PASSWORD" "$RESOLVED_SSH_KEYS" "true" "$ADMIN_NOPASSWD" "false"

  if [[ "$CREATE_DEPLOY_USER" == "true" ]]; then
    local d_keys=""
    [[ "$DEPLOY_SHARE_SSH_KEY" == "true" ]] && d_keys="$RESOLVED_SSH_KEYS"
    setup_user_account "$DEPLOY_USER" "$DEPLOY_PASSWORD" "$d_keys" "false" "false" "true"
  fi
}

# Read resolved socket addresses from systemd, which handles vendor units, generators
# and local drop-ins. Keep non-IP sockets and all binding options from the base unit.
plan_ssh_socket_port() {
  # With no replacement port, render the current unit for comparison.
  local port="$1" destination="$2" entries entry address kind target endpoint new_port scope escaped
  local -n planned_endpoints="$3"
  planned_endpoints=()
  local -A seen=()
  entries="$(systemctl show --property=Listen --value ssh.socket)" || return 1
  printf '# Managed by vps-setup.sh\n[Socket]\nListenStream=\n' > "$destination" || return 1
  while IFS= read -r entry; do
    [[ "$entry" =~ ^(.+)' ('([[:alpha:]]+)')'$ ]] || return 1
    address="${BASH_REMATCH[1]}" kind="${BASH_REMATCH[2]}" target="$address" endpoint=""
    if [[ "$kind" == Stream ]]; then
      if [[ "$address" =~ ^(\[[^]]+\]|[0-9.]+):([0-9]+)(%[^[:space:]]+)?$ ]]; then
        new_port="${port:-${BASH_REMATCH[2]}}" scope="${BASH_REMATCH[3]}"
        target="${BASH_REMATCH[1]}:$new_port$scope"
        endpoint="${BASH_REMATCH[1]}$scope:$new_port"
      elif [[ "$address" =~ ^(\*:)?([0-9]+)$ ]]; then
        new_port="${port:-${BASH_REMATCH[2]}}"
        target="$new_port"
        endpoint="[::]:$new_port"
        [[ -e /proc/net/if_inet6 ]] || endpoint="0.0.0.0:$new_port"
      elif [[ "$address" != /* && "$address" != @* && "$address" != vsock:* ]]; then
        return 1
      fi
      if [[ -n "$endpoint" ]]; then
        if [[ -z "${seen["$kind $target"]:-}" ]]; then
          planned_endpoints+=("$endpoint")
        fi
      fi
    fi
    [[ -z "${seen["$kind $target"]:-}" ]] || continue
    seen["$kind $target"]=1
    escaped="${target//%/%%}"
    printf 'Listen%s=%s\n' "$kind" "$escaped" >> "$destination" || return 1
  done <<< "$entries"
  (( ${#planned_endpoints[@]} > 0 ))
}

# systemd expands SSHD_OPTS before starting sshd. Read the flags of the
# resulting listener so unit overrides and changes since its last run count.
sshd_listener_family_flag() {
  local pid="$1" title family="" option setting OPTIND=1 flattened=false ambiguous=false
  local -a argv=()
  [[ "$pid" =~ ^[1-9][0-9]*$ && -r "/proc/$pid/cmdline" ]] || return 0
  mapfile -d '' -t argv < "/proc/$pid/cmdline" || return 0
  if [[ "${argv[0]:-}" == "sshd: "* ]]; then
    # OpenSSH joins argv with spaces when setting its process title. A flag
    # after a free-text argument might be part of that argument.
    title="${argv[0]#sshd: }"
    title="${title% \[listener\]*}"
    read -ra argv <<< "$title"
    flattened=true
  fi
  [[ "${argv[0]:-}" == sshd || "${argv[0]:-}" == */sshd ]] || return 0
  while getopts ':46Ddeiqrb:c:E:f:g:h:k:o:p:u:' option "${argv[@]:1}"; do
    case "$option" in
      4|6)
        [[ "$ambiguous" == false || "$family" == "-$option" ]] || return 0
        family="-$option"
        ;;
      o)
        setting="${OPTARG,,}"
        if [[ "$flattened" == true && "$setting" == addressfamily ]]; then
          setting+=" ${argv[OPTIND]:-}"
          (( ++OPTIND ))
        fi
        if [[ "${setting,,}" =~ ^addressfamily[[:space:]=]+(inet|inet6|any)$ ]]; then
          if [[ -z "$family" && "$ambiguous" == false ]]; then
            family="-oAddressFamily=${BASH_REMATCH[1]}"
          fi
        else
          ambiguous="$flattened"
        fi
        ;;
      c|E|f|h) ambiguous="$flattened" ;;
      '?'|':') return 0 ;;
    esac
  done
  printf '%s' "$family"
}

sshd_listen_endpoints() {
  # A port-qualified ListenAddress ignores Port. Require the requested port
  # on every address in the effective configuration.
  awk -v port="$1" '
    $1 == "listenaddress" {
      endpoint = $2
      sub(/:[0-9]+$/, ":" port, endpoint)
      needed[endpoint] = 1
      if ($2 == endpoint) listening[endpoint] = 1
    }
    END {
      for (endpoint in needed) if (!(endpoint in listening)) exit
      for (endpoint in needed) print endpoint
    }
  '
}

# Check the actual sockets as well as sshd's configuration: sshd can start after
# successfully binding just one of several addresses. Another process on the new
# port must not be mistaken for the SSH listener.
verify_ssh_listener_ownership() {
  local port="$1" pid="$2" endpoint family sockets actual checked=0
  shift 2
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  local -A by_family=()
  for endpoint in "$@"; do
    family=4
    if [[ "$endpoint" == '['* ]]; then
      family=6
      [[ "$endpoint" == "[::]:$port" && ! -e /proc/net/if_inet6 ]] && continue
      # sshd writes a link-local zone inside brackets, ss writes it after them.
      if [[ "$endpoint" =~ ^\[([^]%]+)%([^]]+)\](:[0-9]+)$ ]]; then
        endpoint="[${BASH_REMATCH[1]}]%${BASH_REMATCH[2]}${BASH_REMATCH[3]}"
      fi
    fi
    if [[ ! -v by_family[$family] ]]; then
      sockets="$(ss "-$family" -H -lntp "sport = :$port")" || return 1
      by_family[$family]="$(awk -v pid="$pid" 'index($0, "pid=" pid ",") {print $4}' <<< "$sockets")"
    fi
    while IFS= read -r actual; do
      # BindToDevice appears in ss even when the configured IP has no zone.
      if [[ "$endpoint" != *%* && "$actual" == *%* ]]; then
        actual="${actual%%%*}:$port"
      fi
      if [[ "$actual" == "*:$port" ]]; then
        if [[ "$family" == 6 ]]; then actual="[::]:$port"; else actual="0.0.0.0:$port"; fi
      fi
      if [[ "$actual" == "$endpoint" ]]; then
        (( ++checked ))
        continue 2
      fi
    done <<< "${by_family[$family]}"
    return 1
  done
  (( checked > 0 ))
}

configure_ssh_hardening() (
  step_t L10N_STEP_SSH "SSH Hardening"
  local admin_home admin_ak
  admin_home="$(getent passwd "$ADMIN_USER" | cut -d: -f6)"
  admin_ak="$admin_home/.ssh/authorized_keys"

  if [[ "$DISABLE_PASSWORD_AUTH" == "true" ]]; then
    if [[ ! -s "$admin_ak" ]] || [[ -z "$(extract_valid_keys_from_file "$admin_ak")" ]]; then
      die_t L10N_ERR_SSH_NO_KEY "Refusing to disable SSH password authentication: no valid SSH key in {1}!" "$admin_ak"
    fi
  fi

  local main_cfg="/etc/ssh/sshd_config" dropin_dir="/etc/ssh/sshd_config.d"
  local direct_cfg="/etc/ssh/vps-setup-hardening.inc"
  local socket_cfg="/etc/systemd/system/ssh.socket.d/zz-vps-setup-port.conf"
  local old_socket_cfg="/etc/systemd/system/ssh.socket.d/override.conf"
  mkdir -p /run/sshd "$dropin_dir"
  main_cfg="$(realpath -e -- "$main_cfg")"
  local lock_fd
  exec {lock_fd}< "$dropin_dir"
  flock -x "$lock_fd"

  local ssh_unit="" candidate
  for candidate in ssh.service sshd.service; do
    if systemctl list-unit-files "$candidate" --no-legend | awk '{print $1}' | grep -Fx "$candidate" >/dev/null; then
      ssh_unit="$candidate"
      break
    fi
  done
  [[ -n "$ssh_unit" ]] || die_t L10N_ERR_SSH_NO_UNIT "Could not identify ssh/sshd systemd service to reload."

  local service_active=false socket_active=false manage_socket=false
  local -a previous_units=()
  if systemctl is-active --quiet ssh.socket 2>/dev/null; then
    socket_active=true
    previous_units+=(ssh.socket)
  fi
  if systemctl is-active --quiet "$ssh_unit"; then
    service_active=true
    previous_units+=("$ssh_unit")
  fi
  if [[ "$socket_active" == true ]] || systemctl is-enabled --quiet ssh.socket 2>/dev/null; then
    manage_socket=true
  fi

  # Retain the distribution drop-in on the usual layout. Else include only our
  # own file early, keeping all administrator/provider Includes in their original order.
  local cfg="$dropin_dir/00-vps-hardening.conf" legacy_cfg="$dropin_dir/99-hardening.conf"
  local first_include managed_include="Include $direct_cfg"
  first_include="$(awk '/^[[:space:]]*(#|$)/ {next} {if (tolower($1) == "include") print $2; exit}' "$main_cfg")"
  local -a files=("$main_cfg" "$cfg" "$legacy_cfg")
  if [[ "$first_include" != "$dropin_dir/*.conf" ]] || grep -Fxq "$managed_include" "$main_cfg"; then
    cfg="$direct_cfg"
    files+=("$direct_cfg")
  fi
  local legacy_socket=false old_socket_text
  if [[ -f "$old_socket_cfg" ]]; then
    old_socket_text="$(< "$old_socket_cfg")"
    # Only older releases wrote this generic filename. Its contents alone
    # also match valid administrator-authored port overrides.
    if [[ "$old_socket_text" =~ ^\[Socket\]$'\nListenStream=\nListenStream='[0-9]+$ ]] &&
       grep -Fqxs -e '# Managed by vps-setup.sh' -e '# Managed by vps-setup.sh (00-* ensures precedence over provider drop-ins)' \
         "$dropin_dir/00-vps-hardening.conf" "$legacy_cfg" "$direct_cfg"; then
      legacy_socket=true
    fi
  fi
  if [[ "$manage_socket" == true ]]; then
    files+=("$socket_cfg")
    [[ "$legacy_socket" == false ]] || files+=("$old_socket_cfg")
  fi

  local backup file activation_started=false
  backup="$(mktemp -d)"
  trap 'rm -rf -- "$backup"' EXIT
  for file in "${files[@]}"; do
    if [[ -e "$file" || -L "$file" ]]; then
      mkdir -p -- "$backup${file%/*}"
      cp -a -- "$file" "$backup$file"
    fi
  done

  restore_ssh_on_exit() {
    local status="$1" failed=false saved
    trap - EXIT
    trap '' HUP INT TERM
    set +e
    for file in "${files[@]}"; do
      saved="$backup$file"
      if [[ -e "$saved" || -L "$saved" ]]; then
        cp -aT --remove-destination -- "$saved" "$file" || failed=true
      else
        rm -f -- "$file" || failed=true
      fi
    done
    if [[ "$activation_started" == true && "$failed" == false ]]; then
      if [[ "$manage_socket" == true ]]; then
        systemctl daemon-reload || failed=true
      fi
      if [[ "$service_active" == false ]] && systemctl is-active --quiet "$ssh_unit"; then
        systemctl stop "$ssh_unit" || failed=true
      fi
      if [[ "$socket_active" == false ]] && systemctl is-active --quiet ssh.socket; then
        systemctl stop ssh.socket || failed=true
      fi
      if (( ${#previous_units[@]} )); then
        systemctl restart "${previous_units[@]}" || failed=true
      fi
    fi
    if [[ "$failed" == true ]]; then
      warn_t L10N_WARN_SSH_RESTORE_FAILED "SSH rollback was incomplete. Previous configuration files are in {1}." "$backup"
    else
      rm -rf -- "$backup"
      warn_t L10N_WARN_SSH_RESTORED "Restored the previous SSH configuration."
    fi
    exit "$status"
  }
  trap 'restore_ssh_on_exit "$?"' EXIT
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM

  # Install the requested authentication settings first, so sshd can read the
  # site's underlying KEX policy without a directive from an earlier run.
  local staged_cfg="$backup/candidate"
  {
    if [[ "$legacy_socket" == true && "$manage_socket" == false ]]; then
      # An inactive socket may still need migration on a later run.
      echo "# Managed by vps-setup.sh"
    else
      echo "# Managed by vps-setup.sh (SSH hardening)"
    fi
    echo "PermitRootLogin ${PERMIT_ROOT_LOGIN}"
    echo "PubkeyAuthentication yes"
    if [[ "$DISABLE_PASSWORD_AUTH" == "true" ]]; then
      echo "PasswordAuthentication no"
      echo "KbdInteractiveAuthentication no"
      echo "AuthenticationMethods publickey"
    else
      echo "PasswordAuthentication yes"
    fi
  } > "$staged_cfg"
  install -m 0644 -- "$staged_cfg" "$cfg"
  if [[ "$cfg" == "$direct_cfg" ]]; then
    if [[ "$first_include" != "$direct_cfg" ]]; then
      cp --preserve=all -- "$main_cfg" "$backup/candidate-main"
      awk -v line="$managed_include" 'BEGIN {print line} $0 != line' "$main_cfg" > "$backup/candidate-main"
      mv -fT -- "$backup/candidate-main" "$main_cfg"
    fi
    rm -f -- "$dropin_dir/00-vps-hardening.conf"
  fi
  rm -f -- "$legacy_cfg"

  local -a socket_endpoints=()
  if [[ "$manage_socket" == true ]]; then
    # Reload the site's socket layout without our old overrides. The staged
    # sshd config also omits our Port so Ubuntu's generator sees the site defaults.
    rm -f -- "$socket_cfg"
    [[ "$legacy_socket" == false ]] || rm -f -- "$old_socket_cfg"
    activation_started=true
    systemctl daemon-reload
    plan_ssh_socket_port "$SSH_PORT" "$backup/socket-candidate" socket_endpoints ||
      die_t L10N_ERR_SSH_SOCKET_LISTEN "Could not resolve SSH socket listener addresses for port {1}." "$SSH_PORT"
  fi

  printf 'Port %s\n' "$SSH_PORT" >> "$staged_cfg"
  local pq_kex="" kex_directive="" expected_kex="" sshd_eff="" eff_kex="" eff_root="" eff_pw=""
  local algo
  if [[ "$SSH_PQ_KEX" == "disable_unsafe" ]]; then
    local -a excluded_kex=(
      diffie-hellman-group1-sha1
      diffie-hellman-group14-sha1
      diffie-hellman-group14-sha256
      diffie-hellman-group-exchange-sha1
      diffie-hellman-group-exchange-sha256
      ecdh-sha2-nistp256
      curve25519-sha256
      curve25519-sha256@libssh.org
    )
    kex_directive="$(IFS=,; printf -- '-%s' "${excluded_kex[*]}")"
    if ! expected_kex="$(sshd -T -o "KexAlgorithms=$kex_directive" | awk '$1=="kexalgorithms"{print $2}')" ||
       [[ -z "$expected_kex" ]]; then
      die_t L10N_ERR_SSH_KEX_EXCLUSIONS "OpenSSH could not apply the KEX exclusions with any algorithms remaining. Update OpenSSH or select another --pq-kex mode."
    fi
    # Some OpenSSH releases fall back to their defaults when subtraction leaves an empty list.
    for algo in "${excluded_kex[@]}"; do
      if [[ ",$expected_kex," == *",$algo,"* ]]; then
        die_t L10N_ERR_SSH_KEX_EXCLUDED "OpenSSH still allows excluded key exchange algorithm '{1}'. Update OpenSSH or select another --pq-kex mode." "$algo"
      fi
    done
  elif [[ "$SSH_PQ_KEX" != "off" ]]; then
    pq_kex="$(detect_pq_kex_algorithms)"
    if [[ "$SSH_PQ_KEX" == "strict" && -z "$pq_kex" ]]; then
      die_t L10N_ERR_SSH_NO_PQ_KEX "Cannot enforce strict post-quantum KEX (SSH_PQ_KEX=strict): no supported PQ-hybrid KEX algorithms detected on this host."
    fi
    expected_kex="$pq_kex"
    if [[ "$SSH_PQ_KEX" == "prepend" && -n "$pq_kex" ]]; then
      sshd_eff="$(sshd -T)"
      local base_kex
      base_kex="$(awk '$1=="kexalgorithms"{print $2}' <<< "$sshd_eff")"
      [[ -n "$base_kex" ]] || die_t L10N_ERR_SSH_KEX_BASELINE "Could not read the existing SSH KexAlgorithms policy."
      local -a base_algos=()
      IFS=',' read -ra base_algos <<< "$base_kex"
      for algo in "${base_algos[@]}"; do
        if [[ ",$expected_kex," != *",$algo,"* ]]; then
          expected_kex+=",$algo"
        fi
      done
    fi
    kex_directive="$expected_kex"
  fi
  if [[ -n "$kex_directive" ]]; then
    printf 'KexAlgorithms %s\n' "$kex_directive" >> "$staged_cfg"
  fi
  install -m 0644 -- "$staged_cfg" "$cfg"

  sshd -t
  sshd_eff="$(sshd -T)"
  eff_root="$(awk '$1=="permitrootlogin"{print $2}' <<< "$sshd_eff")"
  eff_pw="$(awk '$1=="passwordauthentication"{print $2}' <<< "$sshd_eff")"
  eff_kex="$(awk '$1=="kexalgorithms"{print $2}' <<< "$sshd_eff")"
  if [[ "$eff_root" != "$PERMIT_ROOT_LOGIN" ]]; then
    die_t L10N_ERR_SSH_EFF_ROOT "Effective sshd PermitRootLogin is '{1}' (expected '{2}'). Check /etc/ssh/sshd_config and /etc/ssh/sshd_config.d/." "$eff_root" "$PERMIT_ROOT_LOGIN"
  fi
  local expected_pw="yes"
  [[ "$DISABLE_PASSWORD_AUTH" == "true" ]] && expected_pw="no"
  if [[ "$eff_pw" != "$expected_pw" ]]; then
    die_t L10N_ERR_SSH_EFF_PW "Effective sshd PasswordAuthentication is '{1}' (expected '{2}'). Check /etc/ssh/sshd_config and /etc/ssh/sshd_config.d/." "$eff_pw" "$expected_pw"
  fi
  if [[ -n "$expected_kex" && "$eff_kex" != "$expected_kex" ]]; then
    die_t L10N_ERR_SSH_KEX_POLICY "Effective sshd KexAlgorithms is '{1}' (expected '{2}')." "$eff_kex" "$expected_kex"
  fi

  local -a daemon_endpoints=()
  mapfile -t daemon_endpoints < <(sshd_listen_endpoints "$SSH_PORT" <<< "$sshd_eff")
  if [[ "$manage_socket" != true && ${#daemon_endpoints[@]} == 0 ]]; then
    die_t L10N_ERR_SSH_LISTEN_PORT "Could not verify port {1} on every SSH ListenAddress. Check port-qualified ListenAddress directives." "$SSH_PORT"
  fi
  if [[ "$manage_socket" == true ]]; then
    # Use the native unit when it already implements the requested listeners.
    local layout
    for layout in native managed; do
      systemctl daemon-reload
      plan_ssh_socket_port "" "$backup/socket-effective" socket_endpoints ||
        die_t L10N_ERR_SSH_SOCKET_LISTEN "Could not resolve SSH socket listener addresses for port {1}." "$SSH_PORT"
      if cmp -s <(sort "$backup/socket-effective") <(sort "$backup/socket-candidate"); then
        break
      fi
      [[ "$layout" == native ]] ||
        die_t L10N_ERR_SSH_SOCKET_LISTEN "Could not resolve SSH socket listener addresses for port {1}." "$SSH_PORT"
      mkdir -p -- "${socket_cfg%/*}"
      install -m 0644 -- "$backup/socket-candidate" "$socket_cfg"
    done
  fi
  activation_started=true
  if [[ "$socket_active" == true ]]; then
    # A running sshd holds a copy of the listening fd. Restart both units in
    # one systemd transaction so the old fd is released before the socket binds.
    systemctl restart "${previous_units[@]}"
  else
    # Debian/Ubuntu's notify service reports startup (including bind failures).
    # Its ExecReload only sends SIGHUP and can succeed before a failed bind.
    systemctl restart "$ssh_unit"
  fi

  local owner_pid family_flag
  if [[ "$manage_socket" == true ]] && systemctl is-active --quiet ssh.socket; then
    verify_ssh_listener_ownership "$SSH_PORT" 1 "${socket_endpoints[@]}" ||
      die_t L10N_ERR_SSH_LISTENER_OWNER "Could not verify the SSH listener on port {1} at every configured address." "$SSH_PORT"
  else
    owner_pid="$(systemctl show --property=MainPID --value "$ssh_unit")"
    family_flag="$(sshd_listener_family_flag "$owner_pid")"
    if [[ -n "$family_flag" ]]; then
      sshd_eff="$(sshd -T "$family_flag")"
      mapfile -t daemon_endpoints < <(sshd_listen_endpoints "$SSH_PORT" <<< "$sshd_eff")
    fi
    verify_ssh_listener_ownership "$SSH_PORT" "$owner_pid" "${daemon_endpoints[@]}" ||
      die_t L10N_ERR_SSH_LISTENER_OWNER "Could not verify the SSH listener on port {1} at every configured address." "$SSH_PORT"
  fi

  trap - EXIT HUP INT TERM
  rm -rf -- "$backup"
  local pw_auth_state="yes"
  [[ "$DISABLE_PASSWORD_AUTH" == "true" ]] && pw_auth_state="no"
  ok_t L10N_OK_SSH_HARDENED "SSH hardened (Port={1}, PermitRootLogin={2}, PasswordAuth={3})." "$SSH_PORT" "$PERMIT_ROOT_LOGIN" "$pw_auth_state"
  if [[ "$SSH_PQ_KEX" == "disable_unsafe" ]]; then
    info_t L10N_INFO_SSH_KEX_EXCLUSIONS "Allowed SSH key exchange algorithms after applying exclusions ({1})." "$eff_kex"
    warn_t L10N_WARN_SSH_KEX_EXCLUSIONS_CLIENTS "Clients that support only excluded key exchange algorithms will be rejected. Test a new SSH session before closing this one."
  elif [[ "$SSH_PQ_KEX" == "strict" ]]; then
    info_t L10N_INFO_SSH_PQC_STRICT "Required strict post-quantum-hybrid SSH KEX algorithms only (classical KEX disabled): {1}" "$pq_kex"
    warn_t L10N_WARN_SSH_STRICT_KEX_CLIENTS "Strict PQ KEX rejects clients without sntrup761/mlkem768 (e.g. unpatched Windows OpenSSH < 8.5, Paramiko < 5.1, or legacy consoles). Test a new SSH session before closing this one."
  elif [[ "$SSH_PQ_KEX" == "prepend" ]]; then
    if [[ -n "$pq_kex" ]]; then
      info_t L10N_INFO_SSH_PQC "Offered post-quantum-hybrid SSH KEX algorithms (with classical compatibility): {1}" "$pq_kex"
    else
      warn_t L10N_WARN_SSH_NO_PQ_KEX "No supported post-quantum SSH KEX algorithms detected; keeping existing OpenSSH KexAlgorithms policy."
    fi
  else
    info_t L10N_INFO_SSH_PQC_OFF "Left existing OpenSSH KexAlgorithms configuration untouched (SSH_PQ_KEX=off)."
  fi
  audit_host_ssh_keys_advisory
)

install_packages() {
  step_t L10N_STEP_PACKAGES "Packages & System Upgrade"
  export DEBIAN_FRONTEND=noninteractive
  local -a apt_opts=(
    -o Dpkg::Options::=--force-confdef
    -o Dpkg::Options::=--force-confold
  )
  apt-get update

  if [[ "$RUN_APT_UPGRADE" == "true" ]]; then
    if [[ "$APT_DIST_UPGRADE" == "true" ]]; then
      apt-get dist-upgrade -y "${apt_opts[@]}"
    else
      apt-get upgrade -y "${apt_opts[@]}"
    fi
    ok_t L10N_OK_PKG_UPGRADED "System packages upgraded."
  fi

  local pkgs=(sudo iproute2 openssh-server)
  case "$FIREWALL_MODE" in
    ufw) pkgs+=(ufw) ;;
    nftables-setup) pkgs+=(nftables) ;;
    nftables-keep)
      # Ensure nftables is available if fail2ban uses nftables banaction
      [[ "$ENABLE_FAIL2BAN" == "true" ]] && pkgs+=(nftables)
      ;;
  esac
  [[ "$ENABLE_FAIL2BAN" == "true" ]] && pkgs+=(fail2ban python3-systemd)
  [[ "$ENABLE_UNATTENDED" == "true" ]] && pkgs+=(unattended-upgrades apt-listchanges)
  if [[ "$ENABLE_NTP" == "true" ]] && ! is_container; then
    if ! systemctl is-active --quiet chrony 2>/dev/null && ! dpkg -s chrony >/dev/null 2>&1; then
      pkgs+=(systemd-timesyncd)
    fi
  fi
  if should_enable_zram && modprobe zram 2>/dev/null; then
    if apt_pkg_available systemd-zram-generator; then
      pkgs+=(systemd-zram-generator)
    elif apt_pkg_available zram-tools; then
      pkgs+=(zram-tools)
    fi
  fi
  if [[ "$INSTALL_COMMON_TOOLS" == "true" && -n "${COMMON_TOOLS// }" ]]; then
    local -a extra_tools=()
    read -ra extra_tools <<< "$COMMON_TOOLS"
    pkgs+=("${extra_tools[@]}")
  fi
  if [[ "$INSTALL_FETCH_TOOL" == "true" ]]; then
    if apt_pkg_available fastfetch; then
      pkgs+=(fastfetch)
    elif apt_pkg_available neofetch; then
      pkgs+=(neofetch)
    else
      warn_t L10N_WARN_NO_FETCH_PKG "Neither fastfetch nor neofetch is available in APT repositories; skipping."
    fi
  fi

  apt-get install -y "${apt_opts[@]}" "${pkgs[@]}"
  ok_t L10N_OK_PKGS_INSTALLED "Installed packages: {1}" "${pkgs[*]}"
}

configure_firewall() {
  step_t L10N_STEP_FIREWALL "Firewall ({1})" "$FIREWALL_MODE"

  local -a parsed_ports=()
  local _port_mode="$FIREWALL_MODE"
  [[ "$_port_mode" == "ufw" || "$_port_mode" == "nftables-setup" ]] || _port_mode="ufw"
  parse_extra_ports "$EXTRA_PORTS" "$_port_mode" parsed_ports || die_t L10N_ERR_INVALID_EXTRA_PORTS "Invalid EXTRA_PORTS: {1}" "$EXTRA_PORTS"

  case "$FIREWALL_MODE" in
    ufw)
      ufw default deny incoming
      ufw default allow outgoing
      ufw allow "${SSH_PORT}/tcp"
      for p in "${parsed_ports[@]}"; do
        ufw allow "$p"
      done
      ufw --force enable
      ok_t L10N_OK_UFW_ENABLED "UFW enabled (incoming denied, allowed {1}/tcp{2})." "$SSH_PORT" "${EXTRA_PORTS:+, $EXTRA_PORTS}"
      ;;
    nftables-setup)
      local tcp_ports=("$SSH_PORT")
      local udp_ports=()
      local -A seen_tcp=([$SSH_PORT]=1) seen_udp=()
      for p in "${parsed_ports[@]}"; do
        if [[ "$p" =~ ^([0-9]+)/(tcp|udp)$ ]]; then
          if [[ "${BASH_REMATCH[2]}" == "tcp" ]]; then
            [[ -n "${seen_tcp[${BASH_REMATCH[1]}]:-}" ]] || { tcp_ports+=("${BASH_REMATCH[1]}"); seen_tcp[${BASH_REMATCH[1]}]=1; }
          else
            [[ -n "${seen_udp[${BASH_REMATCH[1]}]:-}" ]] || { udp_ports+=("${BASH_REMATCH[1]}"); seen_udp[${BASH_REMATCH[1]}]=1; }
          fi
        elif [[ "$p" =~ ^([0-9]+)$ ]]; then
          # Match ufw semantics: bare ports open both TCP and UDP.
          [[ -n "${seen_tcp[${BASH_REMATCH[1]}]:-}" ]] || { tcp_ports+=("${BASH_REMATCH[1]}"); seen_tcp[${BASH_REMATCH[1]}]=1; }
          [[ -n "${seen_udp[${BASH_REMATCH[1]}]:-}" ]] || { udp_ports+=("${BASH_REMATCH[1]}"); seen_udp[${BASH_REMATCH[1]}]=1; }
        else
          die_t L10N_ERR_NFT_PORT_SYNTAX "Unsupported port syntax for nftables: '{1}' (expected e.g. 80/tcp or 51820/udp)" "$p"
        fi
      done

      local tcp_list udp_list
      tcp_list="$(IFS=', '; echo "${tcp_ports[*]}")"
      udp_list="$(IFS=', '; echo "${udp_ports[*]}")"

      [[ -f /etc/nftables.conf ]] && cp -a /etc/nftables.conf "/etc/nftables.conf.bak.$(date +%s)"
      {
        echo "#!/usr/sbin/nft -f"
        echo "# Managed by vps-setup.sh"
        echo "flush ruleset"
        echo ""
        echo "table inet filter {"
        echo "  chain input {"
        echo "    type filter hook input priority filter; policy drop;"
        echo "    iifname \"lo\" accept"
        echo "    ct state invalid drop"
        echo "    ct state established,related accept"
        echo "    ip protocol icmp accept"
        echo "    meta l4proto ipv6-icmp accept"
        echo "    tcp dport { ${tcp_list} } accept"
        if [[ -n "$udp_list" ]]; then
          echo "    udp dport { ${udp_list} } accept"
        fi
        echo "  }"
        echo "  chain forward {"
        echo "    type filter hook forward priority filter; policy drop;"
        echo "  }"
        echo "  chain output {"
        echo "    type filter hook output priority filter; policy accept;"
        echo "  }"
        echo "}"
      } > /etc/nftables.conf

      nft -c -f /etc/nftables.conf
      systemctl enable --now nftables
      systemctl reload-or-restart nftables
      ok_t L10N_OK_NFT_ENABLED "Configured and enabled nftables (/etc/nftables.conf)."
      ;;
    nftables-keep)
      # Note: installing nftables for fail2ban leaves nftables.service disabled on Debian/Ubuntu.
      info_t L10N_INFO_NFT_KEEP "Leaving existing nftables configuration untouched."
      ;;
    none)
      info_t L10N_INFO_FW_SKIP "Skipping firewall setup."
      ;;
  esac
}

configure_fail2ban() {
  local jail_cfg="/etc/fail2ban/jail.d/99-vps-setup.conf"
  local legacy_jail="/etc/fail2ban/jail.local"

  if [[ "$ENABLE_FAIL2BAN" != "true" ]]; then
    local removed_f2b=false
    if [[ -e "$jail_cfg" || -L "$jail_cfg" ]]; then
      rm -f "$jail_cfg"
      removed_f2b=true
    fi
    if file_has_managed_marker "$legacy_jail"; then
      rm -f "$legacy_jail"
      removed_f2b=true
    fi
    if [[ "$removed_f2b" == "true" ]]; then
      if has_systemd_pid1 && systemctl list-unit-files fail2ban.service --no-legend 2>/dev/null | awk '{print $1}' | grep -Fxq fail2ban.service; then
        local has_admin_jails=false f=""
        [[ -f "$legacy_jail" ]] && has_admin_jails=true
        if [[ "$has_admin_jails" == "false" ]]; then
          shopt -s nullglob
          for f in /etc/fail2ban/jail.d/*.conf /etc/fail2ban/jail.d/*.local; do
            case "${f##*/}" in
              99-vps-setup.conf|defaults-debian.conf) continue ;;
              *) has_admin_jails=true; break ;;
            esac
          done
          shopt -u nullglob
        fi
        if [[ "$has_admin_jails" == "true" ]]; then
          systemctl reload-or-restart fail2ban 2>/dev/null || true
        else
          systemctl disable --now fail2ban 2>/dev/null || true
        fi
      fi
      info_t L10N_INFO_F2B_REMOVED "Disabled and removed managed Fail2ban configuration ({1})." "$jail_cfg"
    fi
    return 0
  fi

  step_t L10N_STEP_FAIL2BAN "Fail2ban"

  local banaction_cfg=""
  if [[ "$FIREWALL_MODE" == "nftables-setup" || "$FIREWALL_MODE" == "nftables-keep" ]]; then
    banaction_cfg=$'banaction = nftables[type=multiport]\nbanaction_allports = nftables[type=allports]'
  fi

  mkdir -p /etc/fail2ban/jail.d
  local jail_bak="" legacy_bak=""
  if [[ -f "$jail_cfg" ]]; then
    jail_bak="${jail_cfg}.bak.$(date +%s)"
    cp -a "$jail_cfg" "$jail_bak"
  fi
  if file_has_managed_marker "$legacy_jail"; then
    legacy_bak="${legacy_jail}.bak.$(date +%s)"
    mv -f "$legacy_jail" "$legacy_bak"
  fi

  cat <<EOF > "$jail_cfg"
# Managed by vps-setup.sh
[DEFAULT]
bantime = ${FAIL2BAN_BANTIME}
findtime = ${FAIL2BAN_FINDTIME}
maxretry = ${FAIL2BAN_MAXRETRY}
backend = systemd
${banaction_cfg}

[sshd]
enabled = true
port = ${SSH_PORT}
EOF

  if command -v fail2ban-client >/dev/null 2>&1; then
    local f2b_test_out=""
    if ! f2b_test_out="$(fail2ban-client -t 2>&1)"; then
      if [[ -n "$jail_bak" ]]; then
        mv -f "$jail_bak" "$jail_cfg"
      else
        rm -f "$jail_cfg"
      fi
      [[ -n "$legacy_bak" ]] && mv -f "$legacy_bak" "$legacy_jail"
      printf '%s\n' "$f2b_test_out" >&2
      die_t L10N_ERR_F2B_VALIDATION "Generated /etc/fail2ban/jail.d/99-vps-setup.conf failed fail2ban-client -t validation."
    fi
  fi
  [[ -n "$jail_bak" ]] && rm -f "$jail_bak"
  if [[ -n "$legacy_bak" ]]; then
    info_t L10N_INFO_F2B_MIGRATED "Migrated legacy {1} to {2} (backup kept at {3})." "$legacy_jail" "$jail_cfg" "$legacy_bak"
  fi

  systemctl enable --now fail2ban
  systemctl restart fail2ban
  ok_t L10N_OK_F2B_ENABLED "Fail2ban enabled for SSH port {1}." "$SSH_PORT"
}

configure_unattended_upgrades() {
  local auto_cfg="/etc/apt/apt.conf.d/20auto-upgrades"
  local custom_cfg="/etc/apt/apt.conf.d/99unattended-upgrades-custom"
  local daily_timer_override="/etc/systemd/system/apt-daily.timer.d/override.conf"
  local upgrade_timer_override="/etc/systemd/system/apt-daily-upgrade.timer.d/override.conf"
  local reboot_svc_override="/etc/systemd/system/apt-daily-upgrade.service.d/override.conf"
  local reboot_helper="/usr/local/lib/vps-setup/refresh-reboot-time.sh"

  if [[ "$ENABLE_UNATTENDED" != "true" ]]; then
    local removed_ua=false was_managed_custom=false f=""
    if file_has_managed_marker "$custom_cfg"; then
      rm -f "$custom_cfg"
      removed_ua=true
      was_managed_custom=true
    fi
    if file_has_managed_marker "$auto_cfg" || { [[ "$was_managed_custom" == "true" && -f "$auto_cfg" ]] && grep -Fq 'APT::Periodic::MaxSize "100";' "$auto_cfg"; }; then
      rm -f "$auto_cfg"
      removed_ua=true
    fi
    for f in "$daily_timer_override" "$upgrade_timer_override"; do
      if file_has_managed_marker "$f"; then
        rm -f "$f"
        removed_ua=true
      fi
    done
    if file_has_managed_marker "$reboot_svc_override" || { [[ -f "$reboot_svc_override" ]] && grep -Fq -e '/etc/apt/apt.conf.d/99unattended-upgrades-custom' -e "$reboot_helper" "$reboot_svc_override"; }; then
      rm -f "$reboot_svc_override"
      removed_ua=true
    fi
    if [[ -e "$reboot_helper" || -L "$reboot_helper" ]]; then
      rm -f "$reboot_helper"
      removed_ua=true
    fi
    if [[ "$removed_ua" == "true" ]]; then
      rmdir /usr/local/lib/vps-setup 2>/dev/null || true
      rmdir /etc/systemd/system/apt-daily.timer.d /etc/systemd/system/apt-daily-upgrade.timer.d /etc/systemd/system/apt-daily-upgrade.service.d 2>/dev/null || true
      if has_systemd_pid1; then
        systemctl daemon-reload
        systemctl disable --now unattended-upgrades 2>/dev/null || true
      fi
      info_t L10N_INFO_UNATTENDED_REMOVED "Removed managed unattended-upgrades configuration."
    fi
    return 0
  fi

  step_t L10N_STEP_UNATTENDED "Unattended Upgrades"

  cat <<'EOF' > "$auto_cfg"
// Managed by vps-setup.sh
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Download-Upgradeable-Packages "1";
APT::Periodic::AutocleanInterval "7";
APT::Periodic::MaxSize "100";
APT::Periodic::Unattended-Upgrade "1";
EOF

  {
    echo "// Managed by vps-setup.sh"
    if [[ "$UNATTENDED_ALL_ORIGINS" == "true" ]]; then
      echo 'Unattended-Upgrade::Origins-Pattern {'
      echo '        "origin=*";'
      echo '};'
    fi
    echo 'Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";'
    echo 'Unattended-Upgrade::Remove-New-Unused-Dependencies "true";'
    echo 'Unattended-Upgrade::Remove-Unused-Dependencies "true";'
    echo "Unattended-Upgrade::Automatic-Reboot \"${UNATTENDED_AUTO_REBOOT}\";"
    echo "Unattended-Upgrade::Automatic-Reboot-WithUsers \"${UNATTENDED_REBOOT_WITH_USERS}\";"
    echo "Unattended-Upgrade::Automatic-Reboot-Time \"${LOCAL_REBOOT_HHMM}\";"
  } > "$custom_cfg"

  local timer_tz_suffix=""
  if [[ "$UPGRADE_WINDOW_TZ" != "local" ]]; then
    timer_tz_suffix=" ${UPGRADE_WINDOW_TZ}"
  fi

  mkdir -p /etc/systemd/system/apt-daily.timer.d /etc/systemd/system/apt-daily-upgrade.timer.d /etc/systemd/system/apt-daily-upgrade.service.d
  cat <<EOF > "$daily_timer_override"
# Managed by vps-setup.sh
[Timer]
OnCalendar=
OnCalendar=*-*-* ${REF_DAILY_HHMM}${timer_tz_suffix}
RandomizedDelaySec=30m
EOF

  cat <<EOF > "$upgrade_timer_override"
# Managed by vps-setup.sh
[Timer]
OnCalendar=
OnCalendar=*-*-* ${UPGRADE_START_HHMM}${timer_tz_suffix}
RandomizedDelaySec=${UPGRADE_RANDOM_MIN}m
EOF

  if [[ "$UNATTENDED_AUTO_REBOOT" == "true" && "$UPGRADE_WINDOW_TZ" != "local" && "$UPGRADE_WINDOW_TZ" != "$TIMEZONE" ]]; then
    # Shutdown accepts local wall time only, so refresh Automatic-Reboot-Time via a helper script (no systemd $ expansion).
    mkdir -p "${reboot_helper%/*}"
    cat <<EOF > "$reboot_helper"
#!/bin/sh
set -u
cfg='${custom_cfg}'
[ -f "\$cfg" ] || exit 0
tz='${UPGRADE_WINDOW_TZ}'
ref='${REBOOT_HHMM}'
now=\$(TZ="\$tz" date +%s) &&
  d=\$(TZ="\$tz" date +%F) &&
  tgt=\$(TZ="\$tz" date -d "\$d \$ref" +%s) &&
  { [ "\$now" -lt "\$tgt" ] || tgt=\$(TZ="\$tz" date -d "\$d \$ref +1 day" +%s); } &&
  hm=\$(date -d "@\$tgt" +%H:%M) &&
  [ -n "\$hm" ] &&
  sed -i "/^Unattended-Upgrade::Automatic-Reboot-Time /s/[0-9][0-9]:[0-9][0-9]/\$hm/" "\$cfg" &&
  exit 0
echo "vps-setup: failed to refresh Automatic-Reboot-Time in \$cfg" >&2
exit 1
EOF
    chmod 0755 "$reboot_helper"
    cat <<EOF > "$reboot_svc_override"
# Managed by vps-setup.sh
[Service]
ExecStartPre=-${reboot_helper}
EOF
  else
    if file_has_managed_marker "$reboot_svc_override" || { [[ -f "$reboot_svc_override" ]] && grep -Fq -e '/etc/apt/apt.conf.d/99unattended-upgrades-custom' -e "$reboot_helper" "$reboot_svc_override"; }; then
      rm -f "$reboot_svc_override"
    fi
    rm -f "$reboot_helper"
    rmdir /usr/local/lib/vps-setup 2>/dev/null || true
  fi

  systemctl daemon-reload
  systemctl enable --now apt-daily.timer apt-daily-upgrade.timer unattended-upgrades
  if [[ "$UPGRADE_WINDOW_TZ" != "local" && "$UPGRADE_WINDOW_TZ" != "$TIMEZONE" ]]; then
    ok_t L10N_OK_UNATTENDED_SCHEDULED_TZ "Unattended upgrades scheduled at {1} (+{2}m) {3} (currently {4} {5}; reboot={6} at {7} {3} / currently {8} {5})." "$UPGRADE_START_HHMM" "$UPGRADE_RANDOM_MIN" "$UPGRADE_WINDOW_TZ" "$LOCAL_UPGRADE_HHMM" "$TIMEZONE" "$UNATTENDED_AUTO_REBOOT" "$REBOOT_HHMM" "$LOCAL_REBOOT_HHMM"
  else
    ok_t L10N_OK_UNATTENDED_SCHEDULED "Unattended upgrades scheduled at {1} (+{2}m) {3} (reboot={4} at {5})." "$UPGRADE_START_HHMM" "$UPGRADE_RANDOM_MIN" "$TIMEZONE" "$UNATTENDED_AUTO_REBOOT" "$REBOOT_HHMM"
  fi
}

apply_and_verify_sysctl() {
  local cfg="$1"
  shift
  local sysctl_out="" had_err=0 tmp_cfg=""

  # Strip systemd-sysctl '-' optional-key prefix for procps sysctl -p; apply those keys via sysctl -w below.
  tmp_cfg="$(mktemp)"
  awk '!/^[[:space:]]*-/' "$cfg" > "$tmp_cfg"

  if ! sysctl_out="$(sysctl -p "$tmp_cfg" 2>&1)"; then
    warn_t L10N_WARN_SYSCTL_P_FAILED "sysctl -p {1} failed:" "$cfg"
    [[ -n "$sysctl_out" ]] && printf '%s\n' "$sysctl_out" >&2
    had_err=1
  fi
  rm -f "$tmp_cfg"

  # Check persistent precedence for this drop-in's keys only. Replaying unrelated
  # files (for example during swap setup) would reset live, service-owned settings.
  local pair key reload_keys="" apply_reserved=false
  for pair in "$@"; do
    key="${pair%%=*}"
    if [[ "$key" == net.ipv4.ip_local_reserved_ports ]]; then
      apply_reserved=true
    else
      reload_keys+="${reload_keys:+|}${key//./[.\/]}"
    fi
  done
  if [[ -n "$reload_keys" ]]; then
    if ! sysctl_out="$(sysctl -e --pattern "^-?(${reload_keys})([[:space:]=]|$)" --system 2>&1)"; then
      warn_t L10N_WARN_SYSCTL_SYSTEM_FAILED "sysctl -e --system reported errors:"
      [[ -n "$sysctl_out" ]] && printf '%s\n' "$sysctl_out" >&2
      had_err=1
    fi
  fi

  local opt_line opt_key opt_val
  while IFS= read -r opt_line || [[ -n "$opt_line" ]]; do
    opt_line="${opt_line%$'\r'}"
    [[ "$opt_line" =~ ^[[:space:]]*-([a-zA-Z0-9_.-]+)[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
    opt_key="${BASH_REMATCH[1]}"
    opt_val="${BASH_REMATCH[2]}"
    [[ "$opt_key" != net.ipv4.ip_local_reserved_ports || "$apply_reserved" == true ]] || continue
    opt_val="${opt_val%"${opt_val##*[![:space:]]}"}"
    if [[ -w "/proc/sys/${opt_key//.//}" ]]; then
      if ! sysctl_out="$(sysctl -w "${opt_key}=${opt_val}" 2>&1)"; then
        warn_t L10N_WARN_SYSCTL_W_FAILED "sysctl -w {1}={2} failed:" "$opt_key" "$opt_val"
        [[ -n "$sysctl_out" ]] && printf '%s\n' "$sysctl_out" >&2
        had_err=1
      fi
    fi
  done < "$cfg"

  local expected actual
  for pair in "$@"; do
    key="${pair%%=*}"
    expected="${pair#*=}"
    if ! actual="$(sysctl -n "$key" 2>&1)"; then
      warn_t L10N_WARN_SYSCTL_READ_FAILED "Failed to read sysctl key '{1}': {2}" "$key" "$actual"
      had_err=1
      continue
    fi
    # sysctl separates multi-value fields (e.g. tcp_rmem) with tabs; normalize whitespace.
    actual="$(printf '%s' "$actual" | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//')"
    if [[ "$actual" != "$expected" ]]; then
      warn_t L10N_WARN_SYSCTL_MISMATCH "Sysctl key '{1}' rejected or overridden (expected '{2}', got '{3}')" "$key" "$expected" "$actual"
      had_err=1
    fi
  done

  return "$had_err"
}

configure_network_tuning() (
  local cfg="/etc/sysctl.d/99-zzz-network-tuning.conf"
  local release_only=false
  [[ "$ENABLE_BBR" != true && "$ENABLE_TCP_BUFFER_TUNING" != true ]] && release_only=true
  local lock_fd
  exec {lock_fd}< "${cfg%/*}"
  flock -x "$lock_fd"
  local marker="# Reserved ports added by vps-setup.sh: "
  local legacy_marker="# Inherited reserved ports: "
  local previous_lines="" previous_owned="" legacy_ports=""
  if [[ -f "$cfg" ]]; then
    previous_lines="$(sed -n '/^# Reserved ports added by vps-setup\.sh: /p; /^# Inherited reserved ports: /p; /^# Preserve reservations from the older untracked drop-in\.$/p; /^-net\.ipv4\.ip_local_reserved_ports = /p' "$cfg")"
    previous_owned="$(sed -n 's/^# Reserved ports added by vps-setup\.sh: //p' <<< "$previous_lines")"
    if [[ "$previous_lines" == *"$legacy_marker"* ]]; then
      legacy_ports="$(sed -n 's/^# Inherited reserved ports: //p' <<< "$previous_lines")"
    elif [[ "$previous_lines" != *"$marker"* || "$previous_lines" == *"# Preserve reservations from the older untracked drop-in."* ]]; then
      legacy_ports="$(sed -n 's/^-net\.ipv4\.ip_local_reserved_ports = //p' <<< "$previous_lines")"
    fi
  fi
  [[ "$release_only" == false || "$previous_lines" == *"$marker"* ]] || return 0
  step_t L10N_STEP_NET_TUNING "Network Tuning (BBR, Buffers & Connection Sysctls)"

  local live_ports="" reserved_ports="" added_ports="" pending_ports="" has_listeners=0
  local reservation_lines="$previous_lines" update_reservations=false ssh_listener="" extra_listeners=""
  if [[ "$ENABLE_TCP_BUFFER_TUNING" == "true" ]]; then
    ssh_listener="$SSH_PORT"
    extra_listeners="$EXTRA_PORTS"
  fi
  if live_ports="$(sysctl -n net.ipv4.ip_local_reserved_ports 2>/dev/null)"; then
    local plan
    plan="$(plan_reserved_ports "$live_ports" "$previous_owned" "$ssh_listener" "$extra_listeners" "$legacy_ports")"
    IFS='|' read -r reserved_ports added_ports pending_ports has_listeners legacy_ports <<< "$plan"
    reservation_lines=""
    if [[ "$has_listeners" == 1 || -n "$previous_owned" || -n "$legacy_ports" ]]; then
      # Keep old and new ownership until the kernel confirms the write, so a failed run can retry.
      printf -v reservation_lines '%s%s\n-net.ipv4.ip_local_reserved_ports = %s' "$marker" "$pending_ports" "$reserved_ports"
      update_reservations=true
    fi
    if [[ -n "$legacy_ports" ]]; then
      reservation_lines+=$'\n'"${legacy_marker}${legacy_ports}"
    fi
  fi

  if [[ "$release_only" == false ]]; then
    rm -f /etc/sysctl.d/99-bbr.conf
  fi
  local -a expected_sysctl=()
  local next_cfg
  next_cfg="$(mktemp "${cfg}.XXXXXX")"
  trap 'rm -f -- "$next_cfg"' EXIT
  {
    if [[ "$release_only" == true ]]; then
      # With tuning skipped, change only the tracked reservations.
      sed '/^# Reserved ports added by vps-setup\.sh: /d; /^# Inherited reserved ports: /d; /^# Preserve reservations from the older untracked drop-in\.$/d; /^-net\.ipv4\.ip_local_reserved_ports = /d' "$cfg"
    else
      echo "# Managed by vps-setup.sh (99-zzz-* ensures precedence over provider sysctl files)"
    fi
    if [[ "$ENABLE_BBR" == "true" ]]; then
      modprobe tcp_bbr 2>/dev/null || true
      if grep -qw bbr /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then
        echo "net.core.default_qdisc = ${QDISC_ALGO}"
        echo "net.ipv4.tcp_congestion_control = bbr"
        expected_sysctl+=("net.core.default_qdisc=${QDISC_ALGO}" "net.ipv4.tcp_congestion_control=bbr")
      else
        warn_t L10N_WARN_NO_BBR "Kernel does not report tcp_bbr support (container/custom kernel?). Skipping BBR."
      fi
    fi

    if [[ "$ENABLE_TCP_BUFFER_TUNING" == "true" ]]; then
      local mem_mib tier rmem_max wmem_max buf_def tcp_rmem tcp_wmem conntrack_max somaxconn syn_backlog netdev_backlog
      mem_mib="$(detect_mem_total_mib)"
      IFS=$'\t' read -r tier rmem_max wmem_max buf_def tcp_rmem tcp_wmem conntrack_max somaxconn syn_backlog netdev_backlog <<< "$(get_tcp_buffer_tier_values "$mem_mib")"
      info_t L10N_INFO_TCP_TIER "Detected {1} MiB RAM -> applying '{2}' network tier (rmem_max={3}, wmem_max={4}, somaxconn={5}, syn_backlog={6})." "$mem_mib" "$tier" "$rmem_max" "$wmem_max" "$somaxconn" "$syn_backlog" >&2
      echo "net.core.rmem_default = ${buf_def}"
      echo "net.core.wmem_default = ${buf_def}"
      echo "net.core.rmem_max = ${rmem_max}"
      echo "net.core.wmem_max = ${wmem_max}"
      echo "net.ipv4.tcp_rmem = ${tcp_rmem}"
      echo "net.ipv4.tcp_wmem = ${tcp_wmem}"
      echo "net.ipv4.tcp_mtu_probing = 1"
      echo "net.ipv4.ip_local_port_range = 10240 65535"
      echo "net.ipv4.tcp_tw_reuse = 1"
      echo "net.ipv4.tcp_syncookies = 1"
      echo "net.core.somaxconn = ${somaxconn}"
      echo "net.ipv4.tcp_max_syn_backlog = ${syn_backlog}"
      # netdev_max_backlog is not namespaced in containers; keep '-' prefix for systemd-sysctl.
      echo "-net.core.netdev_max_backlog = ${netdev_backlog}"
      # nf_conntrack may not be loaded at boot before nftables; keep '-' prefix for systemd-sysctl.
      echo "-net.netfilter.nf_conntrack_max = ${conntrack_max}"
      expected_sysctl+=(
        "net.core.rmem_default=${buf_def}"
        "net.core.wmem_default=${buf_def}"
        "net.core.rmem_max=${rmem_max}"
        "net.core.wmem_max=${wmem_max}"
        "net.ipv4.tcp_rmem=${tcp_rmem}"
        "net.ipv4.tcp_wmem=${tcp_wmem}"
        "net.ipv4.tcp_mtu_probing=1"
        "net.ipv4.ip_local_port_range=10240 65535"
        "net.ipv4.tcp_tw_reuse=1"
        "net.ipv4.tcp_syncookies=1"
        "net.core.somaxconn=${somaxconn}"
        "net.ipv4.tcp_max_syn_backlog=${syn_backlog}"
      )
      if [[ -w /proc/sys/net/core/netdev_max_backlog ]]; then
        expected_sysctl+=("net.core.netdev_max_backlog=${netdev_backlog}")
      fi
      if [[ -w /proc/sys/net/netfilter/nf_conntrack_max ]]; then
        expected_sysctl+=("net.netfilter.nf_conntrack_max=${conntrack_max}")
      fi
    fi
    if [[ -n "$reservation_lines" ]]; then
      printf '%s\n' "$reservation_lines"
    fi
  } > "$next_cfg"
  chmod 644 "$next_cfg"
  mv -f "$next_cfg" "$cfg"

  if [[ "$update_reservations" == true && -w /proc/sys/net/ipv4/ip_local_reserved_ports ]]; then
    expected_sysctl+=("net.ipv4.ip_local_reserved_ports=${reserved_ports}")
  fi
  if (( ${#expected_sysctl[@]} == 0 )) && [[ "$update_reservations" != true ]]; then
    info_t L10N_INFO_NET_NONE "No applicable network tuning keys written to {1}." "$cfg"
    return 0
  fi

  if [[ "$release_only" == true ]]; then
    if [[ "$update_reservations" == true && -w /proc/sys/net/ipv4/ip_local_reserved_ports ]]; then
      sysctl -q -w "net.ipv4.ip_local_reserved_ports=${reserved_ports}" ||
        warn_t L10N_WARN_SYSCTL_W_FAILED "sysctl -w {1}={2} failed:" net.ipv4.ip_local_reserved_ports "$reserved_ports"
    fi
  elif apply_and_verify_sysctl "$cfg" "${expected_sysctl[@]}"; then
    local eff_cc eff_qdisc
    eff_cc="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || echo n/a)"
    eff_qdisc="$(sysctl -n net.core.default_qdisc 2>/dev/null || echo n/a)"
    ok_t L10N_OK_NET_TUNED "Network tuning applied ({1}; cc={2}, qdisc={3})." "$cfg" "$eff_cc" "$eff_qdisc"
  else
    warn_t L10N_WARN_NET_PARTIAL "Network tuning in {1} was rejected or only partially applied (see warnings above)." "$cfg"
  fi
  if [[ "$update_reservations" == true ]] &&
     live_ports="$(sysctl -n net.ipv4.ip_local_reserved_ports 2>/dev/null)" && [[ "$live_ports" == "$reserved_ports" ]]; then
    if [[ "$has_listeners" == 0 ]]; then
      if [[ -n "$legacy_ports" ]]; then
        # The inherited assignment must keep the full verified set, including administrator reservations.
        sed -i '/^# Reserved ports added by vps-setup\.sh: /d' "$cfg"
      else
        # No listener reservations remain; leave persistence to the original administrator settings.
        sed -i '/^# Reserved ports added by vps-setup\.sh: /d; /^-net\.ipv4\.ip_local_reserved_ports = /d' "$cfg"
      fi
    elif [[ "$added_ports" != "$pending_ports" ]]; then
      sed -i "s|^# Reserved ports added by vps-setup\.sh: .*|${marker}${added_ports}|" "$cfg"
    fi
  fi
)

configure_nofile_limits() {
  local cfg="/etc/security/limits.d/99-vps-nofile.conf"
  if [[ "$ENABLE_NOFILE_TUNING" != "true" ]]; then
    if [[ -e "$cfg" || -L "$cfg" ]]; then
      rm -f "$cfg"
      info_t L10N_INFO_NOFILE_REMOVED "Removed managed PAM open-file limits drop-in ({1}); systemd defaults preserved." "$cfg"
    fi
    return 0
  fi
  step_t L10N_STEP_NOFILE "Open-File Limits (PAM limits.d)"

  local eff_soft eff_hard clamped_from
  IFS=$'\t' read -r eff_soft eff_hard clamped_from <<< "$(resolve_nofile_limits "$NOFILE_LIMIT")"
  if [[ -n "$clamped_from" ]]; then
    warn_t L10N_WARN_NOFILE_CLAMPED "Clamped nofile soft limit from {1} to {2} (kernel fs.nr_open / session ceiling)." "$clamped_from" "$eff_soft"
  fi

  mkdir -p /etc/security/limits.d
  cat <<EOF > "$cfg"
# Managed by vps-setup.sh (opt-in PAM nofile limits; systemd DefaultLimitNOFILE left untouched)
*    soft nofile ${eff_soft}
*    hard nofile ${eff_hard}
root soft nofile ${eff_soft}
root hard nofile ${eff_hard}
EOF
  chmod 644 "$cfg"
  ok_t L10N_OK_NOFILE_CONFIGURED "Configured PAM open-file limits in {1} (soft={2}, hard={3}; systemd defaults preserved)." "$cfg" "$eff_soft" "$eff_hard"
}

configure_zram() {
  if ! should_enable_zram; then
    if [[ "$ENABLE_ZRAM" == "false" ]]; then
      local removed_zram=false
      if file_has_managed_marker /etc/systemd/zram-generator.conf; then
        rm -f /etc/systemd/zram-generator.conf
        removed_zram=true
      fi
      if file_has_managed_marker /etc/default/zramswap; then
        rm -f /etc/default/zramswap
        removed_zram=true
      fi
      if [[ "$removed_zram" == "true" ]]; then
        if has_systemd_pid1; then
          systemctl stop dev-zram0.swap systemd-zram-setup@zram0.service 2>/dev/null || true
          systemctl disable --now zramswap.service 2>/dev/null || true
          systemctl daemon-reload
        fi
        swapoff /dev/zram0 2>/dev/null || true
        info_t L10N_INFO_ZRAM_REMOVED "Disabled and removed managed zram swap configuration."
      fi
    fi
    return 0
  fi
  step_t L10N_STEP_ZRAM "Zram Compressed RAM Swap"

  if ! modprobe zram 2>/dev/null; then
    warn_t L10N_WARN_NO_ZRAM_MOD "Kernel does not support zram module; skipping zram."
    return 0
  fi
  if ! zram_algo_supported "$ZRAM_ALGO"; then
    local avail_zram_algos=""
    avail_zram_algos="$(tr -d '[]' < /sys/block/zram0/comp_algorithm 2>/dev/null || true)"
    die_t L10N_ERR_VAL_ZRAM_ALGO_UNSUPPORTED "Unsupported ZRAM_ALGO '{1}' (kernel supports: {2})." "$ZRAM_ALGO" "${avail_zram_algos:-unknown}"
  fi

  local zram_mib max_mib
  zram_mib="$(compute_zram_size_mib)"
  max_mib="$(parse_size_to_mib "$ZRAM_MAX_SIZE")"

  if dpkg -s systemd-zram-generator >/dev/null 2>&1; then
    local size_expr
    if (( max_mib > 0 )); then
      size_expr="min(ram * ${ZRAM_FRACTION}, ${max_mib})"
    else
      size_expr="ram * ${ZRAM_FRACTION}"
    fi
    cat <<EOF > /etc/systemd/zram-generator.conf
# Managed by vps-setup.sh (Fedora-style zram-generator config)
[zram0]
zram-size = ${size_expr}
compression-algorithm = ${ZRAM_ALGO}
swap-priority = 100
EOF
    # Stop existing zram swap first in case package postinst or an earlier run activated default ram/2
    systemctl stop dev-zram0.swap systemd-zram-setup@zram0.service 2>/dev/null || true
    swapoff /dev/zram0 2>/dev/null || true
    systemctl daemon-reload
    systemctl start dev-zram0.swap
    ok_t L10N_OK_ZRAM_GENERATOR "Enabled zram via systemd-zram-generator ({1} -> ~{2} MiB, algo={3}, priority=100)." "$size_expr" "$zram_mib" "$ZRAM_ALGO"
  elif dpkg -s zram-tools >/dev/null 2>&1; then
    rm -f /etc/systemd/zram-generator.conf
    cat <<EOF > /etc/default/zramswap
# Managed by vps-setup.sh
ALGO=${ZRAM_ALGO}
SIZE=${zram_mib}
PRIORITY=100
EOF
    systemctl enable --now zramswap.service
    systemctl restart zramswap.service
    ok_t L10N_OK_ZRAM_TOOLS "Enabled zram via zram-tools ({1} MiB, algo={2}, priority=100)." "$zram_mib" "$ZRAM_ALGO"
  else
    warn_t L10N_WARN_NO_ZRAM_PKG "Neither systemd-zram-generator nor zram-tools is installed; skipping zram."
  fi
}

configure_swap() {
  local target_mib
  target_mib="$(parse_size_to_mib "$SWAP_SIZE")"

  if (( target_mib > 0 )); then
    step_t L10N_STEP_SWAP "Swap ({1})" "$SWAP_SIZE"
    if is_container; then
      warn_t L10N_WARN_SWAP_CONTAINER "Running inside a container; skipping swapfile creation (host manages swap)."
    else
      local current_mib active_swaps
      current_mib="$(swapon --show=NAME,SIZE --bytes --noheadings 2>/dev/null | awk '$1 !~ /^\/dev\/zram/ {s+=$NF} END{printf "%.0f\n", int(s / 1048576)}')"
      active_swaps="$(swapon --show=NAME --noheadings 2>/dev/null || true)"

      if (( current_mib >= target_mib - 32 )); then
        info_t L10N_INFO_SWAP_MEETS_TARGET "Existing active disk swap ({1} MiB) already meets target ({2} MiB)." "$current_mib" "$target_mib"
      elif [[ -f /swapfile ]] && grep -Fxq '/swapfile' <<< "$active_swaps"; then
        warn_t L10N_WARN_SWAPFILE_ACTIVE "/swapfile is already active ({1} MiB total, below target {2} MiB). Leaving existing swapfile untouched." "$current_mib" "$target_mib"
      else
        local add_mib=$(( target_mib - current_mib ))
        local swap_path="" candidate="" suffix=1
        is_swap_candidate_free() {
          local p="$1"
          [[ ! -e "$p" && ! -L "$p" ]] || return 1
          ! grep -Fxq "$p" <<< "$active_swaps" || return 1
          if [[ -r /etc/fstab ]] && grep -qE "^[[:space:]]*${p}([[:space:]]|$)" /etc/fstab; then
            return 1
          fi
          return 0
        }
        for candidate in /swapfile /swapfile-extra; do
          if is_swap_candidate_free "$candidate"; then
            swap_path="$candidate"
            break
          fi
        done
        while [[ -z "$swap_path" ]]; do
          (( ++suffix ))
          candidate="/swapfile-extra-${suffix}"
          if is_swap_candidate_free "$candidate"; then
            swap_path="$candidate"
          fi
        done

        local swap_dir="${swap_path%/*}" avail_mib=""
        [[ -n "$swap_dir" ]] || swap_dir="/"
        avail_mib="$(df -Pm "$swap_dir" 2>/dev/null | awk 'NR==2 {print $4}')"
        if [[ "$avail_mib" =~ ^[0-9]+$ ]] && (( avail_mib <= add_mib + 128 )); then
          warn_t L10N_WARN_SWAP_NO_SPACE "Insufficient free disk space on {1} ({2} MiB available, need > {3} MiB for swapfile); skipping swapfile creation." "$swap_dir" "$avail_mib" "$(( add_mib + 128 ))"
        else
          info_t L10N_INFO_SWAP_CREATING "Creating {1} MiB swapfile at {2}..." "$add_mib" "$swap_path"
          local fs_type="" swap_ok=false
          fs_type="$(stat -f -c %T "$swap_dir" 2>/dev/null || true)"
          if [[ "$fs_type" == "btrfs" ]]; then
            if command -v btrfs >/dev/null 2>&1 && btrfs filesystem mkswapfile --help >/dev/null 2>&1; then
              btrfs filesystem mkswapfile --size "${add_mib}M" "$swap_path" && chmod 600 "$swap_path" && swap_ok=true
            else
              truncate -s 0 "$swap_path" && chattr +C "$swap_path" && dd if=/dev/zero of="$swap_path" bs=1M count="$add_mib" status=progress && chmod 600 "$swap_path" && mkswap "$swap_path" >/dev/null && swap_ok=true
            fi
          else
            { fallocate -l "${add_mib}M" "$swap_path" 2>/dev/null || dd if=/dev/zero of="$swap_path" bs=1M count="$add_mib" status=progress; } && chmod 600 "$swap_path" && mkswap "$swap_path" >/dev/null && swap_ok=true
          fi
          if [[ "$swap_ok" == "true" ]] && swapon "$swap_path"; then
            if ! grep -qE "^[[:space:]]*${swap_path}([[:space:]]|$)" /etc/fstab; then
              printf '%s none swap sw 0 0\n' "$swap_path" >> /etc/fstab
            fi
            local total_swap_mib
            total_swap_mib="$(free -m | awk '/^Swap:/{print $2}')"
            ok_t L10N_OK_SWAP_ENABLED "Swap enabled at {1} (total active swap now {2} MiB)." "$swap_path" "$total_swap_mib"
          else
            rm -f "$swap_path"
            warn_t L10N_WARN_SWAP_FAILED "Failed to create or enable swapfile at {1}; continuing without new swapfile." "$swap_path"
          fi
        fi
      fi
    fi
  fi

  local zram_active="false"
  if swapon --show=NAME --noheadings 2>/dev/null | grep '/dev/zram' >/dev/null; then
    zram_active="true"
  fi
  local eff_swappiness
  eff_swappiness="$(resolve_swappiness "$zram_active")"

  rm -f /etc/sysctl.d/99-swappiness.conf
  local mem_cfg="/etc/sysctl.d/99-zzz-memory-tuning.conf"
  if [[ -n "$eff_swappiness" && "$eff_swappiness" != "default" ]] || [[ "$zram_active" == "true" ]]; then
    local -a mem_expected=()
    {
      echo "# Managed by vps-setup.sh"
      if [[ -n "$eff_swappiness" && "$eff_swappiness" != "default" ]]; then
        echo "vm.swappiness = ${eff_swappiness}"
        mem_expected+=("vm.swappiness=${eff_swappiness}")
      fi
      if [[ "$zram_active" == "true" ]]; then
        echo "vm.page-cluster = 0"
        mem_expected+=("vm.page-cluster=0")
      fi
    } > "$mem_cfg"
    if apply_and_verify_sysctl "$mem_cfg" "${mem_expected[@]}"; then
      local cur_swappiness cur_page_cluster
      cur_swappiness="$(sysctl -n vm.swappiness 2>/dev/null || echo "$eff_swappiness")"
      cur_page_cluster="$(sysctl -n vm.page-cluster 2>/dev/null || echo n/a)"
      ok_t L10N_OK_MEM_TUNED "Memory tuning applied (swappiness={1}, page-cluster={2})." "$cur_swappiness" "$cur_page_cluster"
    else
      warn_t L10N_WARN_MEM_PARTIAL "Memory tuning in {1} was rejected or only partially applied (see warnings above)." "$mem_cfg"
    fi
  elif [[ -e "$mem_cfg" || -L "$mem_cfg" ]]; then
    rm -f "$mem_cfg"
    info_t L10N_INFO_MEM_REMOVED "Removed managed memory tuning drop-in ({1}); kernel defaults apply after sysctl reload/reboot." "$mem_cfg"
  fi
}

configure_log_limits() {
  local journal_cfg="/etc/systemd/journald.conf.d/99-vps-limit.conf"
  if [[ "$ENABLE_LOG_LIMITS" != "true" ]]; then
    if [[ -e "$journal_cfg" || -L "$journal_cfg" ]]; then
      rm -f "$journal_cfg"
      if has_systemd_pid1; then
        systemctl restart systemd-journald 2>/dev/null || true
      fi
      info_t L10N_INFO_LOGS_REMOVED "Removed managed journald limits drop-in ({1})." "$journal_cfg"
    fi
    return 0
  fi
  step_t L10N_STEP_LOGS "Journald & /var/log Protection"

  mkdir -p /etc/systemd/journald.conf.d
  cat <<EOF > "$journal_cfg"
# Managed by vps-setup.sh
[Journal]
SystemMaxUse=${JOURNAL_MAX_USE}
SystemMaxFileSize=${JOURNAL_MAX_FILE}
RuntimeMaxUse=${JOURNAL_RUNTIME_MAX}
RuntimeMaxFileSize=5M
MaxRetentionSec=14day
Compress=yes
EOF
  if has_systemd_pid1; then
    systemctl restart systemd-journald
    journalctl --vacuum-size="${JOURNAL_MAX_USE}" >/dev/null 2>&1 || true
  else
    warn_t L10N_WARN_NO_SYSTEMD "systemd is not running as PID 1; skipping runtime service action ({1})." "systemd-journald"
  fi

  if [[ -f /etc/logrotate.conf ]]; then
    sed -i 's/^#compress$/compress/' /etc/logrotate.conf
  fi
  for lr in /etc/logrotate.d/btmp /etc/logrotate.d/wtmp; do
    if [[ -f "$lr" ]] && ! grep -qE '^\s*maxsize\s' "$lr"; then
      cp -a "$lr" "${lr}.bak"
      sed -i '/^[[:space:]]*rotate[[:space:]]/i \    maxsize 10M' "$lr"
      if command -v logrotate >/dev/null 2>&1 && ! logrotate -d /etc/logrotate.conf >/dev/null 2>&1; then
        warn_t L10N_WARN_LOGROTATE_RESTORE "logrotate validation failed after editing {1}; restoring backup." "$lr"
        mv -f "${lr}.bak" "$lr"
      else
        rm -f "${lr}.bak"
      fi
    fi
  done

  apt-get clean
  ok_t L10N_OK_LOGS_CAPPED "Capped systemd-journald ({1}, file={2}, runtime={3}) and tightened log rotation." "$JOURNAL_MAX_USE" "$JOURNAL_MAX_FILE" "$JOURNAL_RUNTIME_MAX"
}

configure_time_ntp() {
  step_t L10N_STEP_TIME "Timezone & NTP"
  if command -v timedatectl >/dev/null 2>&1 && has_systemd_pid1; then
    timedatectl set-timezone "$TIMEZONE"
  else
    ln -sf "/usr/share/zoneinfo/${TIMEZONE}" /etc/localtime
    printf '%s\n' "$TIMEZONE" > /etc/timezone
  fi
  if [[ "$ENABLE_NTP" == "true" ]]; then
    if is_container; then
      info_t L10N_INFO_NTP_CONTAINER "Running inside a container; clock sync is managed by the host."
    elif ! has_systemd_pid1; then
      warn_t L10N_WARN_NO_SYSTEMD "systemd is not running as PID 1; skipping runtime service action ({1})." "NTP"
    elif systemctl is-active --quiet chrony 2>/dev/null || dpkg -s chrony >/dev/null 2>&1; then
      systemctl enable --now chrony
      info_t L10N_INFO_NTP_CHRONY "Preserving active chrony NTP service."
    else
      timedatectl set-ntp true
      systemctl enable --now systemd-timesyncd
    fi
  fi
  ok_t L10N_OK_TIME_SET "Timezone set to {1}; NTP={2}." "$TIMEZONE" "$ENABLE_NTP"
}

save_non_secret_config() {
  local dest="$1"
  local -a keys=(
    ADMIN_USER ADMIN_NOPASSWD CREATE_DEPLOY_USER DEPLOY_USER DEPLOY_SHARE_SSH_KEY
    SSH_PORT DISABLE_PASSWORD_AUTH PERMIT_ROOT_LOGIN SSH_PQ_KEX FIREWALL_MODE EXTRA_PORTS
    ENABLE_FAIL2BAN FAIL2BAN_BANTIME FAIL2BAN_FINDTIME FAIL2BAN_MAXRETRY
    RUN_APT_UPGRADE APT_DIST_UPGRADE INSTALL_COMMON_TOOLS COMMON_TOOLS
    INSTALL_FETCH_TOOL ENABLE_UNATTENDED UNATTENDED_ALL_ORIGINS
    UNATTENDED_AUTO_REBOOT UNATTENDED_REBOOT_WITH_USERS UPGRADE_WINDOW_TZ
    UPGRADE_START_HHMM UPGRADE_RANDOM_MIN REBOOT_HHMM ENABLE_BBR QDISC_ALGO
    ENABLE_TCP_BUFFER_TUNING ENABLE_NOFILE_TUNING NOFILE_LIMIT SWAP_SIZE SWAPPINESS ENABLE_ZRAM ZRAM_FRACTION
    ZRAM_MAX_SIZE ZRAM_ALGO ENABLE_LOG_LIMITS JOURNAL_MAX_USE JOURNAL_MAX_FILE
    JOURNAL_RUNTIME_MAX TIMEZONE AUTO_TIMEZONE ENABLE_NTP UI_LANG LANG_BASE_URL PRESET_BASE_URL
  )
  (
    umask 077
    {
      echo "# Generated by vps-setup.sh (passwords intentionally omitted)"
      local k
      for k in "${keys[@]}"; do
        printf '%s=%q\n' "$k" "${!k}"
      done
    } > "$dest"
  )
  chmod 600 "$dest"
  ok_t L10N_OK_SAVED_CONFIG "Saved reusable config to {1}" "$dest"
}

print_plan_summary() {
  local mem_mib tier zram_will_enable="false" zram_mib zram_desc eff_swap
  mem_mib="$(detect_mem_total_mib)"
  IFS=$'\t' read -r tier _ <<< "$(get_tcp_buffer_tier_values "$mem_mib")"

  local w_set="" w_unchanged="" w_locked="" w_disabled="" w_enabled="" w_auto="" w_default=""
  fmt_msg w_set       L10N_STATE_SET       "set"
  fmt_msg w_unchanged L10N_STATE_UNCHANGED "unchanged/disabled"
  fmt_msg w_locked    L10N_STATE_LOCKED    "locked"
  fmt_msg w_disabled  L10N_STATE_DISABLED  "disabled"
  fmt_msg w_enabled   L10N_STATE_ENABLED   "enabled"
  fmt_msg w_auto      L10N_STATE_AUTO      "auto"
  fmt_msg w_default   L10N_STATE_DEFAULT   "default"

  if should_enable_zram; then
    zram_will_enable="true"
    zram_mib="$(compute_zram_size_mib)"
    fmt_msg zram_desc L10N_SUM_ZRAM_ON "{1} ({2}: {3} MiB = min({4} MiB * {5}, {6}), {7})" "$w_enabled" "$ENABLE_ZRAM" "$zram_mib" "$mem_mib" "$ZRAM_FRACTION" "$ZRAM_MAX_SIZE" "$ZRAM_ALGO"
  else
    fmt_msg zram_desc L10N_SUM_ZRAM_OFF "{1} ({2})" "$w_disabled" "$ENABLE_ZRAM"
  fi
  eff_swap="$(resolve_swappiness "$zram_will_enable")"

  local admin_pw_state="$w_unchanged"
  [[ -n "${ADMIN_PASSWORD:-}" ]] && admin_pw_state="$w_set"

  local deploy_desc="$w_disabled" deploy_pw_state="$w_locked"
  [[ -n "${DEPLOY_PASSWORD:-}" ]] && deploy_pw_state="$w_set"
  if [[ "$CREATE_DEPLOY_USER" == "true" ]]; then
    fmt_msg deploy_desc L10N_SUM_DEPLOY_DETAIL "{1} (share_key={2}, password={3})" "$DEPLOY_USER" "$DEPLOY_SHARE_SSH_KEY" "$deploy_pw_state"
  fi

  local ssh_pw_state="$w_enabled"
  [[ "$DISABLE_PASSWORD_AUTH" == "true" ]] && ssh_pw_state="$w_disabled"

  local fw_extra=""
  [[ -n "$EXTRA_PORTS" ]] && fmt_msg fw_extra L10N_SUM_FW_EXTRA " (extra ports: {1})" "$EXTRA_PORTS"

  local tools_desc="$w_disabled"
  [[ "$INSTALL_COMMON_TOOLS" == "true" ]] && tools_desc="${COMMON_TOOLS}"

  local fetch_desc="$w_disabled"
  [[ "$INSTALL_FETCH_TOOL" == "true" ]] && fmt_msg fetch_desc L10N_SUM_FETCH_AUTO "auto (fastfetch -> neofetch after apt update)"

  local ua_extra=""
  [[ "$ENABLE_UNATTENDED" == "true" ]] && fmt_msg ua_extra L10N_SUM_UA_EXTRA " (all_origins={1}, auto_reboot={2}, reboot_with_users={3})" "$UNATTENDED_ALL_ORIGINS" "$UNATTENDED_AUTO_REBOOT" "$UNATTENDED_REBOOT_WITH_USERS"

  local tcp_extra=""
  [[ "$ENABLE_TCP_BUFFER_TUNING" == "true" ]] && fmt_msg tcp_extra L10N_SUM_TCP_TIER " ({1} MiB -> {2} tier)" "$mem_mib" "$tier"

  local swap_auto_tag="" zram_pc_tag=""
  [[ "$SWAPPINESS" == "auto" ]] && swap_auto_tag=" ($w_auto)"
  [[ "$zram_will_enable" == "true" ]] && zram_pc_tag=", page-cluster=0"

  local log_extra=""
  [[ "$ENABLE_LOG_LIMITS" == "true" ]] && fmt_msg log_extra L10N_SUM_LOG_DETAIL " (journald max={1}, file={2}, runtime={3})" "$JOURNAL_MAX_USE" "$JOURNAL_MAX_FILE" "$JOURNAL_RUNTIME_MAX"

  local nofile_desc=""
  if [[ "$ENABLE_NOFILE_TUNING" == "true" ]]; then
    local eff_soft eff_hard _
    IFS=$'\t' read -r eff_soft eff_hard _ <<< "$(resolve_nofile_limits "$NOFILE_LIMIT")"
    fmt_msg nofile_desc L10N_SUM_NOFILE_ON "{1} (PAM limits.d soft={2}, hard={3}; systemd defaults untouched)" "$w_enabled" "$eff_soft" "$eff_hard"
  else
    fmt_msg nofile_desc L10N_SUM_NOFILE_OFF "{1} (systemd defaults untouched)" "$w_disabled"
  fi

  local ssh_keys_count=0 ssh_keys_desc="$w_disabled"
  if [[ -n "$RESOLVED_SSH_KEYS" ]]; then
    ssh_keys_count="$(grep -c '[^[:space:]]' <<< "$RESOLVED_SSH_KEYS" || true)"
    fmt_msg ssh_keys_desc L10N_SUM_SSH_KEYS_COUNT "{1} key(s) configured" "$ssh_keys_count"
  else
    fmt_msg ssh_keys_desc L10N_SUM_SSH_KEYS_NONE "none"
  fi

  step_t L10N_STEP_SUMMARY "Resolved Configuration"
  echo_t L10N_SUM_ADMIN       "  Admin user         : {1} (nopasswd={2}, password={3})" "$ADMIN_USER" "$ADMIN_NOPASSWD" "$admin_pw_state"
  echo_t L10N_SUM_DEPLOY      "  Deploy user        : {1}" "$deploy_desc"
  echo_t L10N_SUM_SSH         "  SSH                : port={1}, password_auth={2}, root_login={3}, pq_kex={4}" "$SSH_PORT" "$ssh_pw_state" "$PERMIT_ROOT_LOGIN" "$SSH_PQ_KEX"
  echo_t L10N_SUM_SSH_KEYS    "  SSH keys           : {1}" "$ssh_keys_desc"
  echo_t L10N_SUM_FIREWALL    "  Firewall           : {1}{2}" "$FIREWALL_MODE" "$fw_extra"
  echo_t L10N_SUM_FAIL2BAN    "  Fail2ban           : {1} (bantime={2}, findtime={3}, maxretry={4})" "$ENABLE_FAIL2BAN" "$FAIL2BAN_BANTIME" "$FAIL2BAN_FINDTIME" "$FAIL2BAN_MAXRETRY"
  echo_t L10N_SUM_APT         "  APT Upgrade now    : {1} (dist_upgrade={2})" "$RUN_APT_UPGRADE" "$APT_DIST_UPGRADE"
  echo_t L10N_SUM_TOOLS       "  Common tools       : {1}" "$tools_desc"
  echo_t L10N_SUM_FETCH       "  System fetch tool  : {1}" "$fetch_desc"
  echo_t L10N_SUM_UNATTENDED  "  Unattended upgrades: {1}{2}" "$ENABLE_UNATTENDED" "$ua_extra"
  if [[ "$ENABLE_UNATTENDED" == "true" ]]; then
    echo_t L10N_SUM_UPGRADE_WIN "  Upgrade window     : {1} (+{2}m) {3} -> currently {4} {5} (reboot at {6} {3} / currently {7} {5})" "$UPGRADE_START_HHMM" "$UPGRADE_RANDOM_MIN" "$UPGRADE_WINDOW_TZ" "$LOCAL_UPGRADE_HHMM" "$TIMEZONE" "$REBOOT_HHMM" "$LOCAL_REBOOT_HHMM"
  fi
  echo_t L10N_SUM_NETWORK     "  Network tuning     : BBR={1} (qdisc={2}), TCP_buffers={3}{4}" "$ENABLE_BBR" "$QDISC_ALGO" "$ENABLE_TCP_BUFFER_TUNING" "$tcp_extra"
  echo_t L10N_SUM_NOFILE      "  Open-file limits   : {1}" "$nofile_desc"
  echo_t L10N_SUM_SWAP        "  Swap & Memory      : swap={1}, swappiness={2}{3}, zram={4}{5}" "$SWAP_SIZE" "${eff_swap:-$w_default}" "$swap_auto_tag" "$zram_desc" "$zram_pc_tag"
  echo_t L10N_SUM_LOGS        "  Log protection     : {1}{2}" "$ENABLE_LOG_LIMITS" "$log_extra"
  echo_t L10N_SUM_TIME        "  Timezone / NTP     : {1} / {2}" "$TIMEZONE" "$ENABLE_NTP"
}

print_verification_report() {
  step_t L10N_STEP_VERIFY "Post-Setup Verification"
  echo_t L10N_VER_USERS "--- Users ---"
  id "$ADMIN_USER"
  [[ "$CREATE_DEPLOY_USER" == "true" ]] && id "$DEPLOY_USER"
  echo_t L10N_VER_SSH "--- SSH Effective ---"
  sshd -T | grep -E '^(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|authenticationmethods|kexalgorithms)' || true
  echo_t L10N_VER_FIREWALL "--- Firewall ---"
  case "$FIREWALL_MODE" in
    ufw) ufw status ;;
    nftables-setup|nftables-keep) nft list ruleset 2>/dev/null | head -n 30 || true ;;
    none) echo_t L10N_VER_FW_NONE "Firewall not managed." ;;
  esac
  if [[ "$ENABLE_FAIL2BAN" == "true" ]]; then
    echo_t L10N_VER_FAIL2BAN "--- Fail2ban ---"
    fail2ban-client status sshd || true
  fi
  echo_t L10N_VER_SWAP "--- Swap, Zram & Kernel Tuning ---"
  free -h
  swapon --show || true
  sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc net.core.rmem_max net.core.wmem_max net.core.somaxconn net.ipv4.tcp_max_syn_backlog net.ipv4.ip_local_port_range net.ipv4.ip_local_reserved_ports net.ipv4.tcp_tw_reuse vm.swappiness vm.page-cluster 2>/dev/null || true
  if [[ "$ENABLE_NOFILE_TUNING" == "true" ]]; then
    echo_t L10N_VER_NOFILE "--- Open-File Limits ---"
    grep -vE '^[[:space:]]*(#|$)' /etc/security/limits.d/99-vps-nofile.conf 2>/dev/null || true
  fi
  if [[ "$ENABLE_LOG_LIMITS" == "true" ]]; then
    echo_t L10N_VER_JOURNAL "--- Journal Disk Usage ---"
    journalctl --disk-usage || true
  fi
  echo_t L10N_VER_TIME "--- Time ---"
  if command -v timedatectl >/dev/null 2>&1 && has_systemd_pid1; then
    timedatectl
  else
    cat /etc/timezone 2>/dev/null || date
  fi
  if [[ "$ENABLE_UNATTENDED" == "true" ]]; then
    echo_t L10N_VER_TIMERS "--- Upgrade Timers ---"
    has_systemd_pid1 && systemctl list-timers apt-daily.timer apt-daily-upgrade.timer --no-pager || true
  fi
}

# ==============================================================================
# Main
# ==============================================================================
main() {
  parse_args "$@"
  validate_bool_settings
  [[ -z "$ADMIN_USER" ]] && ADMIN_USER="$(detect_default_admin_user)"

  if [[ "$DRY_RUN" != "true" && "$EUID" -ne 0 ]]; then
    die_t L10N_ERR_NEED_ROOT "Please run as root (e.g. sudo bash {1})." "$0"
  fi

  if [[ -n "$LOADED_PRESET_SOURCE" ]]; then
    info_t L10N_INFO_PRESET_LOADED "Loaded preset '{1}' ({2})." "$PRESET_NAME" "${LOADED_PRESET_SOURCE}${LOADED_PRESET_VERSION:+, v$LOADED_PRESET_VERSION}"
    if [[ "$LOADED_PRESET_SOURCE" =~ ^https:// ]]; then
      info_t L10N_INFO_PRESET_SEC_SETTINGS "Preset-baseline security settings (pre-prompt/key-discovery): admin={1}, nopasswd={2}, deploy={3}, root_login={4}, disable_pw_auth={5}, pq_kex={6}, firewall={7}, pubkey_override={8}" \
        "$ADMIN_USER" "$ADMIN_NOPASSWD" "$CREATE_DEPLOY_USER" "$PERMIT_ROOT_LOGIN" "$DISABLE_PASSWORD_AUTH" "$SSH_PQ_KEX" "$FIREWALL_MODE" "$([[ -n "$SSH_PUBLIC_KEY" ]] && echo yes || echo no)"
    fi
  fi

  if [[ "$INTERACTIVE" == "true" ]]; then
    [[ -t 0 ]] || die_t L10N_ERR_NEED_TTY "Interactive mode requires a TTY (pass --non-interactive for automated runs)."
    prompt_select_language
    gather_interactive_options
  else
    [[ -z "$UI_LANG" ]] && UI_LANG="en"
    if [[ "$PROMPT_ADMIN_PASSWORD" == "true" && -z "$ADMIN_PASSWORD" ]]; then
      if [[ -t 0 ]]; then
        prompt_admin_password_if_needed
      elif [[ "$DRY_RUN" != "true" ]]; then
        die_t L10N_ERR_NEED_TTY "Interactive mode requires a TTY (pass --non-interactive for automated runs)."
      fi
    fi
    discover_or_prompt_ssh_keys
    if [[ "$AUTO_TIMEZONE" == "true" ]]; then
      detect_timezone_by_ip || warn_t L10N_WARN_GEOIP_FALLBACK "Falling back to configured TIMEZONE={1}." "$TIMEZONE"
    fi
  fi

  validate_all_inputs
  print_plan_summary

  if [[ "$DRY_RUN" == "true" ]]; then
    info_t L10N_INFO_DRY_RUN "Dry-run enabled; no changes made."
    exit 0
  fi

  if [[ "$INTERACTIVE" == "true" ]]; then
    local proceed="true"
    prompt_bool_t proceed "true" L10N_PROMPT_PROCEED "Proceed with applying this configuration?"
    [[ "$proceed" == "true" ]] || { info_t L10N_INFO_ABORTED "Aborted."; exit 0; }
  fi

  install_packages
  configure_time_ntp
  configure_users
  unset ADMIN_PASSWORD DEPLOY_PASSWORD
  configure_ssh_hardening
  configure_firewall
  configure_fail2ban
  configure_unattended_upgrades
  configure_network_tuning
  configure_nofile_limits
  configure_zram
  configure_swap
  configure_log_limits

  if [[ -n "$SAVE_CONFIG_PATH" ]]; then
    save_non_secret_config "$SAVE_CONFIG_PATH"
  elif [[ "$INTERACTIVE" == "true" ]]; then
    local save_cfg="false"
    prompt_bool_t save_cfg "false" L10N_PROMPT_SAVE_CONFIG "Save these settings (without passwords) to /root/vps.conf for reuse?"
    [[ "$save_cfg" == "true" ]] && save_non_secret_config "/root/vps.conf"
  fi

  print_verification_report
  ok_t L10N_OK_COMPLETE "Server setup complete! Test logging in as '{1}' in a new terminal before closing this session." "$ADMIN_USER"
}

main "$@"
