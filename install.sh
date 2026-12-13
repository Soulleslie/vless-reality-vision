#!/usr/bin/env bash
# VLESS + REALITY + Vision 节点管理脚本：Debian/Ubuntu + Xray-core。
# 请先下载为普通文件后运行，不支持 curl | bash（安装过程需要读取终端输入）。
# shellcheck disable=SC2030,SC2031 # 自有域名操作用子 shell 隔离状态，持久化通过安装记录重新读取。
# shellcheck disable=SC2016 # 下方单引号内的 $name 是 jq 变量，不由 Bash 展开。
set -Eeuo pipefail
umask 077

SCRIPT_VERSION='2.10.0'
SCRIPT_PATH="${BASH_SOURCE[0]}"
XRAY_API='https://api.github.com/repos/XTLS/Xray-core/releases'
XRAY_BIN='/usr/local/bin/xray'
CONFIG_DIR='/usr/local/etc/xray'
CONFIG='/usr/local/etc/xray/config.json'
MARKER='/usr/local/etc/xray/.vless-reality-owned'
SERVICE='/etc/systemd/system/xray.service'
MANAGER='/root/vless-reality-setup.sh'
SHORTCUT='/usr/local/bin/vless-reality'
SHORTCUT_TAG='# vless-reality-setup shortcut'
MANAGER_URL='https://raw.githubusercontent.com/Soulleslie/vless-reality-vision/main/install.sh'
MANAGER_TAG='VLESS + REALITY + Vision 节点管理脚本'
LINK_FILE='/root/vless-reality-link.txt'
TFO_SYSCTL='/etc/sysctl.d/99-vless-reality-tfo.conf'
TFO_TAG='# vless-reality-setup: TCP Fast Open'
TEMP_DIR=''
TEMP_BIN=''
RELEASE_VERSION=''
RELEASE_URL=''
RELEASE_SHA256=''
PORT=''
SNI=''
NODE_NAME=''
SERVER_IP=''
PUBLIC_KEY=''
SHORT_ID=''
INSTALL_STARTED=0
INSTALL_COMMITTED=0
MANAGER_COPIED=0
TFO_ENABLED=0
VLESS_DECRYPTION='none'
CLIENT_ENCRYPTION='none'
NODE_MODE='external'
ADDR_MODE='auto'
ADDR_DOMAIN=''
XHTTP_PATH=''
SELF_DIR='/etc/vless-reality-self'
SELF_SITE='/etc/nginx/conf.d/vless-reality-self.conf'
SELF_WEB='/var/www/vless-reality-self'
SELF_RENEW_SERVICE='/etc/systemd/system/vless-reality-cert.service'
SELF_RENEW_TIMER='/etc/systemd/system/vless-reality-cert.timer'
SELF_METHOD=''
SELF_EMAIL=''
SELF_CREDENTIALS=''
SELF_INPUT_DOMAIN=''
SELF_STARTED=0
SELF_OPERATION_LOCKED=0
SELF_POLICY='/usr/sbin/policy-rc.d'
APT_HISTORY='/var/log/apt/history.log'
APT_ARCHIVES='/var/cache/apt/archives'
TRACKED_PACKAGES=''
NEW_PORT=''
NEW_SNI=''
VLESS_APT_INDEX_READY=0
VLESS_APT_INDEX_AT=0
SNI_CANDIDATES=(
    www.amazon.com www.samsung.com www.nvidia.com
    digitalassets.tesla.com electronics.sony.com www.xbox.com amd.com
    assets-xbxweb.xbox.com s7mbrstream.scene7.com d.impactradius-event.com
    www.oracle.com acctcdn.msftauth.net cdn-dynmedia-1.microsoft.com
    j.6sc.co lpcdn.lpsnmedia.net ds-aksb-a.akamaihd.net
    gray-config-prod.api.arc-cdn.net img-prod-cms-rt-microsoft-com.akamaized.net
    vscjava.gallerycdn.vsassets.io th.bing.com d2c.aws.amazon.com
    gsp-ssl.ls.apple.com rum.hlx.page www.wowt.com www.amd.com
    sisu.xboxlive.com cdn.userway.org assets.adobedtm.com www.tesla.com
    catalog.gamepass.com cdnssl.clicktale.net aws.com res-1.cdn.office.net
    www.aws.com ts3.tc.mm.bing.net beacon.gtv-pub.com
    d3agakyjgjv5i8.cloudfront.net drivers.amd.com fpinit.itunes.apple.com
    api.company-target.com tag-logger.demandbase.com cua-chat-ui.tesla.com
    store-images.s-microsoft.com gray-wowt-prod.gtv-cdn.com www.sony.com
    cdn77.api.userway.org downloadmirror.intel.com c.6sc.co
    downloaddispatch.itunes.apple.com devblogs.microsoft.com
    static.cloud.coveo.com a.b.cdn.console.awsstatic.com cdn.bizible.com
    apps.mzstatic.com gray.video-player.arcpublishing.com www.xilinx.com
    prod.us-east-1.ui.gcr-chat.marketing.aws.dev snap.licdn.com
    gray-config-prod.api.cdn.arcpublishing.com c.s-microsoft.com
    aadcdn.msftauth.net www.bing.com cdn.bizibly.com s.go-mpulse.net
    publisher.liveperson.net mscom.demdex.net prod.log.shortbread.aws.dev
    visualstudio.microsoft.com
)

if [[ -t 1 && -z "${NO_COLOR:-}" && "${TERM:-dumb}" != dumb ]]; then
    GREEN=$'\033[32m' RED=$'\033[31m' YELLOW=$'\033[33m' BOLD=$'\033[1m' RESET=$'\033[0m'
else
    GREEN='' RED='' YELLOW='' BOLD='' RESET=''
fi

say() { printf '%s\n' "$*"; }
ok() { printf '%s%s%s\n' "$GREEN" "$*" "$RESET"; }
warn() { printf '%s%s%s\n' "$YELLOW" "$*" "$RESET"; }
step() { printf '%s%s%s\n' "$BOLD" "$*" "$RESET"; }
fail() { printf '%s错误：%s%s\n' "$RED" "$*" "$RESET" >&2; exit 1; }
need_root() { [[ $EUID -eq 0 ]] || fail '请以 root 身份运行（可先执行 sudo -i）。'; }
need_command() { command -v "$1" >/dev/null 2>&1 || fail "缺少命令：$1"; }

valid_host() {
    (( ${#1} <= 253 )) || return 1
    [[ "$1" == *.* && "$1" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?[.])+[a-z]([a-z0-9-]{0,61}[a-z0-9])?$ ]]
}
valid_ipv4() {
    local part parts=()
    [[ "$1" =~ ^(0|[1-9][0-9]{0,2})([.](0|[1-9][0-9]{0,2})){3}$ ]] || return 1
    IFS=. read -r -a parts <<< "$1"
    for part in "${parts[@]}"; do (( 10#$part <= 255 )) || return 1; done
}
valid_port() {
    [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}
valid_node_name() {
    [[ -n "$1" && ${#1} -le 64 && "$1" != *$'\n'* ]]
}
port_free() {
    local listeners
    if command -v ss >/dev/null 2>&1; then
        listeners="$(ss -H -ltn "sport = :$1")" || fail "无法检查本机 TCP ${1}。"
        [[ -z "$listeners" ]]
    else
        [[ -r /proc/net/tcp && -r /proc/net/tcp6 ]] || fail '无法检查本机 TCP 端口。'
        awk -v port="$(printf '%04X' "$1")" \
            '$4 == "0A" && $2 ~ (":" port "$") { occupied = 1 } END { exit occupied }' \
            /proc/net/tcp /proc/net/tcp6
    fi
}
choose_port() {
    local raw
    while true; do
        read -r -p '请输入节点 TCP 端口（直接回车使用 443）：' raw || fail '已取消输入。'
        [[ -n "$raw" ]] || raw=443
        if ! valid_port "$raw"; then
            warn '端口无效，请输入 1–65535 的数字。' >&2
            continue
        fi
        if ! port_free "$((10#$raw))"; then
            warn "本机 TCP $((10#$raw)) 已被占用，请输入其他端口（例如 8443）。" >&2
            continue
        fi
        PORT="$((10#$raw))"
        return 0
    done
}
public_ipv4() {
    local url ip
    for url in https://api.ipify.org https://ipv4.icanhazip.com https://ifconfig.me/ip; do
        ip="$(curl -4fsS --connect-timeout 5 --max-time 10 "$url" 2>/dev/null | tr -d '[:space:]')" || continue
        if valid_ipv4 "$ip"; then
            printf '%s' "$ip"
            return 0
        fi
    done
    return 1
}
confirm() {
    local answer default="${2:-n}"
    while true; do
        read -r -p "$1" answer || return 1
        [[ -n "$answer" ]] || answer="$default"
        case "$answer" in
            y|Y|yes|YES) return 0 ;;
            n|N|no|NO) return 1 ;;
            *) warn '请输入 y 或 n。' ;;
        esac
    done
}

# 软件包记录：本脚本每次 apt 安装前后做快照，只记录本次新装的软件包和下载的安装包缓存；
# 卸载（或安装失败回滚）时据此恢复到安装前的软件包状态。
# 记录为纯文本（installed/requested/deb 名称、www_created、www_html_created），不依赖 jq：
# 首次安装时 jq 可能正是被安装的软件包之一，卸载时也可能被移除。
PACKAGE_RECORD_HEADER='vless-reality-packages-v1'
installed_packages() {
    dpkg-query -W -f='${Package}\t${db:Status-Status}\n' 2>/dev/null | awk -F '\t' '$2 == "installed" {print $1}' | LC_ALL=C sort -u
}
cached_debs() { find "$APT_ARCHIVES" -maxdepth 1 -type f -name '*.deb' -printf '%f\n' 2>/dev/null | LC_ALL=C sort -u; }
package_snapshot() {
    local packages
    packages="$(installed_packages)" || return 1
    [[ -e /var/www || -L /var/www ]] || printf 'no_www\n'
    [[ -e /var/www/html || -L /var/www/html ]] || printf 'no_html\n'
    [[ -z "$packages" ]] || awk '{print "pkg " $0}' <<< "$packages"
    cached_debs | sed 's/^/deb /'
}
package_field() { sed -n "s/^$1 //p" <<< "$2" | LC_ALL=C sort -u; }
package_record_clean() {
    # 空记录（本次无需安装任何软件包）是正常情况，不能让 grep 的“无匹配”变成失败。
    { grep -xE '(installed|requested) [a-z0-9][a-z0-9.+-]+|deb [A-Za-z0-9.+~%_-]+[.]deb|www_created|www_html_created' || true; } | LC_ALL=C sort -u
}
package_record_file() { printf '%s/.vless-reality-packages' "$CONFIG_DIR"; }
# 节点目录建立后立即落盘；之后的命令（升级、改地址）新装的工具也追加进去。
package_record_save() {
    local file tmp record=''
    [[ -d "$CONFIG_DIR" && ! -L "$CONFIG_DIR" ]] || return 0
    [[ -f "$MARKER" ]] || (( INSTALL_STARTED )) || return 0
    file="$(package_record_file)"
    if [[ -f "$file" && ! -L "$file" && "$(head -n 1 -- "$file")" == "$PACKAGE_RECORD_HEADER" ]]; then record="$(tail -n +2 -- "$file")"; fi
    tmp="$(mktemp "$CONFIG_DIR/.packages.XXXXXX")" || return 1
    if { printf '%s\n' "$PACKAGE_RECORD_HEADER"; printf '%s\n%s\n' "$record" "$TRACKED_PACKAGES" | package_record_clean; } > "$tmp" \
        && chmod 600 "$tmp" && mv -f -- "$tmp" "$file"; then
        return 0
    fi
    rm -f -- "$tmp"; return 1
}
package_track() {
    local before="$1" after added new requested
    shift
    after="$(package_snapshot)" || return 1
    new="$(LC_ALL=C comm -13 <(package_field pkg "$before") <(package_field pkg "$after"))"
    added="$(
        [[ -z "$new" ]] || awk '{print "installed " $0}' <<< "$new"
        for requested in "$@"; do
            if grep -qxF -- "$requested" <<< "$new"; then printf 'requested %s\n' "$requested"; fi
        done
        LC_ALL=C comm -13 <(package_field deb "$before") <(package_field deb "$after") | sed 's/^/deb /'
        if grep -qx no_www <<< "$before" && ! grep -qx no_www <<< "$after"; then printf 'www_created\n'; fi
        if grep -qx no_html <<< "$before" && ! grep -qx no_html <<< "$after"; then printf 'www_html_created\n'; fi
    )"
    TRACKED_PACKAGES="$(printf '%s\n%s\n' "$TRACKED_PACKAGES" "$added" | package_record_clean)"
    package_record_save
}
# 安装依赖并记录；快照在调用方进程中生成，便于 apt 在子 shell 中运行（如自有域名的 policy-rc.d 保护）。
apt_install_tracked() {
    local snapshot rc=0
    snapshot="$(package_snapshot)" || return 1
    { apt_update_once && apt-get install -y "$@"; } || rc=1
    package_track "$snapshot" "$@" || warn '警告：无法保存软件包安装记录；卸载时将保留这些软件包。' >&2
    return "$rc"
}
history_time() { if (( $1 > 0 )); then date -d "@$1" '+%F  %T'; fi; }
# 2.7.0 及更早版本没有软件包记录：从 apt 历史中找出本脚本执行的依赖安装事务。
# 只认本脚本固定生成的命令行（apt-get install -y + 固定顺序的固定包名）。卸载时限定在安装时间附近；
# 参数 all（cleanup-packages，节点已被旧版本卸载）不限时间。某包最近一次安装若来自其他命令，视为用户自己安装。
packages_from_history() {
    local mode="${1:-window}" node_at=0 self_at=0 file files=() rows name version deb index
    if [[ "$mode" != all ]]; then
        node_at="$(stat -c %W -- "$CONFIG_DIR" 2>/dev/null)" || node_at=0
        [[ "$node_at" =~ ^[1-9][0-9]*$ ]] || node_at=0
        if self_exists; then self_at="$(stat -c %Y -- "$SELF_DIR/.owned" 2>/dev/null)" || self_at=0; fi
        [[ "$self_at" =~ ^[1-9][0-9]*$ ]] || self_at=0
        (( node_at || self_at )) || return 1
    fi
    # 按时间从旧到新：history.log.N.gz … history.log.1.gz、history.log。
    for ((index = 30; index >= 1; index--)); do
        for file in "$APT_HISTORY.$index.gz" "$APT_HISTORY.$index"; do
            if [[ -f "$file" && ! -L "$file" ]]; then files+=("$file"); fi
        done
    done
    if [[ -f "$APT_HISTORY" && ! -L "$APT_HISTORY" ]]; then files+=("$APT_HISTORY"); fi
    (( ${#files[@]} )) || return 1
    rows="$(zcat -f -- "${files[@]}" | awk -v all="$([[ "$mode" == all ]] && printf 1 || printf 0)" \
        -v node_from="$(history_time $((node_at ? node_at - 3600 : 0)))" -v node_to="$(history_time $((node_at ? node_at + 600 : 0)))" \
        -v self_from="$(history_time $((self_at ? self_at - 3600 : 0)))" -v self_to="$(history_time $((self_at ? self_at + 3600 : 0)))" '
        function ordered(command, allowed,   words, names, count, total, i, j) {
            count = split(command, words, " "); total = split(allowed, names, " ")
            if (count < 4 || words[1] != "apt-get" || words[2] != "install" || words[3] != "-y") return 0
            j = 1
            for (i = 4; i <= count; i++) {
                while (j <= total && names[j] != words[i]) j++
                if (j > total) return 0
                j++
            }
            return 1
        }
        function within(from, to) { return all || (from != "" && start >= from && start <= to) }
        /^Start-Date: / { start = substr($0, 13); command = ""; installed = "" }
        /^Commandline: / { command = substr($0, 14) }
        /^Install: / { installed = substr($0, 10) }
        /^End-Date: / {
            if (installed == "") next
            ours = (within(node_from, node_to) && (ordered(command, "curl jq unzip openssl iproute2 procps ca-certificates") || ordered(command, "dnsutils"))) \
                || (within(self_from, self_to) && ordered(command, "dnsutils nginx certbot python3-cryptography python3-certbot-dns-cloudflare"))
            count = split(installed, entries, /\), /)
            for (i = 1; i <= count; i++) {
                name = entries[i]; sub(/[ :].*/, "", name)
                version = entries[i]; sub(/^[^(]*\(/, "", version); sub(/[,)].*/, "", version)
                owner[name] = ours; versions[name] = version
                manual[name] = (entries[i] !~ /, automatic\)?$/)
            }
        }
        END {
            for (name in owner) {
                if (!owner[name]) continue
                print "installed " name " " versions[name]
                if (manual[name]) print "requested " name
                if (name == "nginx") { print "www_created"; print "www_html_created" }
            }
        }')" || return 1
    [[ -n "$rows" ]] || return 1
    {
        while read -r kind name version; do
            if [[ "$kind" != installed ]]; then printf '%s%s\n' "$kind" "${name:+ $name}"; continue; fi
            printf 'installed %s\n' "$name"
            for deb in "$APT_ARCHIVES/${name}_${version//:/%3a}_"*.deb; do
                if [[ -f "$deb" ]]; then printf 'deb %s\n' "${deb##*/}"; fi
            done
        done <<< "$rows"
    } | package_record_clean
}
# 卸载前读取软件包记录：新版本读取节点目录中的记录，旧版本从 apt 历史恢复。
load_package_record() {
    local file
    file="$(package_record_file)"
    if [[ -f "$file" && ! -L "$file" && "$(head -n 1 -- "$file")" == "$PACKAGE_RECORD_HEADER" ]]; then
        tail -n +2 -- "$file" | package_record_clean
    else
        packages_from_history 2>/dev/null || true
    fi
}
# 节点已被 2.7.0 及更早版本卸载时，单独清理当时安装、至今仍在的软件包。
cleanup_packages() {
    need_root
    [[ $# == 0 ]] || fail "用法：$(cmd_name) cleanup-packages"
    [[ ! -e "$MARKER" && ! -L "$MARKER" ]] || fail "节点仍已安装：请使用 $(cmd_name) uninstall，卸载时会一并清理本脚本安装的软件包。"
    [[ ! -e "$SELF_DIR" && ! -L "$SELF_DIR" ]] || fail "仍有自有域名资源：请先运行 $(cmd_name) uninstall 清理。"
    need_command apt-get
    need_command dpkg-query
    local record current
    record="$(packages_from_history all 2>/dev/null)" || record=''
    current="$(LC_ALL=C comm -12 <(package_field installed "$record") <(installed_packages))"
    if [[ -z "$current" ]]; then
        ok '未发现本脚本安装且仍在系统中的软件包。'
        return 0
    fi
    say '根据 apt 历史，以下软件包由本脚本安装，目前仍在系统中：'
    say "  $(tr '\n' ' ' <<< "$current")"
    # 先模拟：全部都要保留时直接说明，不再询问。
    local plan
    plan="$(remove_recorded_packages "$record" plan 2>/dev/null)" || plan=''
    if [[ -z "$plan" ]]; then
        warn '这些软件包都仍被其他软件依赖、站点或证书使用，或配置已被修改，没有可以安全卸载的软件包，未做任何修改。'
        say '可用 apt-cache rdepends --installed <包名> 查看依赖它的软件。'
        return 0
    fi
    say "模拟通过，将卸载：$(tr '\n' ' ' <<< "$plan")及之后不再被需要的本脚本依赖；被其他软件依赖、Nginx 仍有其他站点、存在其他证书或配置被修改的软件包会保留。"
    warn '若其中有你之后自己也在使用的软件，请选择 N。'
    confirm '确定卸载这些软件包？[y/N]：' || { say '已取消，未做任何修改。'; return 0; }
    remove_recorded_packages "$record"
}
package_removal_notice() {
    local requested count
    requested="$(package_field requested "$1" | tr '\n' ' ')"
    count="$(package_field installed "$1" | grep -c . || true)"
    (( count > 0 )) || return 0
    say "将同时卸载本脚本安装的软件包：${requested:-（依赖包）}（共 $count 个，含自动安装的依赖；仍被其他软件使用的会保留）"
}
package_removals() {
    LC_ALL=C apt-get -s "$@" 2>/dev/null | awk '$1 == "Purg" || $1 == "Remv" {sub(/:.*/, "", $2); print $2}' | LC_ALL=C sort -u
}
package_conffiles_changed() {
    local path sum _flag
    while read -r path sum _flag; do
        [[ "$path" == /* && "$sum" =~ ^[0-9a-f]{32}$ && -f "$path" ]] || continue
        [[ "$(md5sum < "$path")" == "$sum  -" ]] || return 0
    done < <(dpkg-query -W -f='${Conffiles}\n' "$1" 2>/dev/null)
    return 1
}
# Nginx 仍有其他站点时视为在用；仅剩软件包自带的默认站点不算。
nginx_in_use() {
    local entry
    for entry in /etc/nginx/conf.d/*.conf /etc/nginx/sites-enabled/*; do
        [[ -e "$entry" || -L "$entry" ]] || continue
        [[ "$entry" == /etc/nginx/sites-enabled/default && "$(readlink -- "$entry")" == */sites-available/default ]] || return 0
    done
    return 1
}
# 第二个参数为 plan 时只模拟：输出第一批可安全卸载的软件包后返回，不做任何修改。
# 第一批为空时尚未卸载任何包，依赖批次按当前状态计算，因此“是否有可卸载的包”的判断是准确的。
remove_recorded_packages() (
    local record ours current debs=() requested=() stock_index=false nginx_busy=false certs_busy=false
    local accepted=() removed=() candidates=() package phase log mode="${2:-apply}"
    record="$(printf '%s\n' "$1" | package_record_clean)" || record=''
    ours="$(package_field installed "$record")"
    [[ -n "$ours" ]] || return 0
    command -v apt-get >/dev/null 2>&1 && command -v dpkg-query >/dev/null 2>&1 || return 0
    mapfile -t requested < <(package_field requested "$record")
    mapfile -t debs < <(package_field deb "$record")
    current="$(LC_ALL=C comm -12 <(printf '%s\n' "$ours") <(installed_packages))" || current=''
    if nginx_in_use; then nginx_busy=true; fi
    if [[ -n "$(find /etc/letsencrypt/renewal /etc/letsencrypt/live /etc/letsencrypt/accounts -mindepth 1 -print -quit 2>/dev/null)" ]]; then
        certs_busy=true
    fi
    if cmp -s /var/www/html/index.nginx-debian.html /usr/share/nginx/html/index.html 2>/dev/null; then stock_index=true; fi
    eligible() {
        [[ ! "$1" =~ ^(apt|dpkg|systemd|libc6)$ ]] || return 1
        [[ "$(dpkg-query -W -f='${Essential}' "$1" 2>/dev/null)" != yes ]] || return 1
        if [[ "$nginx_busy" == true && "$1" =~ ^(nginx|nginx-.+|libnginx-mod-.+)$ ]]; then return 1; fi
        if [[ "$certs_busy" == true && "$1" =~ ^(certbot|python3-certbot.*)$ ]]; then return 1; fi
        ! package_conffiles_changed "$1"
    }
    # 模拟卸载：会连带删除记录之外或在用的软件包时，保留该包。
    safe() {
        local removals removal
        removals="$(package_removals purge "$@")" || return 1
        [[ -n "$removals" ]] || return 1
        while IFS= read -r removal; do
            grep -qxF -- "$removal" <<< "$ours" && eligible "$removal" || return 1
        done <<< "$removals"
    }
    for phase in requested dependencies; do
        accepted=()
        if [[ "$phase" == requested ]]; then
            mapfile -t candidates < <(printf '%s\n' "${requested[@]}" | LC_ALL=C sort -u | LC_ALL=C comm -12 - <(printf '%s\n' "$current"))
        else
            mapfile -t candidates < <(LC_ALL=C comm -12 <(package_removals autoremove --purge) <(printf '%s\n' "$ours"))
        fi
        [[ -n "${candidates[*]}" ]] || continue
        if safe "${candidates[@]}"; then
            accepted=("${candidates[@]}")
        else
            for package in "${candidates[@]}"; do
                if eligible "$package" && safe "$package"; then accepted+=("$package"); fi
            done
            if (( ${#accepted[@]} )) && ! safe "${accepted[@]}"; then accepted=(); fi
        fi
        (( ${#accepted[@]} )) || continue
        if [[ "$mode" == plan ]]; then printf '%s\n' "${accepted[@]}"; return 0; fi
        say "正在卸载本脚本安装的软件包：${accepted[*]}"
        log="$(mktemp /tmp/vless-reality-apt.XXXXXX)" || return 0
        if ! DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 purge -y "${accepted[@]}" > "$log" 2>&1; then
            tail -n 5 "$log" >&2; rm -f -- "$log"
            warn "软件包卸载失败，已保留；可稍后手动执行：apt-get purge ${accepted[*]}" >&2
            return 0
        fi
        rm -f -- "$log"
        removed+=("${accepted[@]}")
    done
    [[ "$mode" != plan ]] || return 0
    # 安装时下载的 .deb 缓存：仅删除对应软件包已卸载的那些。
    for package in "${debs[@]}"; do
        [[ -n "$package" ]] || continue
        printf '%s\n' "${removed[@]}" | grep -qxF -- "${package%%_*}" || continue
        if [[ -f "${APT_ARCHIVES:?}/${package:?}" && ! -L "${APT_ARCHIVES:?}/${package:?}" ]]; then rm -f -- "${APT_ARCHIVES:?}/${package:?}"; fi
    done
    # Nginx 包生成的默认网页和目录：网页未被改动、目录为安装时新建且已为空时才删除。
    if ! dpkg-query -W -f='${db:Status-Status}' nginx-common 2>/dev/null | grep -qx installed; then
        if grep -qx www_html_created <<< "$record"; then
            if [[ "$stock_index" == true && -f /var/www/html/index.nginx-debian.html && ! -L /var/www/html/index.nginx-debian.html ]]; then
                rm -f -- /var/www/html/index.nginx-debian.html
            fi
            rmdir -- /var/www/html 2>/dev/null || true
        fi
    fi
    if grep -qx www_created <<< "$record"; then rmdir -- /var/www 2>/dev/null || true; fi
    # 按卸载后的实际状态报告：记录中仍安装的包（包括未成为候选、被其他软件依赖的依赖包）逐个列出。
    local remaining
    remaining="$(LC_ALL=C comm -12 <(printf '%s\n' "$ours") <(installed_packages) | tr '\n' ' ')" || remaining=''
    remaining="${remaining% }"
    if [[ -z "$remaining" ]]; then
        if (( ${#removed[@]} )); then ok "已卸载本脚本安装的 ${#removed[@]} 个软件包，软件包状态已恢复到安装前。"; fi
    else
        if (( ${#removed[@]} )); then ok "已卸载本脚本安装的 ${#removed[@]} 个软件包。"; fi
        warn "以下本脚本安装的软件包仍被其他软件依赖、站点或证书使用，或配置已被修改，已保留：$remaining" >&2
        say "可用 apt-cache rdepends --installed <包名> 查看依赖它的软件。" >&2
    fi
    return 0
)
apt_update_once() {
    # 仅复用当前执行链 5 分钟内成功刷新的索引；长时间等待用户输入后重新刷新。
    if (( VLESS_APT_INDEX_READY == 0 || SECONDS < VLESS_APT_INDEX_AT || SECONDS - VLESS_APT_INDEX_AT >= 300 )); then
        VLESS_APT_INDEX_READY=0
        apt-get update || return 1
        VLESS_APT_INDEX_AT="$SECONDS"
        VLESS_APT_INDEX_READY=1
    fi
    return 0
}
ensure_dependencies() {
    need_command apt-get
    local command_name packages=()
    command -v curl >/dev/null 2>&1 || packages+=(curl)
    command -v jq >/dev/null 2>&1 || packages+=(jq)
    command -v unzip >/dev/null 2>&1 || packages+=(unzip)
    command -v openssl >/dev/null 2>&1 || packages+=(openssl)
    command -v ss >/dev/null 2>&1 || packages+=(iproute2)
    command -v sysctl >/dev/null 2>&1 || packages+=(procps)
    if ! dpkg-query -W -f='${Status}' ca-certificates 2>/dev/null | grep -q 'install ok installed'; then
        packages+=(ca-certificates)
    fi
    if (( ${#packages[@]} )); then
        say "安装缺失的基础工具：${packages[*]}"
        apt_install_tracked "${packages[@]}" || fail '安装基础工具失败。'
    fi
    for command_name in curl jq unzip openssl ss awk sed sort tr date systemctl sysctl sha256sum getent install timeout dpkg; do
        need_command "$command_name"
    done
}

config_tfo_enabled() {
    [[ "$(jq -r '[.inbounds[] | select(.protocol == "vless") | .streamSettings.sockopt.tcpFastOpen][0] // false' "$CONFIG" 2>/dev/null)" == true ]]
}
kernel_tfo_value() {
    local value
    value="$(sysctl -n net.ipv4.tcp_fastopen 2>/dev/null || cat /proc/sys/net/ipv4/tcp_fastopen 2>/dev/null)" || return 1
    [[ "$value" =~ ^[0-9]+$ ]] || return 1
    printf '%s' "$value"
}
kernel_tfo_server() {
    local value
    value="$(kernel_tfo_value)" || return 1
    (( (value & 2) != 0 ))
}
tfo_sysctl_is_ours() {
    [[ -f "$TFO_SYSCTL" && ! -L "$TFO_SYSCTL" ]] \
        && [[ "$(sed -n '1p' "$TFO_SYSCTL")" == "$TFO_TAG" ]]
}
tfo_sysctl_field() {
    local value
    value="$(sed -n "s/^# ${1}=\\([0-9]*\\)$/\\1/p" "$TFO_SYSCTL")" || return 1
    [[ "$value" =~ ^[0-9]+$ ]] || return 1
    printf '%s' "$value"
}
enable_kernel_tfo() {
    local current original applied tmp
    current="$(kernel_tfo_value)" || return 1
    if tfo_sysctl_is_ours; then
        original="$(tfo_sysctl_field original)" || return 1
    elif [[ -e "$TFO_SYSCTL" || -L "$TFO_SYSCTL" ]]; then
        if (( (current & 2) != 0 )); then
            warn '内核 TFO 已由其他设置开启；沿用当前内核设置，不修改已有 sysctl 文件。' >&2
            return 0
        fi
        warn "$TFO_SYSCTL 已存在且不属于本脚本，未修改。" >&2
        return 1
    else
        original="$current"
    fi
    applied=$((current | 2))
    tmp="$(mktemp "${TFO_SYSCTL}.XXXXXX")" || return 1
    if ! printf '%s\n# original=%s\n# applied=%s\nnet.ipv4.tcp_fastopen = %s\n' \
        "$TFO_TAG" "$original" "$applied" "$applied" > "$tmp" \
        || ! chmod 644 "$tmp" || ! mv -f -- "$tmp" "$TFO_SYSCTL"; then
        rm -f -- "$tmp"
        return 1
    fi
    sysctl -q -w "net.ipv4.tcp_fastopen=$applied" >/dev/null || return 1
    kernel_tfo_server
}
disable_kernel_tfo() {
    local original applied current
    tfo_sysctl_is_ours || return 0
    original="$(tfo_sysctl_field original)" || return 1
    applied="$(tfo_sysctl_field applied)" || return 1
    current="$(kernel_tfo_value)" || return 1
    if (( current == applied && current != original )); then
        sysctl -q -w "net.ipv4.tcp_fastopen=$original" >/dev/null || return 1
    elif (( current != applied )); then
        warn '内核 TFO 值已被其他程序修改；保留当前值，只移除本脚本的持久化设置。' >&2
    fi
    rm -f -- "$TFO_SYSCTL"
}

normalize_xray_version() {
    [[ "$1" =~ ^v?([0-9]+[.][0-9]+[.][0-9]+)$ ]] || return 1
    printf 'v%s' "${BASH_REMATCH[1]}"
}
arch_asset() {
    case "$(dpkg --print-architecture 2>/dev/null)" in
        amd64) printf 'Xray-linux-64.zip' ;;
        arm64) printf 'Xray-linux-arm64-v8a.zip' ;;
        *) fail "不支持的架构：$(dpkg --print-architecture 2>/dev/null || uname -m)" ;;
    esac
}

fetch_release_metadata() {
    local selector="$1" asset="$2" api_url release_file tag asset_json url digest
    [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]] || fail '临时目录未准备好。'
    if [[ "$selector" == latest ]]; then
        api_url="$XRAY_API/latest"
    elif [[ "$selector" =~ ^v[0-9]+[.][0-9]+[.][0-9]+$ ]]; then
        api_url="$XRAY_API/tags/$selector"
    else
        fail "无效的 Xray 版本：$selector"
    fi
    release_file="$TEMP_DIR/release.json"
    curl -fLsS --retry 3 --connect-timeout 10 --max-time 30 \
        -H 'Accept: application/vnd.github+json' -o "$release_file" "$api_url" \
        || fail '无法查询 XTLS/Xray-core 官方 GitHub 发布信息。'
    tag="$(jq -er '.tag_name | select(type == "string")' "$release_file")" \
        || fail '官方发布信息缺少版本号。'
    [[ "$tag" =~ ^v[0-9]+[.][0-9]+[.][0-9]+$ ]] || fail "官方版本号格式异常：$tag"
    [[ "$(jq -r '[.draft, .prerelease] | join(",")' "$release_file")" == 'false,false' ]] \
        || fail '查询到的不是正式稳定版。'
    asset_json="$(jq -c --arg name "$asset" \
        '[(.assets // [])[] | select(.name == $name)] | if length == 1 then .[0] else null end' "$release_file")"
    [[ "$asset_json" != null ]] || fail "官方稳定版 $tag 没有找到 ${asset}。"
    url="$(jq -er '.browser_download_url | select(type == "string")' <<< "$asset_json")" \
        || fail '官方安装包缺少下载地址。'
    digest="$(jq -er '.digest | select(type == "string")' <<< "$asset_json")" \
        || fail '官方安装包缺少 SHA-256。'
    [[ "$url" == "https://github.com/XTLS/Xray-core/releases/download/$tag/$asset" ]] \
        || fail '官方安装包下载地址格式异常。'
    [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || fail '官方安装包 SHA-256 格式异常。'
    RELEASE_VERSION="${tag#v}"
    RELEASE_URL="$url"
    RELEASE_SHA256="${digest#sha256:}"
}

download_verified_release() {
    local target="$1"
    curl -fL --retry 3 --connect-timeout 10 --max-time 180 -o "$target" "$RELEASE_URL" \
        || fail '下载 Xray 官方安装包失败。'
    printf '%s  %s\n' "$RELEASE_SHA256" "$target" | sha256sum --check --status \
        || fail '安装包 SHA-256 与 GitHub 官方发布信息不一致，已停止。'
}

installed_version() {
    if [[ -x "$XRAY_BIN" ]]; then
        "$XRAY_BIN" version 2>/dev/null | awk 'NR == 1 {print $2}'
    fi
}

target_tls_ok() {
    local host="$1" timeout_seconds="${2:-10}" output
    output="$(timeout "$timeout_seconds" openssl s_client -connect "${host}:443" -servername "$host" \
        -tls1_3 -verify_hostname "$host" -verify_return_error -CApath /etc/ssl/certs \
        </dev/null 2>&1 || true)"
    [[ "$output" == *'Verify return code: 0 (ok)'* && "$output" == *'TLSv1.3'* ]]
}
probe_target_latency() {
    local host="$1" start end
    start="$(date +%s%3N)" || return 1
    target_tls_ok "$host" 5 || return 1
    end="$(date +%s%3N)" || return 1
    [[ "$start" =~ ^[0-9]+$ && "$end" =~ ^[0-9]+$ && "$end" -ge "$start" ]] || return 1
    printf '%s' "$((end - start))"
}
# 补满 16 个探测名额，完成一个即可补下一个；不再让每批快任务等待同批最慢任务。
sni_wait_any_supported() {
    (( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 1) ))
}
sni_wait_slot() {
    local -n pool="$1"
    local active pid remaining=()
    if (( ${#pool[@]} < 16 )); then return 0; fi
    # 旧 Bash 沿用批次等待，避免旧版 wait -n 不支持限定 PID 列表时误等其他子进程。
    if ! sni_wait_any_supported; then
        for pid in "${pool[@]}"; do wait "$pid" || true; done
        pool=()
        return 0
    fi
    while (( ${#pool[@]} >= 16 )); do
        wait -n "${pool[@]}" 2>/dev/null || true
        active=" $(jobs -pr) "
        active="${active//$'\n'/ }"
        remaining=()
        for pid in "${pool[@]}"; do
            if [[ "$active" == *" $pid "* ]]; then remaining+=("$pid");
            else wait "$pid" 2>/dev/null || true; fi
        done
        pool=("${remaining[@]}")
    done
}
sni_probe_round() {
    local dir="$1" prefix="$2" label="$3" index pid submitted=0 completed reported=0
    shift 3
    local total=$# pids=()
    for index in "$@"; do
        sni_wait_slot pids
        completed=$((submitted - ${#pids[@]}))
        while (( reported + 16 <= completed )); do
            (( reported += 16 ))
            say "  已${label} $reported/$total 个域名"
        done
        ( exec 7>&- 8>&- 9>&-; probe_target_latency "${SNI_CANDIDATES[index]}" > "$dir/$prefix.$index" ) &
        pids+=("$!")
        (( submitted += 1 ))
    done
    for pid in "${pids[@]}"; do wait "$pid" || true; done
    if (( reported < total )); then say "  已${label} $total/$total 个域名"; fi
    return 0
}
select_fastest_sni() {
    local first second score index line probe_dir
    local -a all_indices=() valid_indices=() ranked=() finalists=()
    say "正在从 VPS 并发初筛 ${#SNI_CANDIDATES[@]} 个域名（TLS 1.3 与证书校验）…"
    probe_dir="$(mktemp -d /tmp/vless-reality-sni.XXXXXX)" || return 1
    if ! printf '%s\n' vless-reality-setup > "$probe_dir/.vless-reality-owned"; then
        rm -rf -- "$probe_dir"
        return 1
    fi
    for ((index = 0; index < ${#SNI_CANDIDATES[@]}; index++)); do
        all_indices+=("$index")
    done
    sni_probe_round "$probe_dir" result 初筛 "${all_indices[@]}"
    for ((index = 0; index < ${#SNI_CANDIDATES[@]}; index++)); do
        [[ -f "$probe_dir/result.$index" ]] || continue
        first="$(< "$probe_dir/result.$index")"
        [[ "$first" =~ ^[0-9]+$ ]] || continue
        valid_indices+=("$index")
    done
    if (( ${#valid_indices[@]} == 0 )); then
        rm -rf -- "$probe_dir"
        return 1
    fi
    say "初筛通过 ${#valid_indices[@]} 个域名；正在并发复测全部可用候选…"
    sni_probe_round "$probe_dir" result2 复测 "${valid_indices[@]}"
    for index in "${valid_indices[@]}"; do
        [[ -f "$probe_dir/result2.$index" ]] || continue
        second="$(< "$probe_dir/result2.$index")"
        [[ "$second" =~ ^[0-9]+$ ]] || continue
        first="$(< "$probe_dir/result.$index")"
        score=$(((first + second) / 2))
        ranked+=("$score ${SNI_CANDIDATES[index]}")
    done
    rm -rf -- "$probe_dir"
    (( ${#ranked[@]} > 0 )) || return 1
    mapfile -t finalists < <(printf '%s\n' "${ranked[@]}" | sort -n | sed -n '1,5p')
    say '平均握手耗时最低的候选：'
    for line in "${finalists[@]}"; do
        say "  ${line#* }：约 ${line%% *} ms"
    done
    SNI="${finalists[0]#* }"
    ok "实测延迟最低的域名：$SNI（约 ${finalists[0]%% *} ms）"
}

show_fastest_sni() (
    local command_name
    for command_name in openssl timeout date sort sed mktemp; do
        need_command "$command_name"
    done
    select_fastest_sni || fail '候选域名均不可用，请检查 VPS 网络或手动指定伪装域名。'
    say '此操作只显示测速结果，不修改节点配置。'
)

generate_reality_keys() {
    local output private public
    output="$($XRAY_BIN x25519)" || return 1
    private="$(awk -F': *' '/^(PrivateKey|Private key):/ {print $2; exit}' <<< "$output")"
    public="$(awk -F': *' '/^(Password \(PublicKey\)|PublicKey|Public key):/ {print $2; exit}' <<< "$output")"
    [[ "$private" =~ ^[A-Za-z0-9_-]{43}$ && "$public" =~ ^[A-Za-z0-9_-]{43}$ ]] || return 1
    printf '%s\n%s\n' "$private" "$public"
}
valid_vlessenc_mode() {
    case "$1" in native|xorpub|random) return 0 ;; *) return 1 ;; esac
}
# 服务端：模式.票据时间（如 600s、300-600s）[.填充段（如 100-111-1111）…].密钥段…；
# 客户端：模式.0rtt 或 1rtt[.填充段…].密钥段…。面板等工具会写入填充段，Xray 同样接受。
vlessenc_pair_mode() {
    local mode
    for mode in native xorpub random; do
        if [[ "$1" =~ ^mlkem768x25519plus[.]${mode}[.][0-9]+(-[0-9]+)?s([.][A-Za-z0-9_-]+)+$ \
            && "$2" =~ ^mlkem768x25519plus[.]${mode}[.][01]rtt([.][A-Za-z0-9_-]+)+$ ]]; then
            printf '%s\n' "$mode"
            return 0
        fi
    done
    return 1
}
show_vlessenc_modes() {
    say '  native：原始格式（默认）；适合当前 REALITY 节点。'
    say '  xorpub：在原始格式上隐藏公钥部分。'
    say '  random：隐藏记录头，流量外观看起来更像随机数据。'
    say '  三种模式的客户端与服务端必须一致；切换后需重新导入链接。'
}
generate_vless_encryption_pair() {
    local mode="${1:-native}" output server client
    valid_vlessenc_mode "$mode" || return 1
    output="$($XRAY_BIN vlessenc)" || return 1
    server="$(awk -F '"' '/"decryption":/ {print $4; exit}' <<< "$output")"
    client="$(awk -F '"' '/"encryption":/ {print $4; exit}' <<< "$output")"
    [[ "$server" =~ ^mlkem768x25519plus[.]native[.]600s[.][A-Za-z0-9_-]+$ \
        && "$client" =~ ^mlkem768x25519plus[.]native[.]0rtt[.][A-Za-z0-9_-]+$ ]] || return 1
    # xray vlessenc 默认生成 native；三种模式共用密钥格式，必须同时修改配对的两端。
    server="${server/.native./.$mode.}"
    client="${client/.native./.$mode.}"
    printf '%s\n%s\n' "$server" "$client"
}

write_marker() {
    local tmp destination="${1:-$MARKER}" fields
    fields=("$PORT" "$SNI" "$NODE_NAME" "$SERVER_IP" "$PUBLIC_KEY" "$SHORT_ID" "$CLIENT_ENCRYPTION" "$NODE_MODE" "$ADDR_MODE" "$ADDR_DOMAIN")
    # 第 11 行保存 XHTTP Path，旧节点没有该行仍可管理。
    if [[ -n "$XHTTP_PATH" ]]; then fields+=("$XHTTP_PATH"); fi
    tmp="$(mktemp "$CONFIG_DIR/.marker.XXXXXX")" || return 1
    if printf '%s\n' "${fields[@]}" > "$tmp" \
        && chown root:xray "$tmp" && chmod 640 "$tmp" && mv -fT -- "$tmp" "$destination"; then
        return 0
    fi
    rm -f -- "$tmp"
    return 1
}

load_metadata() {
    [[ -f "$MARKER" && -f "$CONFIG" ]] || fail '未发现本脚本安装的节点。'
    local lines=()
    mapfile -t lines < "$MARKER"
    PORT="${lines[0]:-}"
    SNI="${lines[1]:-}"
    NODE_NAME="${lines[2]:-}"
    SERVER_IP="${lines[3]:-}"
    PUBLIC_KEY="${lines[4]:-}"
    SHORT_ID="${lines[5]:-}"
    CLIENT_ENCRYPTION="${lines[6]:-none}"
    NODE_MODE="${lines[7]:-external}"
    ADDR_MODE="${lines[8]:-auto}"
    ADDR_DOMAIN="${lines[9]:-}"
    XHTTP_PATH="${lines[10]:-}"
    [[ -z "$XHTTP_PATH" || "$XHTTP_PATH" =~ ^/[0-9a-f]{24}$ ]] || fail '保存的 XHTTP Path 无效。'
    case "$NODE_MODE" in external|self) ;; *) fail '安装模式记录无效。' ;; esac
    [[ "$NODE_MODE" != self || "$PORT" == 443 ]] || fail '自有域名安装记录的端口必须为 443。'
    valid_port "$PORT" || fail '安装记录中的端口无效。'
    valid_host "$SNI" || fail '安装记录中的 SNI 无效。'
    valid_ipv4 "$SERVER_IP" || fail '安装记录中的 IPv4 地址无效。'
    case "$ADDR_MODE" in auto|ip|domain) ;; *) fail '安装记录中的客户端地址模式无效。' ;; esac
    [[ -z "$ADDR_DOMAIN" ]] || valid_host "$ADDR_DOMAIN" || fail '安装记录中的连接域名无效。'
    [[ "$NODE_MODE" != self || -z "$ADDR_DOMAIN" ]] || fail '自有域名模式的连接域名应沿用当前 SNI，请使用 sni 同步管理域名。'
    [[ "$NODE_MODE" != external || "$ADDR_MODE" != domain || -n "$ADDR_DOMAIN" ]] || fail '普通模式缺少自有连接域名。'
    [[ -n "$NODE_NAME" && -n "$SERVER_IP" && -n "$PUBLIC_KEY" && -n "$SHORT_ID" ]] \
        || fail '安装记录不完整。'
    [[ "$CLIENT_ENCRYPTION" == none || "$CLIENT_ENCRYPTION" =~ ^mlkem768x25519plus[.](native|xorpub|random)[.][01]rtt([.][A-Za-z0-9_-]+)+$ ]] \
        || fail '安装记录中的 VLESS Encryption 参数无效。'
}

client_address_mode() {
    if [[ "$ADDR_MODE" != auto ]]; then printf '%s' "$ADDR_MODE";
    elif [[ "$NODE_MODE" == self ]]; then printf domain;
    else printf ip; fi
}
client_address() {
    if [[ "$(client_address_mode)" == ip ]]; then printf '%s' "$SERVER_IP";
    elif [[ "$NODE_MODE" == self ]]; then printf '%s' "$SNI";
    else printf '%s' "$ADDR_DOMAIN"; fi
}
client_address_status() {
    local kind='IP'
    [[ "$(client_address_mode)" != domain ]] || kind='域名'
    say "客户端连接地址：$kind $(client_address):$PORT"
}

TRANSPORT_JQ='
    def xhttp_settings:
        .path as $path | ($path|type=="string" and length==25 and test("^/[0-9a-f]{24}$"))
        and .=={path:$path,mode:"auto"};
    def managed_transport:
        .streamSettings as $stream |
        $stream.security=="reality" and (.settings.clients|length)>0 and
        (if $stream.network=="tcp" then
            ($stream|has("xhttpSettings") or has("splithttpSettings")|not) and
            all(.settings.clients[]; .flow=="xtls-rprx-vision")
         elif $stream.network=="xhttp" then
            ($stream.xhttpSettings|xhttp_settings) and ($stream|has("splithttpSettings")|not) and
            all(.settings.clients[]; (.flow // "")=="")
         else false end);
'

config_transport() {
    jq -er '[.inbounds[] | select(.protocol=="vless") | (.streamSettings.network // "tcp")][0] |
        select(.=="tcp" or .=="xhttp")' "$CONFIG"
}

config_xhttp_path() {
    jq -er "$TRANSPORT_JQ"' [.inbounds[] | select(.protocol=="vless") | .streamSettings.xhttpSettings][0] |
        select(xhttp_settings) | .path' "$CONFIG"
}

config_decryption() {
    jq -r '[.inbounds[] | select(.protocol == "vless") | .settings.decryption][0] // "none"' "$CONFIG"
}

config_uuid() {
    jq -er '[.inbounds[] | select(.protocol=="vless") |
        (if .streamSettings.network=="xhttp" then "" else "xtls-rprx-vision" end) as $flow |
        .settings.clients[] | select((.flow // "")==$flow) | .id][0]' "$CONFIG"
}

# 不把 UUID、REALITY 私钥或 VLESS 解密密钥放进外部进程的命令行。
# 临时文件与配置位于同一受保护目录；被 SIGKILL 中断时由卸载清理。
private_values_file() (
    local file
    file="$(mktemp "$CONFIG_DIR/.private.XXXXXX")" || return 1
    if ! printf '%s\n' "$@" > "$file"; then rm -f -- "$file"; return 1; fi
    printf '%s' "$file"
)
edit_config_private() (
    local filter="$1" file
    shift
    file="$(private_values_file "$@")" || return 1
    trap 'rm -f -- "$file"' EXIT
    edit_config --rawfile credentials "$file" "$filter"
)

edit_config() {
    local tmp
    tmp="$(mktemp "$CONFIG_DIR/.config.json.XXXXXX")" || return 1
    if jq "$@" "$CONFIG" > "$tmp" \
        && { [[ "$NODE_MODE" != self ]] || self_config_policy "$tmp" "$SNI"; } && chown root:xray "$tmp" && chmod 640 "$tmp" \
        && mv -f -- "$tmp" "$CONFIG"; then
        return 0
    fi
    rm -f -- "$tmp"
    return 1
}

config_ok() {
    local file="${1:-$CONFIG}"
    if [[ "$NODE_MODE" == self ]]; then
        self_config_policy "$file" "$SNI" || return 1
    fi
    "$XRAY_BIN" run -test -config "$file" >/dev/null 2>&1
}
service_ok() {
    systemctl is-active --quiet xray && [[ -n "$(ss -H -ltn "sport = :$PORT" 2>/dev/null)" ]]
}
wait_service() {
    local attempt
    for ((attempt = 1; attempt <= ${1:-10}; attempt++)); do
        service_ok && return 0
        sleep 1
    done
    return 1
}

# 最近一次确认可用的本节点配置（root 600）：其他程序把配置改坏时，restore-config 用它恢复，UUID 与密钥不变。
good_config_file() { printf '%s/.vless-reality-good.json' "$CONFIG_DIR"; }
# 本脚本写入的配置结构：固定日志级别、本节点唯一的 VLESS 入站（去掉其他程序加的标签）和本脚本的两个出站。
# 面板等程序追加的统计、路由、出站和标签都不属于这一结构。
config_normalize() {
    jq -e '[.inbounds[]? | select(.protocol == "vless")] as $vless | select(($vless | length) == 1)
        | {log: {loglevel: "warning"}, inbounds: [$vless[0] | del(.tag)],
           outbounds: [{protocol: "freedom", tag: "direct"}, {protocol: "blackhole", tag: "blocked"}]}' "$1"
}
# 返回 0 表示配置含有不是本脚本写入的内容。
config_has_foreign() {
    local normalized
    normalized="$(config_normalize "$1" 2>/dev/null)" || return 0
    [[ "$(jq -S . <<< "$normalized")" != "$(jq -S . "$1" 2>/dev/null)" ]]
}
# 每行输出一条与安装记录（及已保存的可用配置）不一致的关键项；无输出表示一致。
# 第二个参数为 nogood 时不与已保存的可用配置比较（本脚本自己修改 UUID/密钥后保存时使用）。
config_integrity_problems() {
    local file="$1" count port good
    count="$(jq '[.inbounds[]? | select(.protocol == "vless")] | length' "$file" 2>/dev/null)" || { printf '配置不是有效的 JSON\n'; return 0; }
    if [[ "$count" == 0 ]]; then printf '缺少本节点的 VLESS 入站（可能被其他程序删除）\n'; return 0; fi
    [[ "$count" == 1 ]] || printf '存在 %s 个 VLESS 入站，本脚本只创建 1 个\n' "$count"
    port="$(jq -r '[.inbounds[] | select(.protocol == "vless")][0].port' "$file")"
    [[ "$port" == "$PORT" ]] || printf '入站端口 %s 与安装记录的 %s 不一致\n' "$port" "$PORT"
    jq -e --arg sid "$SHORT_ID" '[.inbounds[] | select(.protocol == "vless")][0].streamSettings.realitySettings.shortIds // [] | index($sid) != null' "$file" >/dev/null 2>&1 \
        || printf 'REALITY Short ID 与安装记录不一致\n'
    [[ "${2:-}" != nogood ]] || return 0
    good="$(good_config_file)"
    if [[ "$file" != "$good" && -f "$good" && ! -L "$good" ]]; then
        jq -e -n --slurpfile a "$file" --slurpfile b "$good" '
            def node: [.inbounds[] | select(.protocol == "vless")][0]
                | {key: .streamSettings.realitySettings.privateKey, ids: ([.settings.clients[]?.id] | sort)};
            ($a[0] | node) == ($b[0] | node)' >/dev/null 2>&1 \
            || printf 'UUID 或 REALITY 私钥与最近保存的可用配置不一致\n'
    fi
}
config_mode_problem() {
    local mode
    mode="$(stat -c '%U:%G %a' -- "$CONFIG" 2>/dev/null)" || return 0
    [[ "$mode" == 'root:xray 640' ]] || printf '配置文件权限为 %s（应为 root:xray 640），含密钥的配置可能被其他用户读取\n' "$mode"
}
# 关键项与安装记录一致、且规范化后的配置通过 Xray 检查时，更新已保存的可用配置。
save_good_config() {
    local good tmp
    [[ -f "$CONFIG" && -d "$CONFIG_DIR" && ! -L "$CONFIG_DIR" ]] || return 0
    [[ -z "$(config_integrity_problems "$CONFIG" nogood)" ]] || return 1
    good="$(good_config_file)"
    tmp="$(mktemp "$CONFIG_DIR/.good.XXXXXX")" || return 1
    if config_normalize "$CONFIG" > "$tmp" 2>/dev/null && chmod 600 "$tmp"; then
        if [[ -f "$good" && ! -L "$good" ]] && cmp -s -- "$tmp" "$good"; then rm -f -- "$tmp"; return 0; fi
        if config_ok "$tmp" && mv -f -- "$tmp" "$good"; then return 0; fi
    fi
    rm -f -- "$tmp"
    return 1
}
# 本脚本创建的用户（标记 email=default，或已保存链接中的 UUID）是否已不在配置中，例如被面板定时清理。
script_user_missing() {
    local uuid=''
    [[ -f "$CONFIG" ]] || return 1
    jq -e '[.inbounds[]? | select(.protocol == "vless") | .settings.clients[]? | select(.email == "default")] | length > 0' \
        "$CONFIG" >/dev/null 2>&1 && return 1
    if [[ -f "$LINK_FILE" && ! -L "$LINK_FILE" ]]; then
        uuid="$(sed -n 's|^vless://\([0-9a-fA-F-]\{36\}\)@.*|\1|p' "$LINK_FILE" | sed -n 1p)"
    fi
    if [[ -n "$uuid" ]] && jq -e --arg id "$uuid" '[.inbounds[]? | select(.protocol == "vless") | .settings.clients[]? | select(.id == $id)] | length > 0' \
        "$CONFIG" >/dev/null 2>&1; then
        return 1
    fi
    return 0
}
# 面板等管理程序正在运行、但尚未 handoff：提前说明面板会接管用户，本脚本的链接之后会失效。
panel_takeover_hint() {
    [[ -n "$1" ]] || return 0
    say "  面板（${1% }）接入后会替换节点用户，本脚本的链接之后会失效：如交给面板管理，客户端请改用面板的订阅，并运行 $(cmd_name) handoff。"
}
config_drift_report() {
    local problems integrity line managers good foreign=0
    integrity="$(config_integrity_problems "$CONFIG")"
    problems="$integrity$(config_mode_problem)"
    if config_has_foreign "$CONFIG"; then foreign=1; fi
    managers="$(other_xray_managers)"
    good="$(good_config_file)"
    # 旧版本节点首次运行时建立可用配置基线：只看入站与关键项；权限问题照常提示，恢复时一并修正。
    if [[ -z "$integrity" && ! -f "$good" ]]; then save_good_config || true; fi
    if [[ -z "$problems" ]]; then
        ok '节点配置：与安装记录一致'
    else
        while IFS= read -r line; do [[ -z "$line" ]] || warn "节点配置：$line"; done <<< "$problems"
    fi
    if script_user_missing; then
        warn '节点用户：本脚本创建的用户已不在配置中（可能被面板清理），本脚本的链接已失效。'
    fi
    if (( foreign )); then
        warn "节点配置：含有不是本脚本写入的内容（如面板的流量统计、路由规则或入站标签）${managers:+；正在运行的管理程序：${managers% }}"
    elif [[ -n "$managers" ]]; then
        warn "其他 Xray 管理程序正在运行：${managers% }；它可能改写本节点配置。"
    fi
    panel_takeover_hint "$managers"
    if [[ -n "$problems" ]]; then
        if [[ -f "$good" ]]; then
            say "  可运行 $(cmd_name) restore-config 恢复最近一次确认可用的配置（UUID 与密钥不变）。"
        else
            say '  尚未保存可用配置，无法自动恢复。'
        fi
    fi
}
# 端口监听：核对监听者是否为本脚本的 Xray（xray.service 的主进程），否则写明占用者。
port_listener_report() {
    local names name managed=0
    if [[ -z "$(ss -H -ltn "sport = :$PORT" 2>/dev/null)" ]]; then warn "端口监听：TCP $PORT 无程序监听"; return 0; fi
    names="$(port_listener_names)"
    if [[ -z "$names" ]]; then ok '端口监听：正常'; return 0; fi
    if own_xray_listening; then
        ok '端口监听：正常（本脚本的 Xray）'
        return 0
    fi
    warn "端口监听：TCP $PORT 由 ${names% } 占用，不是本脚本的 Xray"
    for name in $names; do
        if grep -qiE "$XRAY_MANAGER_PATTERN" <<< "${name%%(*}"; then managed=1; fi
    done
    if (( managed )); then
        say '  节点当前由面板等管理程序运行（如 mmw-agent 的内联 Xray），本脚本的 Xray 不在服务。'
        say "  若已决定交给面板管理，请运行 $(cmd_name) handoff：停用本脚本的 Xray，并按托管模式显示状态。"
    fi
}
# 面板托管：节点交给面板（如 mmw-agent 的内联 Xray）运行时，本脚本的 Xray 保持停用，
# 不再启动、修改节点或输出已失效的链接；网站、证书和卸载照常。takeback 收回管理。
handoff_file() { printf '%s/.vless-reality-handoff' "$CONFIG_DIR"; }
handoff_active() { [[ -f "$(handoff_file)" && ! -L "$(handoff_file)" ]]; }
handoff_guard() {
    handoff_active || return 0
    fail "节点已交给面板托管：$1会与面板冲突，已拒绝。节点请在面板中修改，客户端使用面板的订阅；如需收回由本脚本管理，先在面板中删除这台服务器，或停止面板程序（如 systemctl stop mmw-agent），再运行 $(cmd_name) takeback。"
}
# 未交给面板、但面板等管理程序正在运行：它会同时改写节点配置，本脚本的修改可能失败或被覆盖，拒绝执行。
panel_running_guard() {
    handoff_active && return 0
    local managers
    managers="$(other_xray_managers)"
    [[ -z "$managers" ]] || fail "面板等 Xray 管理程序正在运行：${managers% }。它会同时改写节点配置，本次修改可能失败或被覆盖，已拒绝，未做任何修改。请二选一：交给面板管理时运行 $(cmd_name) handoff，之后在面板中修改；继续由本脚本管理时先停止面板程序（如 systemctl stop mmw-agent），再重试。"
}
# 端口由本脚本 xray.service 的主进程监听（面板的外置模式也会这样运行它自己的配置）。
own_xray_listening() {
    local names main_pid
    names="$(port_listener_names)"
    main_pid="$(systemctl show -p MainPID --value xray 2>/dev/null)" || return 1
    [[ "$main_pid" =~ ^[1-9][0-9]*$ && "$names" =~ ^xray\(([0-9]+)\)\ $ && "${BASH_REMATCH[1]}" == "$main_pid" ]]
}
# 已保存的可用配置不能用于收回的原因；无输出表示可用。
good_config_problems() {
    local good problems
    good="$(good_config_file)"
    if [[ -L "$good" ]]; then printf '已保存的可用配置是符号链接，不予使用\n'; return 0; fi
    if [[ ! -f "$good" ]]; then printf '尚未保存可用配置（例如节点由旧版本安装，且交给面板前未运行过 status / show）\n'; return 0; fi
    problems="$(config_integrity_problems "$good" nogood)"
    if [[ -n "$problems" ]]; then printf '已保存的可用配置与安装记录不一致：%s\n' "${problems//$'\n'/；}"; return 0; fi
    config_ok "$good" || printf '已保存的可用配置未通过当前 Xray 程序的检查（SNI 与网站域名不一致，或 Xray 程序被替换）\n'
}
# 监听端口的进程，格式为“名称(PID) ”；读不到进程信息时为空。
port_listener_names() {
    ss -H -ltnp "sport = :$PORT" 2>/dev/null | grep -oE '\("[^"]+",pid=[0-9]+' \
        | sed -E 's/^\("([^"]+)",pid=([0-9]+)$/\1(\2)/' | sort -u | tr '\n' ' ' || true
}
names_are_managers() {
    local name
    [[ -n "$1" ]] || return 1
    for name in $1; do
        grep -qiE "$XRAY_MANAGER_PATTERN" <<< "${name%%(*}" || return 1
    done
}
handoff_status() {
    local manager since names
    manager="$(sed -n 's/^manager=//p' "$(handoff_file)")"
    since="$(sed -n 's/^time=//p' "$(handoff_file)")"
    ok "节点状态：已交给面板托管（${manager:-面板}，${since:-时间未知} 起）"
    local external=0
    if [[ -n "$(other_xray_managers)" ]] && systemctl is-active --quiet xray && own_xray_listening; then external=1; fi
    if (( external )); then
        ok "本脚本的 Xray 服务：由面板的外置模式使用，运行面板的配置（TCP $PORT）"
        say "  收回前须在面板中删除这台服务器，或停止面板程序（如 systemctl stop mmw-agent），否则面板会继续改写配置。"
    elif ! systemctl is-active --quiet xray && ! systemctl is-enabled --quiet xray 2>/dev/null; then
        ok '本脚本的 Xray：已停用且不开机自启（托管中，正常）'
    else
        warn "本脚本的 Xray 正在运行或会开机自启，可能与面板争抢端口：请执行 systemctl disable --now xray"
    fi
    names="$(port_listener_names)"
    if (( external )); then
        :
    elif names_are_managers "$names"; then
        ok "端口监听：TCP $PORT 由 ${names% } 运行（面板节点）"
    elif [[ -z "$(ss -H -ltn "sport = :$PORT" 2>/dev/null)" ]]; then
        warn "端口监听：TCP $PORT 无程序监听，面板节点可能没有运行"
    else
        warn "端口监听：TCP $PORT 由 ${names:-未知程序 }占用，不是面板程序"
    fi
    if [[ -z "$(other_xray_managers)" ]]; then handoff_manager_missing_report "$manager"; fi
    local current_ip
    current_ip="$(public_ipv4 2>/dev/null || true)"
    if [[ -n "$current_ip" && "$current_ip" != "$SERVER_IP" ]]; then
        warn "公网 IPv4 已变化：当前 $current_ip，记录为 $SERVER_IP。请更新 DNS 与面板中的连接地址，再运行 $(cmd_name) addr refresh。"
    fi
    say "REALITY SNI：${SNI}:443"
    if [[ "$NODE_MODE" == self ]]; then
        handoff_sni_report
        if self_tls_check "$SNI" 127.0.0.1:8443; then ok '本地网站：TLS 1.3 / X25519 / H2 正常（面板节点的伪装目标）'; else warn '本地网站验证失败：面板节点的伪装可能受影响'; fi
        website_settings_line
        cert_status
    fi
    say '客户端请使用面板的订阅；本脚本保存的链接已失效。'
}
# 托管中面板程序没有运行：区分“已停止”（服务仍在）与“已卸载”（服务文件不存在），并给出处理方式。
handoff_manager_missing_report() {
    local recorded="$1" name installed=''
    for name in $recorded; do
        if systemctl cat "$name.service" >/dev/null 2>&1; then installed+="$name "; fi
    done
    if [[ -n "$installed" ]]; then
        warn "面板程序已停止：${installed% }。节点暂时没有程序运行。"
        say "  启动它（如 systemctl start ${installed%% *}），或不再使用面板时运行 $(cmd_name) takeback 收回由本脚本管理。"
    elif [[ -n "$recorded" ]]; then
        warn "面板程序已从这台 VPS 卸载（${recorded} 的服务文件不存在）：节点没有程序运行。"
        say "  不再使用面板时运行 $(cmd_name) takeback 收回由本脚本管理（提示没有可用配置时加 --rebuild）；仍要使用面板，请在面板中重新接入这台服务器并切换为内联 Xray。"
    else
        warn '未发现正在运行的面板程序：节点可能不可用。'
    fi
}
# 托管中（自有域名）：面板写入的配置里，以本机网站为目标的 REALITY 入站是否使用当前网站域名作为 SNI。
handoff_sni_report() {
    local names
    [[ -f "$CONFIG" && ! -L "$CONFIG" ]] || return 0
    names="$(jq -r '[.inbounds[]? | select(.streamSettings.security == "reality")
        | select((.streamSettings.realitySettings.target // .streamSettings.realitySettings.dest // "") == "127.0.0.1:8443")
        | .streamSettings.realitySettings.serverNames[]?] | unique | join(" ")' "$CONFIG" 2>/dev/null)" || return 0
    [[ -n "$names" ]] || return 0
    if [[ " $names " == *" $SNI "* ]]; then
        ok "面板节点 SNI：与网站域名 $SNI 一致"
    else
        warn "面板节点 SNI：${names}，与网站域名 $SNI 不一致，节点无法连接；请在面板中把 SNI 改为 $SNI。"
    fi
}
handoff_node() {
    need_root
    [[ $# == 0 || ( $# == 1 && "$1" == --yes ) ]] || fail "用法：$(cmd_name) handoff [--yes]"
    if transport_pending; then transport_pending_message; return 3; fi
    self_operation_lock
    load_metadata
    if handoff_active; then ok '节点已处于面板托管状态。'; handoff_status; return 0; fi
    local managers names tmp
    managers="$(other_xray_managers)"
    [[ -n "$managers" ]] || fail '未发现正在运行的面板等 Xray 管理程序：请先在面板中接入这台服务器并切换为内联 Xray，再运行 handoff。'
    say "将把节点交给面板（${managers% }）托管："
    say '  - 停止本脚本的 Xray 并取消开机自启，避免与面板争抢端口；'
    say '  - 之后本脚本不再启动或修改节点，show 不再输出链接，客户端改用面板的订阅；'
    say '  - 网站与证书仍由本脚本维护；随时可用 takeback 收回。'
    if [[ "${1:-}" != --yes ]]; then
        confirm '确定交给面板托管？[y/N]：' || { say '已取消，未做任何修改。'; return 0; }
    fi
    # 托管前保存可用配置，供 takeback 恢复本脚本的节点（UUID/密钥不变）。
    # 面板接入后可能已替换用户或追加内容：这时保留之前保存的本脚本配置，不用面板的配置覆盖它。
    if [[ -z "$(good_config_problems)" ]] && { config_has_foreign "$CONFIG" || script_user_missing; }; then
        say '当前配置已被面板改动，沿用之前保存的可用配置：收回时 UUID 与密钥不变。'
    elif ! save_good_config; then
        if [[ -z "$(good_config_problems)" ]]; then
            say '当前配置已被改动，沿用之前保存的可用配置：收回时 UUID 与密钥不变。'
        else
            warn "当前配置已被改动，且没有可用的已保存配置：之后收回须运行 $(cmd_name) takeback --rebuild（生成新的 UUID 与密钥）。"
        fi
    fi
    systemctl disable --now xray >/dev/null 2>&1 || fail '停用本脚本的 Xray 失败，未进入托管。'
    tmp="$(mktemp "$CONFIG_DIR/.handoff.XXXXXX")" || fail '无法写入托管记录。'
    if ! printf 'vless-reality-handoff-v1\nmanager=%s\ntime=%s\n' "${managers% }" "$(date '+%F %T')" > "$tmp" \
        || ! chmod 600 "$tmp" || ! mv -f -- "$tmp" "$(handoff_file)"; then
        rm -f -- "$tmp"
        fail '无法写入托管记录；本脚本的 Xray 已停用，可运行 vless-reality start 恢复。'
    fi
    ok '已交给面板托管。'
    names="$(port_listener_names)"
    names_are_managers "$names" || warn "面板尚未监听 TCP $PORT：请确认面板已切换为内联 Xray。"
}
takeback_node() {
    need_root
    local arg yes=0 rebuild=0
    for arg in "$@"; do
        case "$arg" in --yes) yes=1 ;; --rebuild) rebuild=1 ;; *) fail "用法：$(cmd_name) takeback [--rebuild] [--yes]" ;; esac
    done
    self_operation_lock
    load_metadata
    handoff_active || { ok '节点不在面板托管状态，无需收回。'; return 0; }
    local names problems backup managers mode=restore uuid keys=() own=0 own_enabled=0
    names="$(port_listener_names)"
    managers="$(other_xray_managers)"
    if [[ -n "$names" || -n "$(ss -H -ltn "sport = :$PORT" 2>/dev/null)" ]]; then
        if own_xray_listening; then
            # 面板的外置模式会启用并运行本脚本的 xray.service（使用面板写入的配置）。
            [[ -z "$managers" ]] || fail "TCP $PORT 由本脚本的 Xray 服务运行面板的配置（面板外置模式），面板程序（${managers% }）仍在运行：请先在面板中删除这台服务器，或停止面板程序（如 systemctl stop mmw-agent），再运行 takeback。"
            own=1
        else
            fail "TCP $PORT 仍由 ${names:-其他程序 }占用：请先在面板中删除这台服务器，或停止面板程序（如 systemctl stop mmw-agent），再运行 takeback。"
        fi
    fi
    problems="$(good_config_problems)"
    if [[ -n "$problems" ]]; then
        (( rebuild )) || fail "没有可用的已保存配置，无法直接收回（${problems%$'\n'}）：可运行 $(cmd_name) takeback --rebuild，保留网站、证书、端口和 SNI，生成新的 UUID 与 REALITY 密钥重建节点（客户端需重新导入）。"
        mode=rebuild
    fi
    if [[ -n "$managers" ]]; then
        warn "面板程序仍在运行：${managers% }。它仍可能改写配置；建议在面板中删除这台服务器，或停止面板程序。"
    fi
    if (( own )); then
        say "TCP $PORT 当前由本脚本的 Xray 服务运行面板留下的配置，收回时会先停止它，再换成本脚本的配置。"
        if systemctl is-enabled --quiet xray 2>/dev/null; then own_enabled=1; fi
    fi
    if [[ "$mode" == restore ]]; then
        say '将用最近一次确认可用的配置恢复本脚本的节点并启动 Xray（UUID、密钥不变），之后客户端改用本脚本的链接。'
    else
        say "将重建本脚本的节点：保留端口 $PORT、SNI $SNI$([[ "$NODE_MODE" == self ]] && printf '、自有域名网站和证书')，"
        say '  生成新的 UUID、REALITY 密钥和 Short ID，使用 TCP + REALITY + Vision；VLESS Encryption 关闭（之后可用 vlessenc on 开启）。'
        warn '  旧链接全部失效，客户端需重新导入新链接。'
    fi
    if (( ! yes )); then
        confirm '确定收回管理？[y/N]：' || { say '已取消，未做任何修改。'; return 0; }
    fi
    backup="$(mktemp -d "$CONFIG_DIR/.change-backup.XXXXXX")" || fail '无法创建配置备份，未修改。'
    backup_state "$backup" || { rm -rf -- "$backup"; fail '备份节点配置失败，未修改。'; }
    if (( own )) && ! systemctl stop xray >/dev/null 2>&1; then
        rm -rf -- "$backup"; fail '无法停止正在运行面板配置的 Xray 服务，未修改。'
    fi
    if [[ "$mode" == rebuild ]]; then
        uuid="$($XRAY_BIN uuid)" || uuid=''
        mapfile -t keys < <(generate_reality_keys)
        if [[ ! "$uuid" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || (( ${#keys[@]} != 2 )); then
            rm -rf -- "$backup"
            if (( own )); then systemctl start xray >/dev/null 2>&1 || true; fi
            fail '无法生成新的 UUID 或 REALITY 密钥，未修改。'
        fi
        PUBLIC_KEY="${keys[1]}"; SHORT_ID="$(openssl rand -hex 8)"
        CLIENT_ENCRYPTION=none; VLESS_DECRYPTION=none; XHTTP_PATH=''
        TFO_ENABLED=0
        if tfo_sysctl_is_ours; then TFO_ENABLED=1; fi
    fi
    if { if [[ "$mode" == rebuild ]]; then write_config "$uuid" "${keys[0]}" && write_marker; else install_good_config; fi; } \
        && config_ok && systemctl enable xray >/dev/null 2>&1 && systemctl start xray && wait_service 10; then
        rm -rf -- "$backup"
        rm -f -- "$(handoff_file)" || fail '删除托管记录失败。'
        show_node
        ok '已收回由本脚本管理；客户端请重新导入上面的链接。'
        return 0
    fi
    systemctl disable --now xray >/dev/null 2>&1 || true
    restore_state "$backup" 0 || fail "恢复失败，备份保留在 $backup；请检查后重试。"
    rm -rf -- "$backup"
    if (( own )); then
        # 恢复收回前的运行状态：本脚本的 Xray 服务继续运行面板留下的配置。
        if (( own_enabled )); then systemctl enable xray >/dev/null 2>&1 || true; fi
        systemctl start xray >/dev/null 2>&1 || warn '收回前运行的 Xray 服务未能重新启动，请检查 systemctl status xray。'
    fi
    fail '收回失败：本脚本的 Xray 未能正常启动，已恢复原配置并保持托管状态。'
}
show_command() {
    need_root
    load_metadata
    if handoff_active; then
        warn '节点已交给面板托管：本脚本保存的链接已失效，请使用面板的订阅。'
        return 0
    fi
    local managers
    managers="$(other_xray_managers)"
    if script_user_missing; then
        warn '本脚本创建的用户已不在配置中（可能被面板清理），本脚本的链接已失效，不再输出。'
        if [[ -n "$managers" ]]; then
            say "  节点由面板（${managers% }）管理时，客户端请使用面板的订阅，并运行 $(cmd_name) handoff。"
        else
            say "  如需本脚本的节点：有可用配置时运行 $(cmd_name) restore-config；否则重新安装节点。"
        fi
        return 0
    fi
    show_node
    if [[ -n "$managers" ]]; then
        warn "注意：面板等管理程序正在运行：${managers% }。"
        panel_takeover_hint "$managers"
    fi
}
panel_menu() {
    need_root
    load_metadata
    local answer
    if handoff_active; then handoff_status; else say '节点当前由本脚本管理。'; fi
    say '  1. 交给面板托管（handoff）'
    say '  2. 收回由本脚本管理（takeback）'
    say ' 00. 返回'
    read -r -p '请选择 [1-2，回车返回]：' answer || return 0
    case "$answer" in
        1) handoff_node ;;
        2) takeback_node ;;
        *) return 0 ;;
    esac
}
# 恢复最近一次确认可用的配置：前台检查与确认，后台任务按原事务写入、检查、重启，失败回滚。
restore_config_node() {
    need_root
    [[ $# == 0 || ( $# == 1 && "$1" == --yes ) ]] || fail "用法：$(cmd_name) restore-config [--yes]"
    load_metadata
    handoff_guard '恢复本脚本的配置'
    panel_running_guard
    local good unit=vless-reality-restore
    good="$(good_config_file)"
    [[ -f "$good" && ! -L "$good" ]] || fail '尚未保存可用配置：本脚本成功修改节点，或运行 status / show 时会自动保存。'
    [[ -z "$(config_integrity_problems "$good" nogood)" ]] || fail '已保存的可用配置与安装记录不一致，未恢复。'
    if [[ -z "$(config_integrity_problems "$CONFIG"; config_mode_problem)" ]] && ! config_has_foreign "$CONFIG"; then
        ok '当前配置与安装记录一致，也没有其他程序写入的内容，无需恢复。'
        return 0
    fi
    say '将恢复最近一次确认可用的配置：UUID、密钥、端口等节点参数不变，去掉其他程序写入的内容，并重启 Xray。'
    if [[ "${1:-}" != --yes ]]; then
        confirm '确定恢复？[y/N]：' || { say '已取消，未做任何修改。'; return 0; }
    fi
    run_node_job "$unit" "$NODE_JOB_NOTE" __restore-config-apply || node_job_failed "$unit" "$?"
    load_metadata
    if [[ -n "$(config_integrity_problems "$CONFIG"; config_mode_problem)" ]] || config_has_foreign "$CONFIG"; then
        fail "后台任务已结束，但配置仍与已保存的可用配置不一致；请查看 journalctl -u $unit。"
    fi
    ok '已恢复最近一次确认可用的配置。'
}
restore_config_apply() {
    need_root
    self_operation_lock
    load_metadata
    local good
    good="$(good_config_file)"
    [[ -f "$good" && ! -L "$good" && -z "$(config_integrity_problems "$good" nogood)" ]] || fail '已保存的可用配置无效，未恢复。'
    config_ok "$good" || fail '已保存的可用配置未通过 Xray 检查，未恢复。'
    node_change "$PORT" '已恢复最近一次确认可用的配置。' install_good_config
}
install_good_config() {
    local tmp
    tmp="$(mktemp "$CONFIG_DIR/.config.json.XXXXXX")" || return 1
    if cp -- "$(good_config_file)" "$tmp" && chown root:xray "$tmp" && chmod 640 "$tmp" && mv -f -- "$tmp" "$CONFIG"; then
        return 0
    fi
    rm -f -- "$tmp"
    return 1
}

save_manager() {
    local source_file="${BASH_SOURCE[0]}"
    [[ -f "$source_file" && "$source_file" != /dev/fd/* && "$source_file" != /proc/*/fd/* ]] \
        || fail '请先将脚本下载为普通文件后运行，例如 /root/vless-reality-setup.sh；不支持 curl | bash。'
    if [[ ! "$source_file" -ef "$MANAGER" ]]; then
        [[ ! -e "$MANAGER" ]] || fail "$MANAGER 已存在；请先检查该文件，脚本不会覆盖它。"
        install -m 700 -- "$source_file" "$MANAGER"
        MANAGER_COPIED=1
    fi
}
shortcut_is_ours() {
    [[ -f "$SHORTCUT" ]] && grep -qF -- "$SHORTCUT_TAG" "$SHORTCUT" 2>/dev/null
}
ensure_shortcut() {
    local quiet="${1:-}"
    [[ -f "$MANAGER" ]] || return 1
    if [[ -e "$SHORTCUT" || -L "$SHORTCUT" ]]; then
        shortcut_is_ours && return 0
        [[ -n "$quiet" ]] || warn "$SHORTCUT 已被占用，未创建快捷命令。"
        return 1
    fi
    printf '#!/usr/bin/env bash\n%s\nexec bash %s "$@"\n' "$SHORTCUT_TAG" "$MANAGER" > "$SHORTCUT"
    chmod 755 "$SHORTCUT"
}
cmd_name() {
    if shortcut_is_ours; then printf 'vless-reality'; else printf 'bash %s' "$MANAGER"; fi
}

# 已安装（不论是否运行）的面板等 Xray 管理程序。
installed_xray_managers() {
    systemctl list-unit-files --type=service --no-legend --plain 2>/dev/null \
        | awk '{sub(/[.]service$/, "", $1); print $1}' | grep -iE "$XRAY_MANAGER_PATTERN" | sort -u | tr '\n' ' ' || true
}
# Xray 配置目录已存在但不是本脚本创建的（常见于先接入面板、面板写入了内联 Xray 配置）：说明来源和处理步骤，不做任何修改。
foreign_config_dir_fail() {
    local inbounds='' running installed agent
    if [[ -f "$CONFIG" && ! -L "$CONFIG" ]]; then
        inbounds="$(jq -r '[.inbounds[]? | "\(.protocol // "?"):\(.port // "?")"] | join("、")' "$CONFIG" 2>/dev/null || true)"
    fi
    running="$(other_xray_managers)"; installed="$(installed_xray_managers)"
    warn "$CONFIG_DIR 已存在，且不是本脚本创建的${inbounds:+（其中的节点：$inbounds）}。为保护现有配置，已停止，未做任何修改。"
    if [[ -n "$running$installed" ]]; then
        say "  这台 VPS 已接入面板等 Xray 管理程序（${running:+正在运行：${running% }}${running:+${installed:+；}}${installed:+已安装：${installed% }}），该目录多半是面板写入的配置。"
    fi
    say '  如要改用本脚本搭建节点：'
    say '    1. 在面板中记下这台服务器上节点的设置，再删除这些节点或这台服务器（运行中的节点会中断）；'
    agent="${running:-$installed}"; agent="${agent%% *}"
    if [[ -n "$agent" ]]; then say "    2. 停止面板程序：systemctl stop $agent；"; else say '    2. 确认没有其他程序在使用这个目录；'; fi
    say "    3. 备份并移走该目录（不要直接删除）：mv $CONFIG_DIR /root/xray-backup-\$(date +%Y%m%d)；"
    say "    4. 重新运行安装。之后如要交给面板管理，再启动面板程序、切换为内联 Xray，并运行 $(cmd_name) handoff。"
    exit 1
}
check_install_eligibility() {
    if [[ -f "$MARKER" && -f "$CONFIG" ]]; then
        fail "检测到本脚本已经安装节点，请运行 $(cmd_name) 打开管理菜单。"
    fi
    [[ ! -e "$CONFIG_DIR" && ! -L "$CONFIG_DIR" ]] || foreign_config_dir_fail
    [[ ! -e "$SERVICE" && ! -L "$SERVICE" ]] || fail "$SERVICE 已存在；为保护现有服务，已停止。"
    [[ ! -e "$XRAY_BIN" && ! -L "$XRAY_BIN" ]] || fail "$XRAY_BIN 已存在；为保护现有安装，已停止。"
    if command -v systemctl >/dev/null 2>&1 && systemctl cat xray.service >/dev/null 2>&1; then
        fail '检测到已有 xray.service；本脚本不会覆盖现有服务。'
    fi
    [[ ! -e "$LINK_FILE" ]] || fail "$LINK_FILE 已存在；为避免覆盖，已停止。"
    if getent passwd xray >/dev/null 2>&1; then
        fail '系统中已存在 xray 用户；为避免误用或卸载时误删，已停止。'
    fi
    if getent group xray >/dev/null 2>&1; then
        fail '系统中已存在 xray 用户组；为避免误用或卸载时误删，已停止。'
    fi
    return 0
}

purge_node_files() {
    if systemctl is-active --quiet xray; then
        systemctl stop xray >/dev/null 2>&1 || return 1
    fi
    systemctl is-active --quiet xray && return 1
    if systemctl is-failed --quiet xray; then systemctl reset-failed xray || return 1; fi
    if systemctl is-enabled --quiet xray 2>/dev/null; then
        systemctl disable xray >/dev/null 2>&1 || return 1
    fi
    disable_kernel_tfo || return 1
    rm -f -- "$SERVICE" || return 1
    systemctl daemon-reload >/dev/null 2>&1 || return 1
    rm -f -- "$XRAY_BIN" "$LINK_FILE" || return 1
    if getent passwd xray >/dev/null 2>&1; then userdel xray >/dev/null 2>&1 || return 1; fi
    if getent group xray >/dev/null 2>&1; then groupdel xray >/dev/null 2>&1 || return 1; fi
    rm -rf -- "$CONFIG_DIR" || return 1
    return 0
}
# 卸载时只处理脚本创建的文件；目录里新增的其他内容留给管理员。
clean_config_residue() (
    local backup entry unknown
    shopt -s nullglob dotglob
    if transport_pending; then
        transport_snapshot_owned "$CONFIG_DIR/.transport-pending" || return 1
        transport_discard_snapshot || return 1
    fi
    for backup in "$CONFIG_DIR"/.change-backup.??????; do
        [[ -d "$backup" && ! -L "$backup" ]] || continue
        unknown=0
        for entry in "$backup"/*; do
            case "${entry##*/}" in
                config.json|transport.json|transport-state.json|marker.next|.vless-reality-owned|tfo.sysctl|link.txt|link-output.txt) ;;
                *) unknown=1 ;;
            esac
        done
        rm -f -- "$backup/"{config.json,transport.json,transport-state.json,marker.next,.vless-reality-owned,tfo.sysctl,link.txt,link-output.txt} || return 1
        if (( unknown )); then
            warn "保留含有其他文件的备份目录：$backup" >&2
        else
            rmdir -- "$backup" || return 1
        fi
    done
    for entry in "$CONFIG_DIR"/.config.json.?????? "$CONFIG_DIR"/.private.?????? "$CONFIG_DIR"/.packages.?????? "$CONFIG_DIR"/.good.?????? "$CONFIG_DIR"/.handoff.??????; do
        [[ -f "$entry" && ! -L "$entry" ]] || continue
        [[ "$(stat -c %u -- "$entry")" == "$EUID" ]] || { warn "临时配置不属于当前用户，已保留：$entry" >&2; continue; }
        rm -f -- "$entry" || return 1
    done
    for entry in "$CONFIG_DIR"/.marker.??????; do
        [[ -f "$entry" && ! -L "$entry" ]] || continue
        rm -f -- "$entry" || return 1
    done
)
# 清理被中断的链接写入或程序升级留下的、当前用户创建的临时文件。
clean_runtime_residue() (
    local entry owner dir file
    shopt -s nullglob
    for entry in "${LINK_FILE}".?????? "${XRAY_BIN%/*}"/.xray-update.?????? "${MANAGER%/*}"/.vless-reality-setup.?????? /tmp/vless-reality-apt.??????; do
        [[ -f "$entry" && ! -L "$entry" ]] || continue
        owner="$(stat -c %u -- "$entry")" || return 1
        if [[ "$owner" != "$EUID" ]]; then
            warn "临时文件不属于当前用户，已保留：$entry" >&2
            continue
        fi
        rm -f -- "$entry" || return 1
    done
    for entry in "${TFO_SYSCTL}".??????; do
        [[ -f "$entry" && ! -L "$entry" ]] || continue
        [[ "$(sed -n '1p' "$entry")" == "$TFO_TAG" ]] || continue
        owner="$(stat -c %u -- "$entry")" || return 1
        [[ "$owner" == "$EUID" ]] || continue
        rm -f -- "$entry" || return 1
    done
    for dir in /tmp/vless-reality-install.?????? /tmp/vless-reality-update.?????? /tmp/vless-reality-sni.?????? /tmp/vless-reality-client.??????; do
        [[ -d "$dir" && ! -L "$dir" ]] || continue
        owner="$(stat -c %u -- "$dir")" || return 1
        if [[ "$owner" != "$EUID" ]]; then
            warn "临时目录不属于当前用户，已保留：$dir" >&2
            continue
        fi
        if [[ ! -f "$dir/.vless-reality-owned" || -L "$dir/.vless-reality-owned" \
            || "$(< "$dir/.vless-reality-owned")" != vless-reality-setup ]]; then
            warn "临时目录没有本脚本的标记，已保留：$dir" >&2
            continue
        fi
        if [[ "$dir" == /tmp/vless-reality-client.?????? ]]; then stop_client_residue "$dir" || return 1; fi
        for file in release.json xray.zip xray xray.old client.json client.log test.log client.pid credentials; do
            entry="$dir/$file"
            [[ -f "$entry" && ! -L "$entry" ]] || continue
            rm -f -- "$entry" || return 1
        done
        if [[ "$dir" == /tmp/vless-reality-sni.?????? ]]; then
            for entry in "$dir"/result.* "$dir"/result2.*; do
                [[ -f "$entry" && ! -L "$entry" ]] || continue
                rm -f -- "$entry" || return 1
            done
        fi
        rm -f -- "$dir/.vless-reality-owned" || return 1
        rmdir -- "$dir" 2>/dev/null || warn "临时目录含有其他文件，已保留：$dir" >&2
    done
)
finish_install() {
    local result=$? cleanup_ok=1
    trap - EXIT
    if (( INSTALL_COMMITTED == 0 )); then
        if (( INSTALL_STARTED )); then
            warn '安装未完成，正在撤销本次创建的服务和文件…' >&2
            if ! purge_node_files; then cleanup_ok=0; fi
        fi
        if (( SELF_STARTED )); then
            if ! self_cleanup; then cleanup_ok=0; fi
        fi
        if (( cleanup_ok )); then
            if (( MANAGER_COPIED )); then rm -f -- "$MANAGER" || true; fi
        else
            warn '自动回滚未完成；已保留管理脚本和可用的归属记录，请检查服务并重试卸载。' >&2
        fi
    fi
    [[ -z "$TEMP_DIR" ]] || rm -rf -- "$TEMP_DIR"
    # 安装未完成（失败或取消）：同时撤销本次新装的依赖软件包，系统恢复到运行前状态。
    if (( INSTALL_COMMITTED == 0 && cleanup_ok )); then remove_recorded_packages "$TRACKED_PACKAGES" || true; fi
    return "$result"
}

write_config() {
    local uuid="$1" private_key="$2" target="${SNI}:443" credentials
    [[ "$NODE_MODE" != self ]] || target=127.0.0.1:8443
    credentials="$(private_values_file "$uuid" "$private_key" "$SHORT_ID" "$VLESS_DECRYPTION")" || return 1
    if ! jq -n --rawfile credentials "$credentials" \
        --arg target "$target" --arg sni "$SNI" --argjson port "$PORT" --argjson tfo "$TFO_ENABLED" '
        ($credentials | split("\n")) as $secret |
        {
          log: {loglevel: "warning"},
          inbounds: [{
            listen: "0.0.0.0",
            port: $port,
            protocol: "vless",
            settings: {
              clients: [{id: $secret[0], flow: "xtls-rprx-vision", email: "default"}],
              decryption: $secret[3]
            },
            streamSettings: {
              network: "tcp",
              security: "reality",
              sockopt: {tcpFastOpen: ($tfo == 1)},
              realitySettings: {
                show: false,
                target: $target,
                xver: 0,
                serverNames: [$sni],
                privateKey: $secret[1],
                shortIds: [$secret[2]]
              }
            },
            sniffing: {enabled: true, destOverride: ["http", "tls", "quic"], routeOnly: true}
          }],
          outbounds: [{protocol: "freedom", tag: "direct"}, {protocol: "blackhole", tag: "blocked"}]
        }' > "$CONFIG"; then rm -f -- "$credentials"; return 1; fi
    rm -f -- "$credentials" || return 1
    chown root:xray "$CONFIG"
    chmod 640 "$CONFIG"
}

# 新安装使用的 systemd 服务。ProtectSystem 保持 full，以兼容管理员在 /var 下另行配置的日志文件；
# 其余限制只收紧 Xray 不需要的内核、设备和系统调用接口。卸载凭固定的 ExecStart 行确认归属，勿改其内容。
write_xray_service() {
    local destination="$1"
    cat > "$destination" <<'EOF' || return 1
[Unit]
Description=Xray VLESS REALITY Service
Documentation=https://github.com/XTLS/Xray-core
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=xray
Group=xray
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ExecStart=/usr/local/bin/xray run -config /usr/local/etc/xray/config.json
Restart=on-failure
RestartSec=3s
LimitNOFILE=1048576
PrivateTmp=true
ProtectHome=true
ProtectSystem=full
PrivateDevices=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectKernelLogs=true
ProtectControlGroups=true
ProtectClock=true
ProtectHostname=true
RestrictNamespaces=true
RestrictRealtime=true
RestrictSUIDSGID=true
LockPersonality=true
SystemCallArchitectures=native
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX AF_NETLINK

[Install]
WantedBy=multi-user.target
EOF
    chmod 644 "$destination"
}

install_node() {
    need_root
    # 从第一步起登记回滚：依赖安装后若失败或取消，也会撤销本次新装的软件包。
    trap finish_install EXIT
    [[ $# -le 6 ]] || fail "用法：$(cmd_name) install [端口] [伪装域名] [节点名称] [TFO:on|off] [VLESS加密:on|off] [模式:native|xorpub|random]"
    [[ -r /etc/os-release ]] || fail '无法识别系统。'
    # shellcheck source=/dev/null
    . /etc/os-release
    [[ "${ID:-}" == debian || "${ID:-}" == ubuntu ]] || fail '这个脚本仅支持 Debian 和 Ubuntu。'
    check_install_eligibility
    local interactive=0 raw_port="${1:-}" answer default_name auto_sni=0 tfo_choice="${4:-off}" enc_choice="${5:-off}" enc_mode="${6:-native}"
    default_name="Reality-$(hostname -s)"

    if [[ -z "$raw_port" ]]; then
        [[ -t 0 ]] || fail '非交互运行时，请指定端口、伪装域名和节点名称。'
        interactive=1
        choose_port
        raw_port="$PORT"
    fi
    valid_port "$raw_port" || fail '端口必须是 1–65535 的数字。'
    PORT="$((10#$raw_port))"
    port_free "$PORT" || fail "本机 TCP $PORT 已被占用。"

    SNI="${2:-}"
    if [[ -z "$SNI" ]]; then
        [[ -t 0 ]] || fail '非交互运行时，请指定伪装域名或 auto。'
        interactive=1
        read -r -p 'REALITY 伪装域名（直接回车默认选实测延迟最低的域名，或输入自定义域名）：' SNI || fail '已取消输入。'
        SNI="${SNI:-auto}"
    fi
    SNI="${SNI,,}"
    if [[ "$SNI" == auto ]]; then
        auto_sni=1
        ensure_dependencies
        select_fastest_sni || fail '候选域名均不可用，请手动指定可从 VPS 访问的伪装域名。'
    else
        valid_host "$SNI" || fail '伪装域名格式不正确；只填域名，不要带 https://、端口或路径。'
    fi

    NODE_NAME="${3:-$default_name}"
    if (( interactive )); then
        read -r -p "请输入节点名称（直接回车使用 ${default_name}）：" answer || fail '已取消输入。'
        [[ -z "$answer" ]] || NODE_NAME="$answer"
    fi
    valid_node_name "$NODE_NAME" || fail '节点名称不能为空、不能超过 64 个字符或包含换行。'

    if (( interactive )); then
        if confirm '是否开启 TCP Fast Open？默认关闭 [y/N]：'; then tfo_choice=on; fi
    fi
    case "$tfo_choice" in
        on) TFO_ENABLED=1 ;;
        off) TFO_ENABLED=0 ;;
        *) fail 'TFO 参数必须为 on 或 off。' ;;
    esac
    if (( interactive )) && confirm '是否开启 VLESS Encryption？默认关闭 [y/N]：'; then
        enc_choice=on
    fi
    case "$enc_choice" in on|off) ;; *) fail 'VLESS Encryption 参数必须为 on 或 off。' ;; esac
    if [[ "$enc_choice" == on ]]; then
        if (( interactive )); then
            show_vlessenc_modes
            read -r -p '选择 VLESS Encryption 模式（直接回车使用 native）：' answer || fail '已取消输入。'
            enc_mode="${answer:-native}"
        fi
        valid_vlessenc_mode "$enc_mode" || fail '模式只能是 native、xorpub 或 random。'
    elif [[ $# -ge 6 ]]; then
        fail '指定 VLESS Encryption 模式时，必须同时开启 VLESS Encryption。'
    fi

    if (( interactive )); then
        say
        step '—————————— 确认安装信息 ——————————'
        say "  协议：VLESS + REALITY + Vision"
        say "  端口：TCP $PORT"
        if (( auto_sni )); then say "  SNI： $SNI:443（自动优选）"; else say "  SNI： $SNI:443"; fi
        say "  名称：$NODE_NAME"
        if (( TFO_ENABLED )); then say '  TFO： 开启'; else say '  TFO： 关闭'; fi
        if [[ "$enc_choice" == on ]]; then say "  VLESS Encryption：开启（$enc_mode）"; else say '  VLESS Encryption：关闭'; fi
        warn "  请确认云安全组已放行 TCP ${PORT}，无需开放 TCP 80"
        step '————————————————————————————————'
        confirm '开始安装？[y/N]：' || { say '已取消安装。'; return 0; }
    fi

    step '[1/5] 检查系统和安装环境…'
    ensure_dependencies
    check_install_eligibility
    port_free "$PORT" || fail "本机 TCP $PORT 已被占用。"
    SERVER_IP="$(public_ipv4)" || fail '无法查询此 VPS 的公网 IPv4。'
    step '[2/5] 验证 REALITY 伪装站点…'
    if [[ "$NODE_MODE" == self ]]; then
        self_preflight
        # 在安装 Nginx/Certbot、读取 DNS Token、创建项目文件及安装回滚事务之前拦截错误域名。
        self_dns_precheck "$SNI" || fail '自有域名预检未通过；未开始部署，请修正域名或 DNS 后重试。'
    else
        target_tls_ok "$SNI" || fail "$SNI:443 未通过 TLS 1.3 与证书校验，请更换可从本机访问的伪装域名。"
        ok "伪装站点可用：$SNI:443（TLS 1.3）"
    fi

    trap finish_install EXIT
    save_manager
    TEMP_DIR="$(mktemp -d /tmp/vless-reality-install.XXXXXX)"
    printf 'vless-reality-setup\n' > "$TEMP_DIR/.vless-reality-owned"
    INSTALL_STARTED=1
    if [[ "$NODE_MODE" == self ]]; then self_prepare; fi
    step '[3/5] 下载并校验 Xray-core 官方稳定版…'
    local asset archive
    asset="$(arch_asset)"
    archive="$TEMP_DIR/xray.zip"
    fetch_release_metadata latest "$asset"
    say "下载 Xray ${RELEASE_VERSION}（${asset}）…"
    download_verified_release "$archive"
    unzip -q "$archive" xray -d "$TEMP_DIR"
    [[ -x "$TEMP_DIR/xray" || -f "$TEMP_DIR/xray" ]] || fail '安装包中没有找到 xray 程序。'
    install -m 755 "$TEMP_DIR/xray" "$XRAY_BIN"
    if [[ "$enc_choice" == on ]]; then
        local enc_pair=()
        mapfile -t enc_pair < <(generate_vless_encryption_pair "$enc_mode")
        (( ${#enc_pair[@]} == 2 )) || fail '生成 VLESS Encryption 配对参数失败；安装将回滚。'
        VLESS_DECRYPTION="${enc_pair[0]}"
        CLIENT_ENCRYPTION="${enc_pair[1]}"
    fi

    step '[4/5] 生成 UUID、REALITY 密钥和配置…'
    if ! getent group xray >/dev/null 2>&1; then groupadd --system xray; fi
    if ! getent passwd xray >/dev/null 2>&1; then
        useradd --system --gid xray --home-dir /nonexistent --shell /usr/sbin/nologin xray
    fi
    install -d -o root -g xray -m 750 "$CONFIG_DIR"
    package_record_save || fail '无法保存软件包安装记录。'
    local uuid key_lines private_key
    uuid="$($XRAY_BIN uuid)"
    mapfile -t key_lines < <(generate_reality_keys)
    (( ${#key_lines[@]} == 2 )) || fail 'REALITY 密钥生成失败。'
    private_key="${key_lines[0]}"
    PUBLIC_KEY="${key_lines[1]}"
    SHORT_ID="$(openssl rand -hex 8)"
    write_config "$uuid" "$private_key"
    write_marker
    if (( TFO_ENABLED )); then
        enable_kernel_tfo || fail '开启内核 TCP Fast Open 失败；安装将回滚。'
    fi
    config_ok || fail 'Xray 配置校验失败。'

    write_xray_service "$SERVICE" || fail '写入 Xray systemd 服务失败。'

    step '[5/5] 启动服务并检查监听端口…'
    systemctl daemon-reload
    systemctl enable --now xray
    wait_service 10 || fail "Xray 未正常监听 TCP $PORT；请查看 journalctl -u xray。"
    local self_check_rc=0
    if [[ "$NODE_MODE" == self ]]; then
        check_self || self_check_rc=$?
        case "$self_check_rc" in
            0|3) ;;
            *) fail '自有域名最终检查失败；安装将回滚。' ;;
        esac
    fi
    show_node
    ensure_shortcut || true
    INSTALL_COMMITTED=1
    trap - EXIT
    rm -rf -- "$TEMP_DIR"
    TEMP_DIR=''
    if (( self_check_rc == 3 )); then
        warn '本地部署已保留：公网 HTTPS / VLESS 连通性仍未验证（NAT 公网地址回访未通过）。'
        warn '请从其他网络访问域名并导入节点测试，检查服务商的 TCP 443 映射/安全组。不要再次安装或重复申请证书。'
        warn '可配置 VLESS_EXTERNAL_CHECK 后重新运行 check-self；当前命令退出码为 3，表示待验证，并非完整安装验证成功。'
        return 3
    fi
    ok "安装完成：Xray ${RELEASE_VERSION} 正在监听 TCP ${PORT}。"
    warn "请确认云安全组已放行 TCP ${PORT}。导入链接包含 UUID，请勿公开分享。"
}

show_node() (
    need_root
    self_operation_lock
    load_metadata
    local uuid label link tmp address enc_param transport path transport_params flow_param='' tfo_param=''
    address="$(client_address)" || return 1
    uuid="$(config_uuid)" || fail '无法从配置读取 UUID。'
    if [[ "$NODE_MODE" == self ]]; then
        [[ "$PUBLIC_KEY" =~ ^[A-Za-z0-9_-]{43}$ && "$SHORT_ID" =~ ^[0-9a-f]{16}$ ]] || fail '自有域名安装记录中的公钥或 Short ID 无效。'
        [[ "$PUBLIC_KEY" != "$(jq -r '.inbounds[0].streamSettings.realitySettings.privateKey' "$CONFIG")" ]] || fail '公钥记录错误：拒绝把 REALITY 私钥写入链接。'
    fi
    label="$(jq -rn --arg v "$NODE_NAME" '$v | @uri')" || return 1
    enc_param="$(jq -rn --arg v "$CLIENT_ENCRYPTION" '$v | @uri')" || return 1
    transport="$(config_transport)" || fail '无法识别节点传输。'
    if [[ "$transport" == xhttp ]]; then
        path="$(config_xhttp_path)" || fail '无法读取 XHTTP 路径。'
        path="$(jq -rn --arg v "$path" '$v | @uri')" || return 1
        transport_params="&type=xhttp&path=$path&mode=auto"
    else
        transport_params='&type=tcp&headerType=none'
        flow_param='&flow=xtls-rprx-vision'
    fi
    # tfo 是部分客户端识别的扩展参数；服务端开关仍以 Xray 配置为准。
    if config_tfo_enabled; then tfo_param='&tfo=1'; fi
    link="vless://${uuid}@${address}:${PORT}?encryption=${enc_param}${flow_param}&security=reality&sni=${SNI}&fp=chrome&pbk=${PUBLIC_KEY}&sid=${SHORT_ID}${transport_params}${tfo_param}#${label}"
    tmp="$(mktemp "${LINK_FILE}.XXXXXX")" || return 1
    if ! printf '%s\n' "$link" > "$tmp" || ! chmod 600 "$tmp" || ! mv -f -- "$tmp" "$LINK_FILE"; then
        rm -f -- "$tmp"
        warn '保存客户端导入链接失败。' >&2
        return 1
    fi
    say
    say 'VLESS 导入链接：'
    printf '%s%s%s\n' "$BOLD" "$link" "$RESET"
    say
    say "已保存到：$LINK_FILE"
    save_good_config || true
)

status_node() {
    need_root
    if transport_pending; then transport_pending_message; return 3; fi
    load_metadata
    if handoff_active; then handoff_status; return 0; fi
    local state current_ip version flow server_enc enc_mode transport
    state="$(systemctl is-active xray 2>/dev/null || true)"
    version="$(installed_version)"
    say "服务状态：$state"
    say "Xray 版本：${version:-未知}"
    say "安装模式：$NODE_MODE"
    say "记录公网入口：${SERVER_IP}:${PORT}/TCP"
    client_address_status
    say "REALITY SNI：${SNI}:443"
    flow="$(jq -r '[.inbounds[] | select(.protocol == "vless") | .settings.clients[0].flow][0] // empty' "$CONFIG" 2>/dev/null || true)"
    transport="$(config_transport || true)"
    if [[ "$transport" == xhttp ]]; then
        say '节点传输：XHTTP + REALITY（mode=auto）'
        if [[ -n "$flow" ]]; then warn "XHTTP flow 配置异常：$flow"; fi
    elif [[ "$transport" == tcp && "$flow" == xtls-rprx-vision ]]; then
        say '节点传输：TCP + REALITY + Vision'
        ok 'Vision flow：xtls-rprx-vision'
    else
        warn "Vision flow：${flow:-未配置}"
    fi
    server_enc="$(config_decryption 2>/dev/null || true)"
    if [[ "$server_enc" == none && "$CLIENT_ENCRYPTION" == none ]]; then
        say 'VLESS Encryption：未开启'
    elif enc_mode="$(vlessenc_pair_mode "$server_enc" "$CLIENT_ENCRYPTION")"; then
        ok "VLESS Encryption：已开启（$enc_mode，服务端与客户端参数均已记录）"
    else
        warn 'VLESS Encryption：服务端与客户端参数不一致，请检查配置和安装记录。'
    fi
    if config_ok; then ok '配置检查：通过'; else warn '配置检查：失败'; fi
    config_drift_report
    port_listener_report
    current_ip="$(public_ipv4 || true)"
    if [[ -n "$current_ip" && "$current_ip" != "$SERVER_IP" ]]; then
        if [[ "$(client_address_mode)" == ip ]]; then
            warn "公网 IPv4 已变化：当前 $current_ip，链接中仍为 $SERVER_IP；请运行 $(cmd_name) addr refresh 并重新导入链接。"
        else
            warn "公网 IPv4 已变化为 $current_ip；请核对连接域名的 A 记录，再运行 $(cmd_name) addr refresh 更新缓存，连接地址仍保留域名。"
        fi
    fi
    if [[ "$NODE_MODE" == self ]]; then
        if self_tls_check "$SNI" 127.0.0.1:8443; then ok '本地网站：TLS 1.3 / X25519 / H2 正常'; else warn '本地网站验证失败'; fi
        website_settings_line
        self_network_status
        cert_status
    elif target_tls_ok "$SNI"; then ok '伪装站点：TLS 1.3 正常'; else warn '伪装站点：当前验证失败'; fi
    if config_tfo_enabled && kernel_tfo_server; then
        ok 'TCP Fast Open：已开启（Xray 与内核均生效）'
    elif config_tfo_enabled || tfo_sysctl_is_ours; then
        warn "TCP Fast Open：设置不一致，可运行 $(cmd_name) tfo on 修复或 tfo off 关闭。"
    else
        say 'TCP Fast Open：未开启'
    fi
}

backup_state() {
    local dir="$1"
    cp -a -- "$CONFIG" "$MARKER" "$dir/"
}
restore_state() {
    local dir="$1" was_active="$2"
    cp -a -- "$dir/config.json" "$CONFIG" || return 1
    cp -a -- "$dir/.vless-reality-owned" "$MARKER" || return 1
    if (( was_active )); then
        systemctl restart xray >/dev/null 2>&1 && wait_service 10 || return 1
    fi
    return 0
}
restore_tfo_snapshot() {
    local backup="$1" old_kernel="$2" old_foreign="$3"
    if [[ -f "$backup/tfo.sysctl" ]]; then
        cp -a -- "$backup/tfo.sysctl" "$TFO_SYSCTL" || return 1
    elif (( old_foreign )); then
        :
    elif tfo_sysctl_is_ours; then
        rm -f -- "$TFO_SYSCTL" || return 1
    elif [[ -e "$TFO_SYSCTL" || -L "$TFO_SYSCTL" ]]; then
        return 1
    fi
    sysctl -q -w "net.ipv4.tcp_fastopen=$old_kernel" >/dev/null
}
commit_change() {
    local backup="$1" old_port="$2" description="$3" was_active="$4"
    if config_ok && { (( was_active == 0 )) || { systemctl restart xray && wait_service 10; }; }; then
        if show_node; then
            rm -rf -- "$backup"
            ok "$description"
            return 0
        fi
    fi
    PORT="$old_port"
    if ! restore_state "$backup" "$was_active"; then
        fail "恢复旧配置或服务失败，备份保留在 $backup；请立即检查服务状态。"
    fi
    rm -rf -- "$backup"
    fail '修改后的配置启动或链接保存失败，已恢复原配置。'
}
# 统一的节点修改事务：先备份配置和安装记录，再执行写入命令（其余参数）。
# 写入失败立即恢复并删除备份；写入成功后由 commit_change 校验、按原状态重启并保存链接，失败同样回滚。
node_change() {
    local old_port="$1" description="$2" backup was_active=0
    shift 2
    if systemctl is-active --quiet xray; then was_active=1; fi
    backup="$(mktemp -d "$CONFIG_DIR/.change-backup.XXXXXX")" || fail '无法创建配置备份，未修改。'
    if ! backup_state "$backup"; then
        rm -rf -- "$backup"
        fail '备份节点配置失败，未修改。'
    fi
    if ! "$@"; then
        PORT="$old_port"
        restore_state "$backup" "$was_active" || fail "恢复旧配置或服务失败，备份保留在 $backup。"
        rm -rf -- "$backup"
        fail '写入修改失败，已恢复原配置。'
    fi
    commit_change "$backup" "$old_port" "$description" "$was_active"
}

transport_pending() { [[ -e "$CONFIG_DIR/.transport-pending" || -L "$CONFIG_DIR/.transport-pending" ]]; }

transport_pending_message() {
    warn "传输切换正在执行或上次未完成；待任务结束后可运行 $(cmd_name) transport recover 恢复。" >&2
}

transport_snapshot_owned() (
    local dir="$1" file
    [[ -d "$dir" && ! -L "$dir" && "$(stat -c '%u:%a' -- "$dir")" == "$EUID:700" ]] || return 1
    shopt -s nullglob dotglob
    for file in "$dir"/*; do
        case "${file##*/}" in config.json|.vless-reality-owned|link.txt|transport.json|marker.next|transport-state.json) ;; *) return 1 ;; esac
        [[ -f "$file" && ! -L "$file" && "$(stat -c %u -- "$file")" == "$EUID" ]] || return 1
    done
    [[ -f "$dir/config.json" && -f "$dir/.vless-reality-owned" && -f "$dir/transport-state.json" ]] || return 1
    jq -e '.schema=="vless-reality-transport-1"' "$dir/transport-state.json" >/dev/null 2>&1
)

transport_digest() {
    local sum
    [[ -f "$1" && ! -L "$1" ]] || return 1
    sum="$(sha256sum -- "$1")" || return 1
    printf '%s' "${sum%% *}"
}

transport_record() {
    local dir="$1" active="$2" next_marker="$3" old_cfg new_cfg old_marker new_marker
    old_cfg="$(transport_digest "$dir/config.json")" && new_cfg="$(transport_digest "$dir/transport.json")" \
        && old_marker="$(transport_digest "$dir/.vless-reality-owned")" && new_marker="$(transport_digest "$next_marker")" || return 1
    jq -n --arg old_cfg "$old_cfg" --arg new_cfg "$new_cfg" --arg old_marker "$old_marker" --arg new_marker "$new_marker" --argjson active "$active" \
        '{schema:"vless-reality-transport-1",old_cfg:$old_cfg,new_cfg:$new_cfg,old_marker:$old_marker,new_marker:$new_marker,active:$active}' \
        > "$dir/transport-state.json"
}

transport_link_safe() {
    if [[ -e "$LINK_FILE" || -L "$LINK_FILE" ]]; then
        [[ -f "$LINK_FILE" && ! -L "$LINK_FILE" && "$(stat -c '%u:%a' "$LINK_FILE")" == "$EUID:600" ]] || return 1
    fi
}

transport_restore_file() (
    local source="$1" destination="$2" prefix="$3" tmp
    if cmp -s -- "$source" "$destination"; then return 0; fi
    tmp="$(mktemp "$prefix.XXXXXX")" || return 1
    trap 'rm -f -- "$tmp"' EXIT
    cp -aT -- "$source" "$tmp" && mv -fT -- "$tmp" "$destination"
)

transport_discard_snapshot() {
    local pending="$CONFIG_DIR/.transport-pending" retired
    retired="$(mktemp -d "$CONFIG_DIR/.change-backup.XXXXXX")" || return 1
    if ! mv -fT -- "$pending" "$retired"; then rmdir -- "$retired"; return 1; fi
    if ! sync -- "$CONFIG_DIR" || ! rm -rf -- "$retired"; then
        warn "传输记录清理未完成；可检查私有备份 $retired。" >&2
        return 1
    fi
}

transport_retire_snapshot() {
    # 配置、记录和链接可能分属不同文件系统。持久化最终结果后才移走恢复指针。
    sync -- "$CONFIG" "$MARKER" || return 1
    if [[ -f "$LINK_FILE" ]]; then sync -- "$LINK_FILE" || return 1; fi
    sync -- "$CONFIG_DIR" "${LINK_FILE%/*}" || return 1
    transport_discard_snapshot
}

transport_rollback() {
    local dir="$CONFIG_DIR/.transport-pending" record old_cfg new_cfg old_marker new_marker active actual_cfg actual_marker
    transport_snapshot_owned "$dir" && transport_link_safe || return 1
    record="$(jq -er 'def digest: type=="string" and length==64 and test("^[0-9a-f]{64}$");
        select(all([.old_cfg,.new_cfg,.old_marker,.new_marker][]; digest) and (.active==0 or .active==1)) |
        [.old_cfg,.new_cfg,.old_marker,.new_marker,.active] | @tsv' "$dir/transport-state.json")" || return 1
    read -r old_cfg new_cfg old_marker new_marker active <<< "$record"
    actual_cfg="$(transport_digest "$CONFIG")" && actual_marker="$(transport_digest "$MARKER")" || return 1
    if [[ "$actual_cfg" != "$old_cfg" && "$actual_cfg" != "$new_cfg" ]] || [[ "$actual_marker" != "$old_marker" && "$actual_marker" != "$new_marker" ]]; then
        warn '当前配置或安装记录在切换之外被修改，已保留备份供人工检查。' >&2
        return 1
    fi
    [[ "$(transport_digest "$dir/config.json")" == "$old_cfg" && "$(transport_digest "$dir/.vless-reality-owned")" == "$old_marker" ]] || return 1
    transport_restore_file "$dir/config.json" "$CONFIG" "$CONFIG_DIR/.config.json" || return 1
    transport_restore_file "$dir/.vless-reality-owned" "$MARKER" "$CONFIG_DIR/.marker" || return 1
    if [[ -f "$dir/link.txt" ]]; then
        transport_restore_file "$dir/link.txt" "$LINK_FILE" "$LINK_FILE" || return 1
    else
        rm -f -- "$LINK_FILE" || return 1
    fi
    if (( active )) || systemctl is-active --quiet xray; then
        if ! systemctl restart xray || ! wait_service 10; then return 1; fi
    fi
    transport_retire_snapshot
}

transport_recover() (
    need_root; self_operation_lock allow-transport-pending
    if ! transport_pending; then say '没有待恢复的传输切换。'; return 0; fi
    load_metadata
    transport_rollback || fail '未能完成恢复。请查看后台任务日志并保留尚未清理的备份。'
    ok '已恢复切换前的传输、配置和链接。'
)

transport_apply() (
    need_root; self_operation_lock; load_metadata
    [[ $# == 1 ]] || fail '用法：transport [status|tcp|xhttp]'
    local target="$1" current path previous_path="$XHTTP_PATH" backup='' candidate marker_next pending="$CONFIG_DIR/.transport-pending"
    local was_active=0 armed=0 rc probe_rc=0
    case "$target" in tcp|xhttp) ;; *) fail '传输只能选择 tcp 或 xhttp。' ;; esac
    jq -e "$TRANSPORT_JQ"' (.inbounds|length)==1 and (.inbounds[0] |
        .protocol=="vless" and managed_transport)' "$CONFIG" >/dev/null || fail '当前配置不是本脚本支持的 TCP + Vision 或 XHTTP 节点。'
    current="$(config_transport)" || fail '无法识别当前传输。'
    if [[ "$target" == "$current" ]]; then ok "当前传输已是 $current。"; return 0; fi
    transport_link_safe || fail '节点链接文件的归属或权限异常。'
    if systemctl is-active --quiet xray; then was_active=1; fi
    path="$XHTTP_PATH"
    if [[ "$current" == xhttp ]]; then
        path="$(config_xhttp_path)" || fail '无法保留当前 XHTTP Path。'
    elif [[ -z "$path" ]]; then
        path="$(openssl rand -hex 12)" || fail '无法生成 XHTTP 路径。'
        [[ "$path" =~ ^[0-9a-f]{24}$ ]] || fail '随机路径生成失败。'
        path="/$path"
    fi

    trap 'rc=$?; trap - EXIT; trap "" HUP INT TERM
        if (( armed )) && transport_pending; then
            if ! transport_rollback; then
                warn "自动恢复未完成，请运行 $(cmd_name) transport recover 检查。" >&2; exit 1
            fi
            warn "已恢复原传输、配置和链接。" >&2
        fi
        if [[ -n "$backup" ]] && ! rm -rf -- "$backup"; then
            warn "无法清理传输切换备份：$backup。请用 transport status 确认当前传输。" >&2; exit 1
        fi
        exit "$rc"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM

    backup="$(mktemp -d "$CONFIG_DIR/.change-backup.XXXXXX")" || fail '无法备份节点配置。'
    if [[ -L "$CONFIG" ]] || ! backup_state "$backup"; then fail '无法备份节点配置。'; fi
    if [[ -f "$LINK_FILE" ]]; then cp -a -- "$LINK_FILE" "$backup/link.txt" || fail '无法备份节点链接。'; fi
    # Xray 根据后缀识别配置类型，暂存文件也必须使用 .json。
    candidate="$backup/transport.json"
    if ! jq --arg network "$target" --arg path "$path" '.inbounds[0] |= (
        .streamSettings.network=$network |
        if $network=="xhttp" then
            .streamSettings.xhttpSettings={path:$path,mode:"auto"} | del(.settings.clients[].flow)
        else
            del(.streamSettings.xhttpSettings) | .settings.clients[].flow="xtls-rprx-vision"
        end)' "$CONFIG" > "$candidate" \
        || ! config_ok "$candidate" || ! chown root:xray "$candidate" || ! chmod 640 "$candidate"; then
        fail '当前 Xray 未接受目标传输配置。请检查核心版本和配置权限。'
    fi
    marker_next="$backup/.vless-reality-owned"
    if [[ "$path" != "$previous_path" ]]; then
        XHTTP_PATH="$path"
        marker_next="$backup/marker.next"
        write_marker "$marker_next" || fail '无法暂存 XHTTP Path。'
    fi
    transport_record "$backup" "$was_active" "$marker_next" || fail '无法记录传输切换进度。'
    sync -- "$backup"/* "$backup/.vless-reality-owned" "$backup" || fail '无法持久化恢复备份。'
    # shellcheck disable=SC2034 # EXIT trap 检查是否已发布恢复记录。
    armed=1
    if ! mv -T -- "$backup" "$pending" || ! sync -- "$CONFIG_DIR"; then fail '无法发布恢复记录。'; fi
    mv -fT -- "$pending/transport.json" "$CONFIG" || fail '无法发布节点配置。'
    if [[ -f "$pending/marker.next" ]]; then
        mv -fT -- "$pending/marker.next" "$MARKER" || fail '无法保存 XHTTP Path。'
    fi
    if (( was_active )); then
        systemctl restart xray || fail '切换后 Xray 启动失败。'
        wait_service 10 || fail '切换后 Xray 未正常监听。'
        if [[ "$NODE_MODE" == self ]]; then
            self_http_check "$SNI" 127.0.0.1 "$PORT" || fail '切换后 HTTPS 回落未通过。'
        fi
        self_client_probe "$SNI" 127.0.0.1 "$PORT" switch || probe_rc=$?
        case "$probe_rc" in
            0) ;;
            2) fail '切换后临时验证客户端未能正常启动或退出异常。' ;;
            3) fail '代理与本机直连都无法访问测试站点，无法验证新传输。' ;;
            *) fail '测试站点本机直连可达，但经新传输的实际代理请求未通过。' ;;
        esac
    fi
    show_node >/dev/null || fail '无法更新导入链接。'
    if [[ "$NODE_MODE" == self ]] && self_exists; then
        rm -f -- "$SELF_DIR/network-check.json" || fail '无法清除旧传输的网络检查记录。'
    fi
    transport_retire_snapshot || fail '无法完成传输切换记录的收尾。'
    ok "已切换为 $target，导入链接已更新。"
    if (( ! was_active )); then warn 'Xray 原为停止状态。配置已验证，实际连接需在启动后检查。'; fi
)

NODE_JOB_NOTE='此操作将重启 Xray；如果 SSH 经过此节点，连接可能中断。后台任务会继续执行，并在失败时自动回滚。建议使用 VPS 直连 SSH 或服务商控制台。'
# 会重启 Xray 的修改都放进临时 systemd 任务：前台只负责输入、预检和结束后的结果核对；
# 即使 SSH 经过本节点并在重启时断开，后台任务仍会完成验证、提交或回滚。
run_node_job() {
    local unit="$1" note="$2" script_path
    shift 2
    # 传输切换的恢复任务本身用于处理未完成记录，其余任务须等待恢复完成。
    if transport_pending && [[ "$1" != __transport-recover ]]; then transport_pending_message; return 3; fi
    if [[ "$1" != __transport-recover && "$1" != __self-domain-handoff ]]; then
        handoff_guard '修改节点'
        panel_running_guard
    fi
    need_command systemd-run
    script_path="$(readlink -f -- "$SCRIPT_PATH")" || fail '无法找到当前管理脚本。'
    [[ -f "$script_path" && -r "$script_path" ]] || fail '当前管理脚本不是可读取的普通文件。'
    warn "$note"
    say "后台任务：$unit；连接中断后重连，可运行 $(cmd_name) status 查看结果，或用 journalctl -u $unit 查看任务日志。"
    systemd-run --quiet --wait --collect --unit="$unit" --property="SyslogIdentifier=$unit" \
        /bin/bash "$script_path" "$@"
}
# 用法：run_node_job ... || node_job_failed 任务名 "$?"。状态 3 表示传输切换未完成，提示已显示，原样返回。
node_job_failed() {
    [[ "${2:-1}" != 3 ]] || exit 3
    fail "后台任务未成功完成；任务会在失败时自动恢复原状态，请查看 journalctl -u $1 确认结果。"
}

transport_command() {
    need_root
    [[ $# -le 1 ]] || fail '用法：transport [status|tcp|xhttp|recover]'
    local action="${1:-}" current='' unit=vless-reality-transport job=()
    if transport_pending && [[ "$action" != recover ]]; then
        transport_pending_message
        if [[ -n "$action" || ! -t 0 ]]; then return 3; fi
        read -r -p '请输入 recover 恢复切换前的配置，或回车返回：' action || return 0
        [[ "$action" == recover ]] || return 0
    fi
    if [[ -z "$action" || "$action" == status ]]; then
        load_metadata
        current="$(config_transport)" || fail '无法识别当前传输。'
        if [[ "$current" == tcp ]]; then say '当前传输：TCP + REALITY + Vision';
        else
            local path
            path="$(config_xhttp_path)" || fail '无法读取 XHTTP 路径。'
            say "当前传输：XHTTP + REALITY（auto，路径 $path）"
        fi
        if [[ "$action" == status || ! -t 0 ]]; then return 0; fi
        handoff_guard '切换节点传输'
        panel_running_guard
        read -r -p '切换传输 [tcp / xhttp / 回车取消]：' action || return 0
        [[ -n "$action" ]] || return 0
    fi
    case "$action" in
        tcp|xhttp) job=(__transport-apply "$action") ;;
        recover) job=(__transport-recover) ;;
        *) fail '用法：transport [status|tcp|xhttp|recover]' ;;
    esac
    run_node_job "$unit" '切换或恢复运行中的节点可能重启 Xray；如果 SSH 经过此节点，连接可能中断。后台任务会继续执行，并在失败时自动恢复。' \
        "${job[@]}" || fail "传输任务失败，请查看 journalctl -u $unit。"
    if [[ "$action" == recover ]]; then ok '传输恢复任务已结束。'; return 0; fi
    [[ "$(config_transport)" == "$action" ]] || fail '任务已结束，但当前传输已改变，请查看状态。'
    show_node
}

tfo_apply() {
    need_root
    self_operation_lock
    [[ $# -eq 1 ]] || fail "用法：$(cmd_name) tfo [on|off]"
    load_metadata
    need_command sysctl
    local action="${1:-}" backup old_kernel was_active=0 changed=1 old_foreign=0 rollback_ok=1
    case "$action" in
        on)
            if config_tfo_enabled && kernel_tfo_server && tfo_sysctl_is_ours; then
                ok 'TCP Fast Open 已开启。'
                return 0
            fi
            ;;
        off)
            if ! config_tfo_enabled && ! tfo_sysctl_is_ours; then ok 'TCP Fast Open 已关闭。'; return 0; fi
            ;;
        *) fail "用法：$(cmd_name) tfo [on|off]" ;;
    esac
    old_kernel="$(kernel_tfo_value)" || fail '无法读取内核 TCP Fast Open 参数。'
    if [[ -e "$TFO_SYSCTL" || -L "$TFO_SYSCTL" ]] && ! tfo_sysctl_is_ours; then old_foreign=1; fi
    backup="$(mktemp -d "$CONFIG_DIR/.change-backup.XXXXXX")" || fail '无法创建配置备份。'
    backup_state "$backup" || fail "备份节点配置失败，备份保留在 $backup。"
    if tfo_sysctl_is_ours; then
        cp -a -- "$TFO_SYSCTL" "$backup/tfo.sysctl" || fail "备份 TFO 设置失败，备份保留在 $backup。"
    fi
    if systemctl is-active --quiet xray; then was_active=1; fi
    if (( was_active )); then
        warn '即将重启 Xray；如果当前 SSH 经过此节点，连接可能中断。请使用 VPS 直连 SSH 操作。'
    fi
    if [[ "$action" == on ]]; then
        enable_kernel_tfo || changed=0
        if (( changed )); then
            edit_config '(.inbounds[] | select(.protocol == "vless") | .streamSettings.sockopt.tcpFastOpen) = true' || changed=0
        fi
    else
        edit_config '(.inbounds[] | select(.protocol == "vless") | .streamSettings.sockopt.tcpFastOpen) = false' || changed=0
        if (( changed )); then disable_kernel_tfo || changed=0; fi
    fi
    if (( changed )) && config_ok \
        && { (( was_active == 0 )) || { systemctl restart xray && wait_service 10; }; } \
        && (show_node >/dev/null); then
        rm -rf -- "$backup"
        if [[ "$action" == on ]]; then
            ok "TCP Fast Open 已开启（内核值 $(kernel_tfo_value)）。"
        else
            ok 'TCP Fast Open 已关闭；本脚本修改的内核设置已恢复。'
        fi
        say '新导入链接已附带 tfo=1（开启时）；请检查客户端是否识别该参数。'
        return 0
    fi
    restore_tfo_snapshot "$backup" "$old_kernel" "$old_foreign" || rollback_ok=0
    restore_state "$backup" "$was_active" || rollback_ok=0
    if (( rollback_ok == 0 )); then
        fail "TFO 修改失败且回滚未完成，备份保留在 $backup；请检查 Xray 服务和内核参数。"
    fi
    rm -rf -- "$backup"
    fail 'TFO 修改或验证失败，已恢复原配置。'
}

tfo_node() {
    need_root
    [[ $# -le 1 ]] || fail "用法：$(cmd_name) tfo [on|off]"
    load_metadata
    handoff_guard '修改节点'
    local action="${1:-}" unit=vless-reality-tfo
    if [[ -z "$action" ]]; then
        if config_tfo_enabled && kernel_tfo_server; then
            say 'TCP Fast Open：已开启'
            [[ -t 0 ]] || return 0
            confirm '是否关闭 TCP Fast Open？[y/N]：' || { say '未修改。'; return 0; }
            action=off
        else
            say 'TCP Fast Open：未开启'
            [[ -t 0 ]] || return 0
            confirm '是否开启 TCP Fast Open？默认关闭 [y/N]：' || { say '未修改。'; return 0; }
            action=on
        fi
    fi
    case "$action" in on|off) ;; *) fail "用法：$(cmd_name) tfo [on|off]" ;; esac
    if run_node_job "$unit" "$NODE_JOB_NOTE" __tfo-apply "$action"; then
        if [[ "$action" == on ]] && config_tfo_enabled && kernel_tfo_server; then
            ok 'TCP Fast Open 已开启。'
        elif [[ "$action" == off ]] && ! config_tfo_enabled && ! tfo_sysctl_is_ours; then
            ok 'TCP Fast Open 已关闭。'
        else
            fail "后台任务已结束，但 TFO 状态未达到预期；请查看 journalctl -u $unit。"
        fi
        show_node
    else
        fail "TFO 后台任务失败；请查看 journalctl -u $unit。"
    fi
}

vlessenc_apply() {
    need_root
    self_operation_lock
    [[ $# -ge 1 && $# -le 2 ]] || fail '用法：vlessenc on [native|xorpub|random] 或 vlessenc off'
    load_metadata
    local action="$1" mode="${2:-}" current_mode='' backup was_active=0 old_port="$PORT" server_enc pair=()
    case "$action" in on|off) ;; *) fail '用法：vlessenc on [native|xorpub|random] 或 vlessenc off' ;; esac
    [[ "$action" == on || -z "$mode" ]] || fail '关闭加密时无需指定模式。'
    server_enc="$(config_decryption)" \
        || fail '无法读取服务端 VLESS Encryption 状态。'
    current_mode="$(vlessenc_pair_mode "$server_enc" "$CLIENT_ENCRYPTION" || true)"
    if [[ "$action" == on ]]; then
        mode="${mode:-${current_mode:-native}}"
        valid_vlessenc_mode "$mode" || fail '模式只能是 native、xorpub 或 random。'
    fi
    if [[ "$action" == on && "$current_mode" == "$mode" ]]; then
        ok "VLESS Encryption 已开启（$mode）。"; return 0
    fi
    if [[ "$action" == off && "$server_enc" == none && "$CLIENT_ENCRYPTION" == none ]]; then
        ok 'VLESS Encryption 已关闭。'; return 0
    fi
    if [[ "$action" == on ]]; then
        mapfile -t pair < <(generate_vless_encryption_pair "$mode")
        (( ${#pair[@]} == 2 )) || fail 'Xray 无法生成 VLESS Encryption 配对参数。'
        VLESS_DECRYPTION="${pair[0]}"
        CLIENT_ENCRYPTION="${pair[1]}"
    else
        VLESS_DECRYPTION=none
        CLIENT_ENCRYPTION=none
    fi
    backup="$(mktemp -d "$CONFIG_DIR/.change-backup.XXXXXX")" || fail '无法创建配置备份。'
    backup_state "$backup" || fail "备份节点配置失败，备份保留在 $backup。"
    if systemctl is-active --quiet xray; then was_active=1; fi
    if ! edit_config_private \
        '($credentials | split("\n")) as $secret | (.inbounds[] | select(.protocol == "vless") | .settings.decryption) = $secret[0]' "$VLESS_DECRYPTION" \
        || ! write_marker; then
        restore_state "$backup" "$was_active" || fail "恢复旧配置失败，备份保留在 $backup。"
        rm -rf -- "$backup"
        fail '写入 VLESS Encryption 配置失败，已恢复。'
    fi
    if config_ok && { (( was_active == 0 )) || { systemctl restart xray && wait_service 10; }; } \
        && (show_node >/dev/null); then
        rm -rf -- "$backup"
        if [[ "$action" == on ]]; then ok "VLESS Encryption 已开启（$mode）。"; else ok 'VLESS Encryption 已关闭。'; fi
        return 0
    fi
    PORT="$old_port"
    restore_state "$backup" "$was_active" || fail "VLESS Encryption 修改失败，回滚未完成；备份保留在 $backup。"
    rm -rf -- "$backup"
    fail 'VLESS Encryption 修改失败，已恢复原配置。'
}
vlessenc_node() {
    need_root
    [[ $# -le 2 ]] || fail "用法：$(cmd_name) vlessenc on [native|xorpub|random] 或 vlessenc off"
    load_metadata
    handoff_guard '修改节点'
    local action="${1:-}" mode="${2:-}" current_mode='' answer server_enc unit='vless-reality-enc'
    server_enc="$(config_decryption)" \
        || fail '无法读取服务端 VLESS Encryption 状态。'
    current_mode="$(vlessenc_pair_mode "$server_enc" "$CLIENT_ENCRYPTION" || true)"
    if [[ -z "$action" ]]; then
        if [[ -n "$current_mode" ]]; then
            say "VLESS Encryption：已开启（$current_mode）"
            [[ -t 0 ]] || return 0
            show_vlessenc_modes
            read -r -p '输入新模式切换；输入 off 关闭；直接回车不修改：' answer || fail '已取消输入。'
            [[ -n "$answer" ]] || { say '未修改。'; return 0; }
            if [[ "$answer" == off ]]; then action=off; else action=on; mode="$answer"; fi
        else
            say 'VLESS Encryption：未开启'
            [[ -t 0 ]] || return 0
            confirm '是否开启 VLESS Encryption？默认关闭 [y/N]：' || { say '未修改。'; return 0; }
            action=on
            show_vlessenc_modes
            read -r -p '选择模式（直接回车使用 native）：' answer || fail '已取消输入。'
            mode="${answer:-native}"
        fi
    fi
    case "$action" in on|off) ;; *) fail "用法：$(cmd_name) vlessenc on [native|xorpub|random] 或 vlessenc off" ;; esac
    if [[ "$action" == on ]]; then
        mode="${mode:-${current_mode:-native}}"
        valid_vlessenc_mode "$mode" || fail '模式只能是 native、xorpub 或 random。'
        if [[ "$mode" == "$current_mode" ]]; then ok "VLESS Encryption 已开启（$mode）。"; return 0; fi
    elif [[ -n "$mode" ]]; then
        fail '关闭加密时无需指定模式。'
    elif [[ "$server_enc" == none && "$CLIENT_ENCRYPTION" == none ]]; then
        ok 'VLESS Encryption 已关闭。'; return 0
    fi
    run_node_job "$unit" "切换 VLESS Encryption 后旧客户端链接会失效。$NODE_JOB_NOTE" __vlessenc-apply "$action" "$mode" \
        || fail "VLESS Encryption 后台任务失败；请查看 journalctl -u $unit。"
    load_metadata
    server_enc="$(config_decryption)"
    if [[ "$action" == on && "$(vlessenc_pair_mode "$server_enc" "$CLIENT_ENCRYPTION" || true)" == "$mode" ]] \
        || [[ "$action" == off && "$server_enc" == none && "$CLIENT_ENCRYPTION" == none ]]; then
        show_node
    else
        fail "后台任务已结束，但加密状态未达到预期；请查看 journalctl -u $unit。"
    fi
}

# 端口与伪装域名的输入解析和校验：前台命令（预检）与后台任务（提交前复核）共用。
# 参数为空时交互读取；结果写入 NEW_PORT / NEW_SNI。
read_new_port() {
    local raw="${1:-}"
    [[ "$NODE_MODE" != self ]] || fail '自有域名模式固定使用 TCP 443；端口修改只适用于普通模式。'
    if [[ -z "$raw" ]]; then
        [[ -t 0 ]] || fail '非交互运行时请指定新端口。'
        read -r -p "当前端口 $PORT，请输入新端口：" raw || fail '已取消输入。'
    fi
    valid_port "$raw" || fail '端口必须是 1–65535 的数字。'
    NEW_PORT="$((10#$raw))"
    (( NEW_PORT != PORT )) || fail '新端口与当前端口相同。'
    port_free "$NEW_PORT" || fail "本机 TCP $NEW_PORT 已被占用。"
}
# 返回 1 表示自动优选结果与当前域名相同，无需修改（已提示）。
read_new_sni() {
    local new="${1:-}" old_sni="$SNI"
    if [[ -z "$new" ]]; then
        [[ -t 0 ]] || fail '非交互运行时请指定新伪装域名。'
        read -r -p "当前 SNI $SNI，请输入新域名（回车自动优选）：" new || fail '已取消输入。'
        new="${new:-auto}"
    fi
    new="${new,,}"
    if [[ "$new" == auto ]]; then
        select_fastest_sni || fail '候选域名均不可用，请手动指定伪装域名。'
        new="$SNI"
        SNI="$old_sni"
        if [[ "$new" == "$SNI" ]]; then ok "当前域名 $SNI 已是本次测试的最优选项，无需修改。"; return 1; fi
    else
        valid_host "$new" || fail '伪装域名格式不正确。'
        [[ "$new" != "$SNI" ]] || fail '新域名与当前域名相同。'
        target_tls_ok "$new" || fail "$new:443 未通过 TLS 1.3 与证书校验。"
    fi
    NEW_SNI="$new"
}

change_port() {
    need_root
    self_operation_lock
    [[ $# -le 1 ]] || fail "用法：$(cmd_name) port [新端口]"
    load_metadata
    local old_port="$PORT"
    read_new_port "${1:-}"
    PORT="$NEW_PORT"
    node_change "$old_port" "端口已改为 TCP $PORT；请放行新端口，确认可用后再关闭旧端口 $old_port。" edit_port_config
}
edit_port_config() {
    edit_config --argjson port "$PORT" '(.inbounds[] | select(.protocol == "vless") | .port) = $port' && write_marker
}

change_sni() {
    need_root
    [[ $# -le 1 ]] || fail "用法：$(cmd_name) sni [新域名]"
    load_metadata
    if [[ "$NODE_MODE" == self ]]; then change_self_domain "$@"; return; fi
    self_operation_lock
    load_metadata
    read_new_sni "${1:-}" || return 0
    SNI="$NEW_SNI"
    node_change "$PORT" "REALITY 伪装域名已改为 $SNI。" edit_sni_config
}
edit_sni_config() {
    edit_config --arg sni "$SNI" \
        '(.inbounds[] | select(.protocol == "vless") | .streamSettings.realitySettings.target) = ($sni + ":443") |
         (.inbounds[] | select(.protocol == "vless") | .streamSettings.realitySettings.serverNames) = [$sni]' \
        && write_marker
}

change_uuid() {
    need_root
    self_operation_lock
    load_metadata
    local new old
    old="$(config_uuid)" || fail '无法从配置读取旧 UUID。'
    new="$($XRAY_BIN uuid)" || fail '无法生成新 UUID。'
    [[ "$new" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ && "$new" != "$old" ]] || fail '生成的 UUID 无效。'
    node_change "$PORT" 'UUID 已重新生成，旧链接立即失效。' edit_config_private \
        '($credentials | split("\n")) as $secret | (.inbounds[] | select(.protocol == "vless") | .settings.clients[] | select(.id == $secret[1]) | .id) = $secret[0]' "$new" "$old"
}

rotate_keys() {
    need_root
    self_operation_lock
    load_metadata
    local key_lines
    mapfile -t key_lines < <(generate_reality_keys)
    (( ${#key_lines[@]} == 2 )) || fail 'REALITY 密钥生成失败。'
    PUBLIC_KEY="${key_lines[1]}"
    SHORT_ID="$(openssl rand -hex 8)"
    node_change "$PORT" 'REALITY 密钥和 Short ID 已轮换，旧链接立即失效。' edit_keys_config "${key_lines[0]}"
}
edit_keys_config() {
    edit_config_private \
        '($credentials | split("\n")) as $secret | (.inbounds[] | select(.protocol == "vless") | .streamSettings.realitySettings.privateKey) = $secret[0] |
         (.inbounds[] | select(.protocol == "vless") | .streamSettings.realitySettings.shortIds) = [$secret[1]]' "$1" "$SHORT_ID" \
        && write_marker
}

# 以下前台命令：在当前终端完成输入与预检，再由 run_node_job 在后台提交（含重启和回滚），
# 结束后按实际配置核对结果。__*-apply 内部命令直接调用上面的事务函数。
port_node() {
    need_root
    [[ $# -le 1 ]] || fail "用法：$(cmd_name) port [新端口]"
    load_metadata
    handoff_guard '修改节点'
    panel_running_guard
    local port old_port="$PORT" unit=vless-reality-port
    read_new_port "${1:-}"
    port="$NEW_PORT"
    run_node_job "$unit" "$NODE_JOB_NOTE" __port-apply "$port" || node_job_failed "$unit" "$?"
    load_metadata
    [[ "$PORT" == "$port" ]] || fail "后台任务已结束，但端口不是 TCP $port；请查看 journalctl -u $unit。"
    show_node
    ok "端口已改为 TCP $port；请放行新端口，确认可用后再关闭旧端口 $old_port。"
}
sni_node() {
    need_root
    [[ $# -le 1 ]] || fail "用法：$(cmd_name) sni [新域名|auto]"
    load_metadata
    if [[ "$NODE_MODE" == self ]]; then change_self_domain "$@"; return; fi
    handoff_guard '修改节点'
    panel_running_guard
    local new unit=vless-reality-sni
    # 自动优选在前台测速并显示结果，后台任务只提交已选定的域名。
    read_new_sni "${1:-}" || return 0
    new="$NEW_SNI"
    run_node_job "$unit" "$NODE_JOB_NOTE" __sni-apply "$new" || node_job_failed "$unit" "$?"
    load_metadata
    [[ "$SNI" == "$new" ]] || fail "后台任务已结束，但伪装域名不是 $new；请查看 journalctl -u $unit。"
    show_node
    ok "REALITY 伪装域名已改为 $SNI。"
}
uuid_node() {
    need_root
    load_metadata
    handoff_guard '修改节点'
    local old unit=vless-reality-uuid
    old="$(config_uuid)" || fail '无法从配置读取当前 UUID。'
    run_node_job "$unit" "$NODE_JOB_NOTE" __uuid-apply || node_job_failed "$unit" "$?"
    [[ "$(config_uuid)" != "$old" ]] || fail "后台任务已结束，但 UUID 未改变；请查看 journalctl -u $unit。"
    show_node
    ok 'UUID 已重新生成，旧链接立即失效。'
}
rotate_keys_node() {
    need_root
    load_metadata
    handoff_guard '修改节点'
    local old="$PUBLIC_KEY" unit=vless-reality-keys
    run_node_job "$unit" "$NODE_JOB_NOTE" __keys-apply || node_job_failed "$unit" "$?"
    load_metadata
    [[ "$PUBLIC_KEY" != "$old" ]] || fail "后台任务已结束，但 REALITY 密钥未改变；请查看 journalctl -u $unit。"
    show_node
    ok 'REALITY 密钥和 Short ID 已轮换，旧链接立即失效。'
}
update_node() {
    need_root
    [[ $# -le 1 ]] || fail "用法：$(cmd_name) update [版本，如 v26.1.18]"
    load_metadata
    handoff_guard '修改节点'
    panel_running_guard
    local before after target='' unit=vless-reality-update
    before="$(installed_version)"
    if [[ -n "${1:-}" && "$1" != latest ]]; then
        target="$(normalize_xray_version "$1")" || fail '版本号格式应为 v26.1.18 或 26.1.18。'
        if [[ "${target#v}" == "$before" ]]; then ok "当前已是 Xray $before。"; return 0; fi
        if [[ "$before" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] && dpkg --compare-versions "${target#v}" lt "$before"; then
            warn "将从 $before 回退到 ${target#v}。替换前会先用目标版本校验当前配置；不兼容（如该版本不支持 XHTTP 或 VLESS Encryption）时不会替换。"
            if [[ -t 0 ]]; then confirm '确认回退？[y/N]：' || { say '已取消。'; return 0; }; fi
        fi
    fi
    run_node_job "$unit" '升级会替换 Xray 程序并重启服务；如果 SSH 经过此节点，连接可能中断。后台任务会继续执行，失败时自动恢复旧版本。' \
        __update-apply ${target:+"$target"} || node_job_failed "$unit" "$?"
    after="$(installed_version)"
    if [[ -n "$target" ]]; then
        [[ "$after" == "${target#v}" ]] || fail "后台任务已结束，但 Xray 版本是 ${after:-未知}，不是 ${target#v}；请查看 journalctl -u $unit。"
        ok "Xray 已从 ${before:-未知版本} 切换到 $after。"
    elif [[ "$after" != "$before" ]]; then
        ok "Xray 已从 ${before:-未知版本} 升级到 ${after:-未知版本}。"
    else
        ok "Xray 版本未变化：${after:-未知}（已是官方最新稳定版，或高于官方稳定版而未降级）。"
    fi
}
# 菜单入口：回车保持原行为（升级到最新稳定版），也可输入版本号回退。命令行 update 不提示。
update_menu() {
    need_root
    load_metadata
    handoff_guard '修改节点'
    panel_running_guard
    local answer
    say "当前 Xray 版本：$(installed_version || true)"
    say '可用版本见 https://github.com/XTLS/Xray-core/releases（只接受正式稳定版）。'
    read -r -p '输入要安装的版本号（如 v26.1.18）；直接回车升级到最新稳定版：' answer || return 0
    update_node ${answer:+"$answer"}
}

# 更新管理脚本本身：下载 main 分支脚本，校验后原子替换。不重启 Xray，不修改节点配置或链接。
# 用重命名替换，正在运行的旧进程继续读取原文件，不受影响。
script_version_of() {
    local version
    version="$(sed -n "s/^SCRIPT_VERSION='\([0-9][0-9]*[.][0-9][0-9]*[.][0-9][0-9]*\)'\$/\1/p" "$1" | sed -n 1p)" || return 1
    [[ -n "$version" ]] || return 1
    printf '%s' "$version"
}
manager_update() (
    need_root
    [[ $# == 0 ]] || fail "用法：$(cmd_name) self-update"
    need_command curl
    [[ -f "$MANAGER" && ! -L "$MANAGER" ]] || fail "未找到管理脚本 $MANAGER；请按 README 重新下载。"
    grep -qF -- "$MANAGER_TAG" "$MANAGER" || fail "$MANAGER 不是本项目的管理脚本，未修改。"
    # 替换脚本不触碰节点；传输切换未完成时也允许更新，以便取得可能的修复。
    self_operation_lock allow-transport-pending
    local tmp current remote
    current="$(script_version_of "$MANAGER")" || fail '无法读取当前管理脚本的版本号。'
    tmp="$(mktemp "${MANAGER%/*}/.vless-reality-setup.XXXXXX")" || fail '无法创建临时文件。'
    trap 'rm -f -- "$tmp"' EXIT
    say '正在下载 main 分支的管理脚本…'
    curl -fsSL --proto '=https' --tlsv1.2 --retry 2 --connect-timeout 10 --max-time 60 -o "$tmp" "$MANAGER_URL" \
        || fail '下载管理脚本失败；原脚本未修改。'
    bash -n "$tmp" 2>/dev/null || fail '下载内容未通过语法检查；原脚本未修改。'
    grep -qF -- "$MANAGER_TAG" "$tmp" || fail '下载内容不是本项目的管理脚本；原脚本未修改。'
    remote="$(script_version_of "$tmp")" || fail '下载内容缺少有效版本号；原脚本未修改。'
    if cmp -s -- "$tmp" "$MANAGER"; then ok "管理脚本已是最新：v$current。"; return 0; fi
    if dpkg --compare-versions "$remote" lt "$current"; then
        fail "main 分支版本 v$remote 低于当前 v$current（当前脚本可能来自测试分支）；未降级。"
    fi
    timeout 20 bash "$tmp" help >/dev/null 2>&1 || fail '新脚本无法正常启动；原脚本未修改。'
    if ! chmod 700 "$tmp" || ! mv -f -- "$tmp" "$MANAGER"; then fail '替换管理脚本失败；原脚本未修改。'; fi
    if [[ "$remote" == "$current" ]]; then ok "管理脚本已更新（版本号仍为 v$remote，内容有修订）。"
    else ok "管理脚本已从 v$current 更新到 v$remote。"; fi
    say 'Xray 未重启，节点配置、链接和证书均未改变。'
)

rename_node() {
    need_root
    self_operation_lock
    [[ $# -le 1 ]] || fail "用法：$(cmd_name) rename [新名称]"
    load_metadata
    handoff_guard '修改本脚本的链接'
    local new="${1:-}"
    if [[ -z "$new" ]]; then
        [[ -t 0 ]] || fail '非交互运行时请指定新名称。'
        read -r -p "当前名称 $NODE_NAME，请输入新名称：" new || fail '已取消输入。'
    fi
    valid_node_name "$new" || fail '名称不能为空、不能超过 64 个字符或包含换行。'
    NODE_NAME="$new"
    write_marker
    ok '节点名称已修改，无需重启服务。'
    show_node
}

# 地址切换只提交安装记录和客户端链接，不修改 Xray/Nginx 或重启服务。
commit_address_change() (
    local mode="$1" domain="$2" ip="$3" backup committed=0 had_link=0 rc
    [[ -f "$MARKER" && ! -L "$MARKER" && ! -L "$LINK_FILE" ]] || fail '安装记录或链接文件归属异常，未修改。'
    [[ ! -e "$LINK_FILE" || -f "$LINK_FILE" ]] || fail '节点链接不是普通文件，未修改。'
    backup="$(mktemp -d "$CONFIG_DIR/.change-backup.XXXXXX")" || fail '无法备份地址设置。'
    if ! cp -a -- "$MARKER" "$backup/.vless-reality-owned"; then rm -rf -- "$backup"; fail '备份安装记录失败。'; fi
    if [[ -f "$LINK_FILE" ]]; then
        if ! cp -a -- "$LINK_FILE" "$backup/link.txt"; then rm -rf -- "$backup"; fail '备份节点链接失败。'; fi
        # shellcheck disable=SC2034 # EXIT trap 决定是否恢复旧链接。
        had_link=1
    fi
    trap 'rc=$?; trap - EXIT
        if (( ! committed )); then
            if ! mv -f -- "$backup/.vless-reality-owned" "$MARKER"; then warn "地址设置回滚失败，保留备份：$backup" >&2; exit 1; fi
            if (( had_link )); then
                if ! mv -f -- "$backup/link.txt" "$LINK_FILE"; then warn "链接回滚失败，保留备份：$backup" >&2; exit 1; fi
            elif ! rm -f -- "$LINK_FILE"; then warn "链接清理失败，保留备份：$backup" >&2; exit 1; fi
        fi
        rm -rf -- "$backup"; exit "$rc"' EXIT
    ADDR_MODE="$mode"; ADDR_DOMAIN="$domain"; SERVER_IP="$ip"
    if ! write_marker || ! show_node > "$backup/link-output.txt"; then fail '地址设置或链接保存失败，正在恢复原设置。'; fi
    # shellcheck disable=SC2034 # EXIT trap 保持/清理事务。
    committed=1
    ok '客户端连接地址已更新，服务无需重启；请重新导入下面的新链接。'
    cat "$backup/link-output.txt"
)
address_node() (
    need_root
    [[ $# -le 2 ]] || fail "用法：$(cmd_name) addr [ip|domain [连接域名]|refresh]"
    load_metadata
    if [[ "${1:-}" != refresh ]]; then
        handoff_guard "修改本脚本的连接地址和链接（托管中只允许 $(cmd_name) addr refresh 更新记录的公网 IPv4）"
    fi
    local action="${1:-}" domain="${2:-}" answer ip
    if [[ -z "$action" ]]; then
        client_address_status
        say "REALITY SNI：$SNI（切换连接地址不会修改它）"
        [[ -t 0 ]] || return 0
        say '  1. 连接地址改用公网 IP'
        say '  2. 连接地址改用域名'
        say '  3. 刷新公网 IP（保持当前地址模式）'
        say ' 00. 返回'
        while true; do
            read -r -p '请选择 [1-3，回车返回]：' answer || return 0
            case "$answer" in
                1) action=ip; break ;; 2) action=domain; break ;;
                3) refresh_ip; return ;; ''|00|0|q|Q) return 0 ;;
                *) warn '请选择 1、2、3 或回车返回。' ;;
            esac
        done
    fi
    action="${action,,}"
    if [[ "$action" == refresh ]]; then
        [[ -z "$domain" ]] || fail "用法：$(cmd_name) addr refresh"
        refresh_ip; return
    fi
    case "$action" in ip|domain) ;; *) fail "用法：$(cmd_name) addr [ip|domain [连接域名]|refresh]" ;; esac
    [[ "$action" != ip || -z "$domain" ]] || fail 'IP 模式会自动获取本机公网 IPv4，无需另填地址。'
    if [[ "$action" == domain && "$NODE_MODE" == external && -z "$domain" ]]; then
        domain="$ADDR_DOMAIN"
        if [[ -t 0 ]]; then
            read -r -p "自己的连接域名（A 直连 VPS；回车沿用 ${domain:-未设置}；不要填第三方 SNI）：" answer || fail '已取消。'
            domain="${answer:-$domain}"
        fi
        [[ -n "$domain" ]] || fail '普通模式请提供自己的连接域名，例如 addr domain node.example.com。'
    fi
    self_operation_lock
    load_metadata
    ip="$(public_ipv4)" || fail '无法查询本机公网 IPv4，未修改。'
    valid_ipv4 "$ip" || fail '公网 IPv4 格式无效，未修改。'
    if [[ "$action" == domain ]]; then
        domain="${domain,,}"
        if [[ "$NODE_MODE" == self ]]; then
            [[ -z "$domain" || "$domain" == "$SNI" ]] || fail '自有域名模式沿用当前 SNI；更换站点域名请使用 sni 命令。'
            domain="$SNI"
        fi
        valid_host "$domain" || fail '连接域名格式不正确，未修改。'
        ensure_dns_tool
        self_dns_check "$domain" || fail '连接域名未直连当前 VPS，未修改地址设置。'
        [[ "$NODE_MODE" != self ]] || domain=''
    else
        domain="$ADDR_DOMAIN"
        if [[ "$NODE_MODE" == self ]] && ! self_dns_check "$SNI" >/dev/null 2>&1; then
            warn '警告：自有域名 DNS 检查未通过；切换 IP 不会修正 DNS，网站与证书监测仍需维护正确解析。'
        fi
        warn '使用 IP 后，VPS 公网 IP 变化时需要刷新 IP 并重新导入链接；REALITY SNI 保持不变。'
    fi
    commit_address_change "$action" "$domain" "$ip"
)
refresh_ip() (
    need_root; self_operation_lock; load_metadata
    local ip old
    ip="$(public_ipv4)" || fail '无法查询当前公网 IPv4。'
    valid_ipv4 "$ip" || fail '公网 IPv4 格式无效，未修改。'
    # 托管中：客户端链接由面板提供，只更新本脚本记录的公网 IPv4（收回后生成链接时使用）。
    if handoff_active; then
        if [[ "$NODE_MODE" == self ]]; then
            ensure_dns_tool
            self_dns_check "$SNI" >/dev/null 2>&1 || warn "警告：$SNI 的 A 记录尚未指向当前 VPS（$ip），网站证书续期会失败；请先更新 DNS。"
        fi
        if [[ "$ip" == "$SERVER_IP" ]]; then ok "公网 IPv4 未变化：$ip"; return 0; fi
        old="$SERVER_IP"; SERVER_IP="$ip"
        write_marker || fail '无法更新安装记录，未修改。'
        ok "已更新本脚本记录的公网 IPv4：$old → $ip（托管中不生成链接）。"
        say "  请在面板中把这台服务器与节点的连接地址改为 $ip（使用域名时确认其 A 记录已指向 $ip），客户端随后更新订阅。"
        if [[ "$NODE_MODE" == self ]]; then say "  确认 DNS 已按预期修改后，运行 $(cmd_name) security-check --accept-dns 更新 DNS 安全基线。"; fi
        return 0
    fi
    if [[ "$(client_address_mode)" == domain ]]; then
        ensure_dns_tool
        self_dns_check "$(client_address)" || fail '连接域名 DNS 检查未通过；请手动更新解析，原地址设置保持。'
    elif [[ "$NODE_MODE" == self ]] && ! self_dns_check "$SNI" >/dev/null 2>&1; then
        warn '警告：自有域名解析未通过检查，刷新 IP 不会自动修改 DNS。'
    fi
    if [[ "$ip" == "$SERVER_IP" ]]; then ok "公网 IPv4 未变化：$ip"; show_node; return 0; fi
    commit_address_change "$ADDR_MODE" "$ADDR_DOMAIN" "$ip"
)

# 用法：update_xray [vX.Y.Z]。不带参数升级到最新稳定版（不降级）；指定版本时切换到该稳定版，允许回退。
update_xray() {
    need_root
    [[ $# -le 1 ]] || fail "用法：$(cmd_name) update [版本，如 v26.1.18]"
    local selector=latest
    if [[ -n "${1:-}" && "$1" != latest ]]; then
        selector="$(normalize_xray_version "$1")" || fail '版本号格式应为 v26.1.18 或 26.1.18。'
    fi
    self_operation_lock
    load_metadata
    ensure_dependencies
    local current asset archive candidate backup was_active=0
    current="$(installed_version)"
    TEMP_DIR="$(mktemp -d /tmp/vless-reality-update.XXXXXX)"
    printf 'vless-reality-setup\n' > "$TEMP_DIR/.vless-reality-owned"
    trap '[[ -z "$TEMP_BIN" ]] || rm -f -- "$TEMP_BIN"; [[ -z "$TEMP_DIR" ]] || rm -rf -- "$TEMP_DIR"' EXIT
    asset="$(arch_asset)"
    archive="$TEMP_DIR/xray.zip"
    fetch_release_metadata "$selector" "$asset"
    if [[ "$current" == "$RELEASE_VERSION" ]]; then
        if [[ "$selector" == latest ]]; then ok "当前已是官方最新稳定版：$current"; else ok "当前已是 Xray $current。"; fi
        return 0
    fi
    if [[ "$selector" == latest && "$current" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ ]] \
        && dpkg --compare-versions "$current" gt "$RELEASE_VERSION"; then
        warn "当前版本 $current 高于官方最新稳定版 ${RELEASE_VERSION}，未执行降级。"
        return 0
    fi
    say "准备从 ${current:-未知} 切换到 ${RELEASE_VERSION}…"
    download_verified_release "$archive"
    unzip -q "$archive" xray -d "$TEMP_DIR"
    candidate="$TEMP_DIR/xray"
    chmod 755 "$candidate"
    if [[ "$NODE_MODE" == self ]]; then
        self_config_policy "$CONFIG" "$SNI" || fail '自有域名配置违反安全约束，未执行升级。'
    fi
    "$candidate" run -test -config "$CONFIG" >/dev/null || fail '新版 Xray 不接受当前配置，已停止升级。'
    backup="$TEMP_DIR/xray.old"
    cp -a -- "$XRAY_BIN" "$backup"
    if systemctl is-active --quiet xray; then was_active=1; fi
    TEMP_BIN="$(mktemp "${XRAY_BIN%/*}/.xray-update.XXXXXX")"
    install -m 755 "$candidate" "$TEMP_BIN" || fail '准备新版 Xray 程序失败，旧版本未修改。'
    mv -f -- "$TEMP_BIN" "$XRAY_BIN" || fail '替换 Xray 程序失败，旧版本未修改。'
    TEMP_BIN=''
    if (( was_active == 0 )) || { systemctl restart xray && wait_service 10; }; then
        ok "Xray 已升级到 ${RELEASE_VERSION}。"
        return 0
    fi
    TEMP_BIN="$(mktemp "${XRAY_BIN%/*}/.xray-update.XXXXXX")"
    if ! install -m 755 "$backup" "$TEMP_BIN" || ! mv -f -- "$TEMP_BIN" "$XRAY_BIN"; then
        trap - EXIT
        rm -f -- "$TEMP_BIN"
        fail "升级失败且自动恢复程序失败；旧版本备份保留在 $backup，请手动恢复。"
    fi
    TEMP_BIN=''
    if ! systemctl restart xray || ! wait_service 10; then
        trap - EXIT
        fail "旧版程序已恢复，但服务仍无法启动；备份保留在 $backup，请检查日志。"
    fi
    fail "升级后服务未正常运行，已恢复 Xray ${current:-旧版本}。"
}

start_node() {
    need_root; self_operation_lock; load_metadata
    handoff_guard '启动本脚本的 Xray '
    if systemctl is-active --quiet xray; then ok '服务已在运行。'; return 0; fi
    systemctl start xray || fail '启动失败，请查看日志。'
    wait_service 10 || fail '服务已启动但端口未正常监听，请查看日志。'
    ok '服务已启动。'
}
stop_node() {
    need_root; self_operation_lock; load_metadata
    if ! systemctl is-active --quiet xray; then ok '服务已经停止。'; return 0; fi
    if [[ -t 0 ]] && ! confirm '停止后节点将无法连接，确定停止？[y/N]：'; then say '已取消。'; return 0; fi
    systemctl stop xray
    ok '服务已停止。'
}
restart_node() {
    need_root; self_operation_lock; load_metadata
    handoff_guard '重启本脚本的 Xray '
    config_ok || fail '配置检查失败，未重启。'
    systemctl restart xray || fail '重启失败，请查看日志。'
    wait_service 10 || fail '重启后端口未正常监听，请查看日志。'
    ok '服务已重启。'
}
log_node() {
    need_root
    local arg="${1:-50}"
    if [[ "$arg" == -f ]]; then journalctl -u xray -f --no-pager; return 0; fi
    [[ "$arg" =~ ^[0-9]{1,5}$ ]] || fail '行数必须是数字，例如 log 100。'
    journalctl -u xray -n "$arg" --no-pager
}

# 其他会管理 Xray 的程序：仍在运行时，卸载后可能重新创建 Xray 的用户、配置或服务。
# 按正在运行的服务名识别常见面板与对接程序（不区分大小写）。
XRAY_MANAGER_PATTERN='^(mmw-agent|mmwx-.+|x-ui|3x-ui|s-ui|xrayr|v2bx|marzban.*|marzneshin.*|marznode|remnanode|hiddify.*|v2ray-agent|xboard.*|soga|aurora.*)$'
AGENT_BIN='/usr/local/bin/mmw-agent'
AGENT_LOG_DIR='/var/log/mmw-agent'
other_xray_managers() {
    systemctl list-units --type=service --state=running --no-legend --plain 2>/dev/null \
        | awk '{sub(/[.]service$/, "", $1); print $1}' | grep -iE "$XRAY_MANAGER_PATTERN" | tr '\n' ' ' || true
}
# 情况一：已接入面板等管理程序（仍在运行）。默认退出，先在面板移除；也可只卸载节点、保留管理程序。
# 返回 1 表示取消卸载。
uninstall_manager_choice() {
    local managers choice
    managers="$(other_xray_managers)"
    [[ -n "$managers" ]] || return 0
    warn "检测到这台 VPS 已接入其他 Xray 管理程序（正在运行）：${managers% }。"
    say '  1. 先退出：到面板中删除这台服务器（会卸载 agent），再重新运行卸载【推荐，可彻底清理】'
    say '  2. 只卸载节点，保留管理程序：探针继续运行；它的 Xray 规则数据文件保留，含本节点密钥的配置备份仍会删除'
    warn '   保留时它可能重新创建 Xray 用户或配置，届时重新安装节点会被拒绝，需要先移除它。'
    read -r -p '请选择 [1-2]（回车 1）：' choice || return 1
    [[ "${choice:-1}" == 2 ]]
}
# 情况二：未接入面板。此前安装过的 mmw-agent 若已停止但文件仍在，列出后经确认删除。
offer_remove_agent_residue() {
    local unit_file='' residue=() path
    [[ -z "$(other_xray_managers)" ]] || return 0
    unit_file="$(systemctl show -p FragmentPath --value mmw-agent.service 2>/dev/null)" || unit_file=''
    # 只接受标准位置的 mmw-agent.service，其他路径一律不删。
    [[ "$unit_file" =~ ^(/etc/systemd/system|/lib/systemd/system|/usr/lib/systemd/system)/mmw-agent[.]service$ ]] || unit_file=''
    for path in "$AGENT_BIN" "$AGENT_LOG_DIR" "$unit_file"; do
        [[ -n "$path" && ( -e "$path" || -L "$path" ) ]] && residue+=("$path")
    done
    (( ${#residue[@]} )) || return 0
    say "发现面板 agent（mmw-agent，已停止）留下的文件：${residue[*]}"
    say '它们不是本脚本创建的；若已不再使用面板，可一并删除。'
    if confirm '是否删除这些 agent 残留？[y/N]：'; then
        systemctl disable mmw-agent.service >/dev/null 2>&1 || true
        rm -rf -- "${residue[@]}" && systemctl daemon-reload && ok '已删除 agent 残留。'
    else
        say '已保留 agent 残留。'
    fi
}
# 节点目录中含本节点 REALITY 私钥的文件只是本节点配置的副本（如面板 agent 的 config.json.backup），
# 内容全是本节点的密钥，随节点一同删除；其他未知文件保留并列出。
remove_node_config_copies() (
    local key="$1" entry
    [[ -n "$key" ]] || return 0
    shopt -s nullglob dotglob
    for entry in "$CONFIG_DIR"/*; do
        [[ -f "$entry" && ! -L "$entry" && "$entry" != "$MARKER" && "$entry" != "$(package_record_file)" && "$entry" != "$(good_config_file)" ]] || continue
        if jq -e --arg key "$key" 'any(.. | objects | .privateKey? // empty; . == $key)' "$entry" >/dev/null 2>&1; then
            rm -f -- "$entry" || return 1
            say "已删除其他程序留下的本节点配置副本：$entry"
        fi
    done
)
# Xray 的规则数据文件不是本脚本安装的；本机已无 Xray 时询问是否一并删除。
offer_remove_xray_assets() {
    local file assets=()
    for file in "${XRAY_BIN%/*}/geoip.dat" "${XRAY_BIN%/*}/geosite.dat"; do
        if [[ -f "$file" && ! -L "$file" ]] && ! dpkg -S "$file" >/dev/null 2>&1; then assets+=("$file"); fi
    done
    (( ${#assets[@]} )) || return 0
    hash -r
    if type -P xray >/dev/null 2>&1; then
        say "保留 Xray 规则数据文件（本机仍有其他 Xray）：${assets[*]}"
        return 0
    fi
    if [[ -n "$(other_xray_managers)" ]]; then
        say "保留 Xray 规则数据文件（面板等管理程序仍在运行，可能需要）：${assets[*]}"
        return 0
    fi
    say "发现其他程序留下的 Xray 规则数据文件，本机已不再有 Xray 使用它们：${assets[*]}"
    if confirm '是否一并删除？[y/N]：'; then
        rm -f -- "${assets[@]}" && ok '已删除 Xray 规则数据文件。'
    else
        say '已保留。'
    fi
}
uninstall_node() {
    need_root
    self_operation_lock allow-transport-pending
    if transport_pending; then
        transport_snapshot_owned "$CONFIG_DIR/.transport-pending" || fail '传输恢复目录归属异常，未继续卸载。'
    fi
    if [[ -e "$SELF_DIR" ]]; then self_cleanup_preflight || fail '自有域名资源已改变或被共享，卸载已停止以保护数据。'; fi
    if [[ ! -e "$MARKER" && ! -L "$MARKER" ]]; then
        [[ ! -e "$SERVICE" && ! -e "$XRAY_BIN" && ! -e "$CONFIG" && ! -e "$LINK_FILE" ]] \
            || fail '安装记录已不存在，但仍发现 Xray 文件；无法确认归属，已停止。'
        if systemctl is-active --quiet xray || getent passwd xray >/dev/null 2>&1 \
            || getent group xray >/dev/null 2>&1; then
            fail '安装记录已不存在，但仍发现 Xray 服务或账号；无法确认归属，已停止。'
        fi
        if [[ -e "$MANAGER" || -L "$MANAGER" ]]; then
            if [[ ! -f "$MANAGER" || -L "$MANAGER" ]] \
                || ! grep -qF 'VLESS + REALITY + Vision 节点管理脚本' "$MANAGER"; then
                fail '管理脚本文件无法确认归属，未删除。'
            fi
        fi
        if [[ -e "$SHORTCUT" || -L "$SHORTCUT" ]]; then
            shortcut_is_ours || fail '快捷命令不属于本脚本，未删除。'
        fi
        if [[ ! -e "$MANAGER" && ! -e "$SHORTCUT" ]] \
            && ! tfo_sysctl_is_ours && [[ ! -e "$SELF_DIR" ]]; then
            fail '没有发现本脚本的残留文件。'
        fi
        local package_record
        package_record="$(load_package_record)"
        package_removal_notice "$package_record"
        confirm '节点记录已不存在，清理本脚本的残留入口、网站/证书和 TFO 设置？[y/N]：' \
            || { say '已取消清理。'; return 0; }
        self_cleanup || fail '清理自有域名资源失败。'
        disable_kernel_tfo || fail '清理残留 TFO 设置失败。'
        clean_runtime_residue || fail '清理临时文件失败。'
        if shortcut_is_ours; then rm -f -- "$SHORTCUT" || fail '删除快捷命令失败。'; fi
        if [[ -f "$MANAGER" ]]; then rm -f -- "$MANAGER" || fail '删除管理脚本失败。'; fi
        ok '本脚本的残留文件已清理。'
        offer_remove_xray_assets
        offer_remove_agent_residue
        remove_recorded_packages "$package_record"
        return 0
    fi
    [[ -f "$MARKER" && ! -L "$MARKER" ]] || fail '安装记录异常，已停止以保护现有服务。'
    # 在删除节点目录之前读取软件包记录（旧版本需要按节点目录创建时间查找 apt 历史）。
    local package_record
    package_record="$(load_package_record)"
    package_removal_notice "$package_record"
    if handoff_active && [[ "$NODE_MODE" == self ]]; then
        warn '节点已交给面板托管：面板节点通常以本脚本的网站（127.0.0.1:8443）为伪装目标、使用本脚本续期的证书，卸载后面板节点也会失效。'
    fi
    uninstall_manager_choice || { say '已取消卸载。请先在面板中删除这台服务器，再运行卸载。'; return 0; }
    confirm '确定卸载节点并清理本脚本创建的全部文件？[y/N]：' || { say '已取消卸载。'; return 0; }
    local node_key=''
    if [[ -f "$CONFIG" ]]; then
        node_key="$(jq -r '[.inbounds[]? | select(.protocol == "vless") | .streamSettings.realitySettings.privateKey // empty][0] // empty' "$CONFIG" 2>/dev/null)" || node_key=''
    fi
    if [[ -e "$SERVICE" ]]; then
        [[ -f "$SERVICE" && ! -L "$SERVICE" ]] || fail '服务文件不是普通文件，已停止以保护现有服务。'
        grep -qFx 'ExecStart=/usr/local/bin/xray run -config /usr/local/etc/xray/config.json' "$SERVICE" \
            || fail '服务文件已被其他程序修改，已停止以保护现有服务。'
        systemctl stop xray || fail '停止 Xray 失败；未继续删除文件，请检查 systemctl status xray。'
        if systemctl is-enabled --quiet xray; then
            systemctl disable xray || fail '禁用 Xray 开机启动失败；未继续删除文件。'
        fi
    elif systemctl is-active --quiet xray; then
        fail '发现运行中的 xray 服务，但本脚本的服务文件已不存在；未继续删除。'
    fi
    systemctl is-active --quiet xray && fail 'Xray 仍在运行，未继续删除文件。'
    if systemctl is-failed --quiet xray; then systemctl reset-failed xray || fail '清理 Xray 失败状态未完成；保留文件以便重试。'; fi
    self_cleanup || fail '自有域名资源未清理；保留节点安装记录以便重试。'
    disable_kernel_tfo || fail '恢复内核 TCP Fast Open 设置失败；保留节点文件以便重试。'
    rm -f -- "$SERVICE" || fail '删除 systemd 服务文件失败。'
    systemctl daemon-reload || fail '刷新 systemd 失败；保留安装记录以便重试。'
    rm -f -- "$XRAY_BIN" "$LINK_FILE" || fail '删除 Xray 程序或节点链接失败。'
    rm -f -- "$CONFIG" || fail '删除节点配置失败。'
    clean_config_residue || fail '清理配置备份失败；保留安装记录以便重试。'
    remove_node_config_copies "$node_key" || fail '删除本节点配置副本失败；保留安装记录以便重试。'
    clean_runtime_residue || fail '清理临时文件失败；保留安装记录以便重试。'
    if getent passwd xray >/dev/null 2>&1; then
        userdel xray || fail '删除 xray 用户失败；保留安装记录以便重试。'
    fi
    if getent group xray >/dev/null 2>&1; then
        groupdel xray || fail '删除 xray 用户组失败；保留安装记录以便重试。'
    fi
    if shortcut_is_ours; then rm -f -- "$SHORTCUT" || fail '删除快捷命令失败。'; fi
    rm -f -- "$MANAGER" || fail '删除管理脚本失败。'
    [[ ! -e "$XRAY_BIN" && ! -e "$SERVICE" && ! -e "$CONFIG" \
        && ! -e "$LINK_FILE" ]] || fail '卸载后仍发现节点文件，请手动检查。'
    tfo_sysctl_is_ours && fail '卸载后仍发现本脚本的 TFO 设置。'
    if getent passwd xray >/dev/null 2>&1 || getent group xray >/dev/null 2>&1 \
        || systemctl is-active --quiet xray; then
        fail '卸载后仍发现 xray 服务或专用账号，请手动检查。'
    fi
    rm -f -- "$(package_record_file)" "$(good_config_file)" "$(handoff_file)" || fail '删除软件包记录、已保存的可用配置或托管记录失败。'
    rm -f -- "$MARKER" || fail '删除安装记录失败。'
    if ! rmdir -- "$CONFIG_DIR" 2>/dev/null; then
        warn "$CONFIG_DIR 中还有其他程序的文件，已保留：$(find "$CONFIG_DIR" -mindepth 1 -maxdepth 1 -printf '%f ' 2>/dev/null)"
    fi
    ok '节点和本脚本创建的文件已清理。云安全组规则、客户端节点和系统日志未改动。'
    offer_remove_xray_assets
    offer_remove_agent_residue
    if [[ -n "$(other_xray_managers)" ]]; then
        warn "其他 Xray 管理程序仍在运行：$(other_xray_managers)；如需完全清理，请另行移除它。"
    fi
    # 最后卸载本脚本安装的软件包（可能包括 jq/curl 等本脚本自身使用的工具）。
    remove_recorded_packages "$package_record"
}

# 自有域名模式：全部逻辑内嵌，保持单文件下载部署。
self_exists() { [[ -f "$SELF_DIR/.owned" && ! -L "$SELF_DIR/.owned" && ! -L "$SELF_DIR" && "$(stat -c %u "$SELF_DIR")" == 0 && "$(stat -c %a "$SELF_DIR")" == 700 && "$(< "$SELF_DIR/.owned")" == vless-reality-self-v1 ]]; }
self_operation_lock() {
    local locked=0 directory
    if (( SELF_OPERATION_LOCKED == 0 )); then
        # 对目录本身加锁，不留下普通模式的额外锁文件；与其他节点修改串行，避免覆盖最新密钥/地址记录。
        if [[ -d "$CONFIG_DIR" && -f "$MARKER" && -f "$CONFIG" ]]; then
            [[ ! -L "$CONFIG_DIR" && ! -L "$MARKER" ]] || fail '节点目录或安装记录异常，未修改。'
            exec 9< "$CONFIG_DIR" || fail '无法打开节点操作锁。'
            flock -x 9 || fail '无法取得节点操作锁。'
            directory="$(stat -Lc '%d:%i' /proc/self/fd/9)" || fail '无法核对节点目录。'
            [[ "$directory" == "$(stat -c '%d:%i' "$CONFIG_DIR" 2>/dev/null)" ]] || fail '等待期间节点目录已变化，请重新运行命令。'
            locked=1
        fi
        if self_exists; then
            exec 7> "$SELF_DIR/operation.lock" || fail '无法锁定自有域名操作。'
            flock -x 7 || fail '无法取得自有域名操作锁。'
            locked=1
        fi
        if transport_pending && [[ "${1:-}" != allow-transport-pending ]]; then
            transport_pending_message
            exit 3
        fi
        SELF_OPERATION_LOCKED="$locked"
    fi
    return 0
}
self_track() {
    local path="$1" source="${2:-$1}" tmp digest
    [[ -f "$source" && ! -L "$source" ]] || return 1
    tmp="$(mktemp "$SELF_DIR/.receipt.XXXXXX")" || return 1
    if [[ -f "$SELF_DIR/files.sha256" ]]; then
        awk -v path="$path" 'substr($0,67) != path' "$SELF_DIR/files.sha256" > "$tmp" || { rm -f "$tmp"; return 1; }
    fi
    digest="$(sha256sum -- "$source" | awk '{print $1}')" || { rm -f "$tmp"; return 1; }
    if ! printf '%s  %s\n' "$digest" "$path" >> "$tmp" || ! mv -f -- "$tmp" "$SELF_DIR/files.sha256"; then
        rm -f -- "$tmp"; return 1
    fi
}
self_publish() {
    local source="$1" destination="$2" mode="$3"
    chmod "$mode" "$source" && self_track "$destination" "$source" && mv -f -- "$source" "$destination"
}
self_file_owned() {
    local path="$1" expected
    [[ ! -e "$path" && ! -L "$path" ]] && return 0
    [[ -f "$path" && ! -L "$path" ]] || return 1
    expected="$(awk -v path="$path" 'substr($0,67) == path {print substr($0,1,64)}' "$SELF_DIR/files.sha256")"
    [[ -n "$expected" && "$(sha256sum -- "$path" | awk '{print $1}')" == "$expected" ]]
}
self_state() { jq -r --arg key "$1" 'if has($key) then .[$key] else error("missing state field") end' "$SELF_DIR/state.json"; }
ensure_dns_tool() {
    if ! command -v dig >/dev/null 2>&1; then
        need_command apt-get
        say '安装域名校验工具 dnsutils…'
        apt_install_tracked dnsutils || fail 'DNS 校验工具安装失败，未修改地址设置。'
    fi
    need_command dig
}
DNS_QUERY_TRIES=3 DNS_RETRY_DELAY=1
self_dns_query() { dig "@$1" "$2" "$3" +time=4 +tries=1 +noall +answer +comments; }
self_dns_checked_query() {
    local resolver="$1" domain="$2" type="$3" output status=UNKNOWN reason attempt
    # 查询未完成（超时、丢包等网络问题）时重试，最多 DNS_QUERY_TRIES 次；查到的记录本身有误（IP 不符、AAAA、CNAME、NXDOMAIN 等）时不重试。
    for (( attempt = 1; ; attempt++ )); do
        if output="$(self_dns_query "$resolver" "$domain" "$type" 2>&1)"; then break; fi
        if (( attempt >= DNS_QUERY_TRIES )); then
            warn "失败：$resolver 查询 $domain 的 $type 记录未完成（已尝试 $attempt 次）；请检查 VPS 的 DNS 网络连通性或稍后重试。" >&2
            return 1
        fi
        sleep "$DNS_RETRY_DELAY"
    done
    if [[ "$output" =~ status:[[:space:]]*([A-Z]+) ]]; then status="${BASH_REMATCH[1]}"; fi
    case "$status" in
        NOERROR) printf '%s\n' "$output"; return 0 ;;
        NXDOMAIN) reason='域名或子域名不存在，请检查拼写及 DNS 记录是否已创建/生效' ;;
        SERVFAIL) reason='解析失败，请检查权威 NS、DNSSEC 或 DNS 服务状态' ;;
        REFUSED) reason='解析器拒绝查询，请检查 DNS 服务与网络访问限制' ;;
        *) reason='未获得正常 DNS 响应，请检查 DNS 配置或稍后重试' ;;
    esac
    warn "失败：$resolver 查询 $domain 的 $type 记录返回 $status；$reason。" >&2
    return 1
}
self_dns_resolver_check() {
    local domain="$1" ip="$2" resolver="$3" output records aaaa cname
    output="$(self_dns_checked_query "$resolver" "$domain" A)" || return 1
    cname="$(awk '$4 == "CNAME" {print $5}' <<< "$output")" || return 1
    [[ -z "$cname" ]] || { warn '失败：连接域名不接受 CNAME，请使用直接指向 VPS 的 A 记录。' >&2; return 1; }
    records="$(awk '$4 == "A" {print $5}' <<< "$output" | sort -u)" || return 1
    [[ "$records" == "$ip" ]] || { warn "失败：$resolver 查询 $domain 的 A 记录为 ${records//$'\n'/, }（空白表示无记录），期望唯一 IPv4 $ip；请核对域名、关闭 CDN/Cloudflare 橙云并等待 DNS 生效。" >&2; return 1; }
    output="$(self_dns_checked_query "$resolver" "$domain" AAAA)" || return 1
    aaaa="$(awk '$4 == "AAAA" {print $5}' <<< "$output")" || return 1
    [[ -z "$aaaa" ]] || { warn '失败：此模式只配置 IPv4 入口，请先移除 AAAA 记录，避免 IPv6 连接绕过本机配置。' >&2; return 1; }
}
self_dns_check() (
    local domain="$1" ip first_fd second_fd pid output rc result=0 diagnostic=''
    # shellcheck disable=SC2034 # EXIT trap 中作为动态文件描述符使用。
    local fd
    local fds=() pids=() index resolvers=(1.1.1.1 8.8.8.8)
    # 管道只携带本次查询结果，无磁盘缓存或新增残留；结束前关闭管道并回收全部检查进程。
    trap 'rc=$?; trap - EXIT
        for fd in "${fds[@]}"; do exec {fd}<&-; done
        for pid in "${pids[@]}"; do wait "$pid" 2>/dev/null || true; done
        exit "$rc"' EXIT
    trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
    valid_host "$domain" || { warn '失败：域名格式无效。' >&2; return 1; }
    ip="$(public_ipv4)" || { warn '失败：无法确认本机公网 IPv4。' >&2; return 1; }
    exec {first_fd}< <(exec 7>&- 8>&- 9>&-; if self_dns_resolver_check "$domain" "$ip" 1.1.1.1 2>&1; then printf 'vless-dns-verified\n'; else exit 1; fi) || return 1
    pids+=("$!"); fds+=("$first_fd")
    exec {second_fd}< <(exec 7>&- 8>&- 9>&-; if self_dns_resolver_check "$domain" "$ip" 8.8.8.8 2>&1; then printf 'vless-dns-verified\n'; else exit 1; fi) || return 1
    pids+=("$!"); fds+=("$second_fd")
    # 以输出判定：只有检查全部通过才会在最后写出通过标记。Bash 5.0 不能 wait 较早的进程替换（返回 127），
    # 因此不依赖 wait 的退出码；wait 只用于回收进程。诊断中不显示内部标记。
    for index in 0 1; do
        output=''
        IFS= read -r -d '' output <&"${fds[index]}" || true
        wait "${pids[index]}" 2>/dev/null || true
        if [[ "$output" == $'vless-dns-verified\n' ]]; then :;
        elif (( result == 0 )); then
            result=1
            output="${output//vless-dns-verified$'\n'/}"
            if [[ -n "$output" ]]; then diagnostic="$output";
            else printf -v diagnostic '失败：%s 的 DNS 检查未完整执行，请重试。\n' "${resolvers[index]}"; fi
        fi
    done
    if (( result )); then printf '%s' "$diagnostic" >&2; fi
    return "$result"
)
self_dns_precheck() {
    valid_host "$1" || { warn '失败：只填完整域名，不要带 https://、端口、路径或空格。' >&2; return 1; }
    ensure_dns_tool || return 1
    self_dns_check "$1"
}
# 自有域名模式需要 Nginx ≥ 1.19.4（ssl_reject_handshake 拒绝未知 SNI）。在询问域名前，按已安装版本或软件源候选版本提前拦截，
# 避免旧系统（如 Ubuntu 20.04/22.04、Debian 11 的 1.18）走到申请证书后才失败。无法得知版本时交给部署阶段的原有检查。
SELF_NGINX_MIN=1.19.4
self_nginx_known_version() {
    local version=''
    if command -v nginx >/dev/null 2>&1; then
        version="$(nginx -v 2>&1 | sed -n 's|.*nginx/\([0-9][0-9.]*\).*|\1|p')"
    elif command -v apt-cache >/dev/null 2>&1; then
        version="$(LC_ALL=C apt-cache policy nginx 2>/dev/null | sed -n 's/^[[:space:]]*Candidate:[[:space:]]*\([^[:space:]]*\).*/\1/p' | sed -n 1p)"
        version="${version#*:}"
        [[ "$version" =~ ^[0-9] ]] || version=''
    fi
    printf '%s' "$version"
}
self_nginx_version_gate() {
    local version
    version="$(self_nginx_known_version)"
    [[ -n "$version" ]] || return 0
    command -v dpkg >/dev/null 2>&1 || return 0
    dpkg --compare-versions "$version" ge "$SELF_NGINX_MIN" && return 0
    fail "自有域名模式需要 Nginx ≥ $SELF_NGINX_MIN，本系统可用的 Nginx 为 $version（Ubuntu 20.04/22.04、Debian 11 均为 1.18）；未做任何修改。请改用 Debian 12/13 或 Ubuntu 24.04 及以上，或选择菜单 1 安装普通 REALITY。"
}
# 仅交互安装/更换自有域名使用；CLI 显式参数保持无人值守语义，仍须通过部署前预检。
self_prompt_domain() {
    local domain confirmation tools_ready=0
    SELF_INPUT_DOMAIN=''
    while true; do
        IFS= read -r -p '自有域名（A 直连 VPS，无 AAAA / CNAME / CDN；输入 0 返回）：' domain || return 1
        case "$domain" in 0|00|q|Q) return 1 ;; esac
        domain="${domain,,}"
        if ! valid_host "$domain"; then warn '域名格式不正确：只填完整域名，不要带 https://、端口、路径或空格。'; continue; fi
        if (( ! tools_ready )); then
            ensure_dependencies || fail '域名预检所需的基础工具不可用，未开始部署。'
            ensure_dns_tool || fail '域名预检所需的 DNS 工具不可用，未开始部署。'
            tools_ready=1
        fi
        say "正在检查自有域名：$domain"
        if ! self_dns_check "$domain"; then warn '域名预检未通过，请修正后重新输入；尚未开始部署。'; continue; fi
        ok 'DNS 预检通过：两个解析器均确认 A 直连当前 VPS，无 AAAA / CNAME。'
        say "准备使用的完整域名：$domain"
        IFS= read -r -p '请再次输入完整域名确认（输入 0 返回）：' confirmation || return 1
        case "$confirmation" in 0|00|q|Q) return 1 ;; esac
        if [[ "${confirmation,,}" != "$domain" ]]; then warn '两次域名不一致，请重新输入并核对。'; continue; fi
        SELF_INPUT_DOMAIN="$domain"
        return 0
    done
}
self_cloudflare_zone() {
    local zone="$1" ns
    while [[ "$zone" == *.* ]]; do
        ns="$(dig @1.1.1.1 "$zone" NS +short +time=4 +tries=1)" || return 1
        if [[ -n "$ns" ]]; then
            while IFS= read -r ns; do [[ "$ns" == *.ns.cloudflare.com. ]] || return 1; done <<< "$ns"
            return 0
        fi
        zone="${zone#*.}"
    done
    return 1
}
self_extra_dependencies() {
    local packages=() command_name
    command -v dig >/dev/null || packages+=(dnsutils)
    command -v nginx >/dev/null || packages+=(nginx)
    command -v certbot >/dev/null || packages+=(certbot)
    # 兼容现有 Certbot 来自 snap/独立虚拟环境的系统，确保系统 Python 可安全校验密钥配对。
    python3 -c 'from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey' >/dev/null 2>&1 || packages+=(python3-cryptography)
    if [[ "$SELF_METHOD" == cloudflare ]] && ! dpkg-query -W -f='${Status}' python3-certbot-dns-cloudflare 2>/dev/null | grep -q 'install ok installed'; then
        packages+=(python3-certbot-dns-cloudflare)
    fi
    local snapshot rc=0
    snapshot="$(package_snapshot)" || return 1
    if (( ${#packages[@]} )); then
        # 防止新安装的 Nginx 在写入安全配置前自动暴露默认 80 站点。
        (
            local policy="$SELF_POLICY" created=0
            if ! command -v nginx >/dev/null; then
                [[ ! -e "$policy" && ! -L "$policy" ]] || fail '已有 policy-rc.d；请先通过系统包管理器安装 nginx，再运行自有域名安装。'
                printf '#!/bin/sh\n# vless-reality-self package guard\nexit 101\n' > "$policy"
                chmod 755 "$policy"
                self_track "$policy" || exit 1
                # shellcheck disable=SC2034 # 由 EXIT trap 读取。
                created=1
            fi
            trap 'if (( created )); then if self_file_owned "$policy"; then rm -f -- "$policy"; else warn "安装保护文件已被修改，保留：$policy" >&2; fi; fi' EXIT
            apt_update_once && apt-get install -y "${packages[@]}"
        ) || rc=1
    fi
    # 安装失败也要记录，回滚时才能移除已装上的部分软件包。
    package_track "$snapshot" "${packages[@]}" || warn '警告：无法保存软件包安装记录；卸载时将保留这些软件包。' >&2
    (( rc == 0 )) || return 1
    for command_name in dig nginx certbot flock; do need_command "$command_name"; done
}
self_preflight() {
    local path
    [[ "$PORT" == 443 ]] || fail '自有域名模式必须使用 TCP 443。'
    port_free 443 || fail 'TCP 443 已被占用。'
    port_free 8443 || fail 'TCP 8443 已被占用；不会覆盖已有网站。'
    for path in "$SELF_DIR" "$SELF_SITE" "$SELF_WEB" "$SELF_RENEW_SERVICE" "$SELF_RENEW_TIMER" "${SELF_RENEW_SERVICE%.service}-alert.service"; do
        [[ ! -e "$path" && ! -L "$path" ]] || fail "已有资源 $path；为保护现有文件，已停止。"
    done
    for path in vless-reality-cert.service vless-reality-cert.timer vless-reality-cert-alert.service; do
        if systemctl cat "$path" >/dev/null 2>&1; then fail "已存在 $path，未覆盖其他服务。"; fi
    done
    [[ "$SELF_METHOD" == cloudflare || "$SELF_METHOD" == http ]] || fail '证书方式只能为 cloudflare 或 http。'
    [[ "$SELF_EMAIL" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+[.][A-Za-z]{2,}$ ]] || fail '请输入有效的 LE 通知邮箱。'
    if [[ "$SELF_METHOD" == http ]]; then
        port_free 80 || fail 'HTTP-01 需要独占 TCP 80；当前已被占用，请改用 DNS-01。'
    fi
}
self_nginx_write() {
    local domain="$1" tls="${2:-yes}" http_domain="${3:-$1}" escaped="${1//./\\.}" version h2listen='http2' h2directive='' tmp
    version="$(nginx -v 2>&1 | sed -n 's|.*nginx/\([0-9.]*\).*|\1|p')"
    dpkg --compare-versions "$version" ge "$SELF_NGINX_MIN" || return 1
    if dpkg --compare-versions "$version" ge 1.25.1; then h2listen=''; h2directive='http2 on;'; fi
    local limit rate conn req limit_zones='' limit_server='' site_location
    site_location='location / { limit_except GET HEAD { deny all; } try_files $uri $uri/ =404; }'
    # minimal 用不存在的文件产生 404（而非 return），使请求同样经过限流阶段。
    [[ "$(self_site_mode)" != minimal ]] || site_location='location / { limit_except GET HEAD { deny all; } try_files /.vless-reality-404 =404; }'
    limit="$(self_site_limit)"
    if [[ -n "$limit" ]]; then
        read -r rate conn req <<< "$limit"
        # 回落源都是本机回环，按来源限流无意义：以站点名为键做全局限流。
        limit_zones="limit_conn_zone \$server_name zone=vless_reality_self_conn:1m;
limit_req_zone \$server_name zone=vless_reality_self_req:1m rate=${req}r/s;"
        limit_server="limit_conn vless_reality_self_conn $conn;
    limit_conn_status 503;
    limit_req zone=vless_reality_self_req burst=$((req * 2)) nodelay;
    limit_req_status 503;
    limit_rate_after 64k;
    limit_rate $rate;"
    fi
    tmp="$(mktemp "$SELF_DIR/work/nginx.XXXXXX")" || return 1
    {
        printf '# vless-reality-self managed site\n'
        if [[ "$SELF_METHOD" == http ]]; then
            cat <<EOF
server {
    listen 80 default_server;
    server_name _;
    return 444;
}
server {
    listen 80;
    server_name $http_domain;
    location ^~ /.well-known/acme-challenge/ { root $SELF_WEB; default_type text/plain; }
    location / { return 404; }
}
EOF
        fi
        if [[ "$tls" == yes ]]; then
            cat <<EOF
# xver=0: all fallback peers are loopback. Never trust a client X-Forwarded-For.
map \$ssl_server_name \$vless_self_sni_ok { default 0; ~*^${escaped}\$ 1; }
map \$http_host \$vless_self_host_ok { default 0; ~*^${escaped}(:443|:8443)?\$ 1; }
$limit_zones
server {
    listen 127.0.0.1:8443 ssl $h2listen default_server;
    $h2directive
    server_name _;
    ssl_protocols TLSv1.3;
    ssl_ecdh_curve X25519:prime256v1;
    ssl_reject_handshake on;
    return 421;
}
server {
    listen 127.0.0.1:8443 ssl $h2listen;
    $h2directive
    server_name $domain;
    ssl_protocols TLSv1.3;
    ssl_ecdh_curve X25519:prime256v1;
    ssl_certificate $SELF_DIR/acme/live/$domain/fullchain.pem;
    ssl_certificate_key $SELF_DIR/acme/live/$domain/privkey.pem;
    server_tokens off;
    root $SELF_WEB;
    index index.html;
    client_max_body_size 16k;
    client_header_timeout 10s;
    client_body_timeout 10s;
    keepalive_timeout 15s;
    send_timeout 15s;
    keepalive_requests 1000;
    $limit_server
    access_log off;
    add_header X-Content-Type-Options nosniff always;
    add_header Referrer-Policy no-referrer always;
    add_header Content-Security-Policy "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; frame-ancestors 'none'" always;
    if (\$vless_self_sni_ok = 0) { return 421; }
    if (\$vless_self_host_ok = 0) { return 421; }
    if (\$host != "$domain") { return 421; }
    $site_location
    location ~ /\. { deny all; }
}
EOF
        fi
    } > "$tmp"
    self_publish "$tmp" "$SELF_SITE" 644
}
self_nginx_apply() { nginx -t && { if systemctl is-active --quiet nginx; then systemctl reload nginx; else systemctl start nginx; fi; }; }
self_site_render() {
    # 仅安装或用户明确更换时生成；无网络请求、额外素材或模板元数据。
    python3 - "$@" <<'PY_SITE'
import html
import pathlib
import re
import secrets
import sys
from random import SystemRandom

themes = [
    dict(kind="profile", titles=["山间手记", "平日档案", "片刻札记", "慢声记录"], label="PERSONAL NOTES",
         headline=["把平常的日子，认真收藏。", "在日常里，留一点空白。", "慢一点，也有新的发现。"],
         intro="留意生活里的细节，整理想法，也记录那些值得停下来看的瞬间。这里是一处安静的个人空间。",
         about="不急着给每件事下结论，让观察、阅读和实践慢慢留下自己的形状。",
         entries=[("清晨的光", "窗边的光线每天都有细微的变化。给一杯热茶的时间，也给今天一个从容的开始。"),
                  ("手边的植物", "新叶舒展的速度很慢，却总能提醒人保持耐心。照顾小事，也是照顾生活。"),
                  ("散步的路线", "偶尔走一条不同的路，看看街角的树、旧店招，以及傍晚还没散去的颜色。"),
                  ("一页随想", "把还没有成形的念头写下来，过些时候再读，也许会找到新的联系。")]),
    dict(kind="journal", titles=["纸上实验室", "简明笔记", "格物小记", "思考草稿"], label="IDEAS & PRACTICE",
         headline=["让问题，带来下一次探索。", "从一个小问题开始。", "想清楚，再做一点。"],
         intro="整理学习与实践中的片段：一个清晰的问题、一份可重复的方法，以及一次认真复盘。",
         about="笔记的价值不在于一次写得完整，而在于能被重新理解、验证和改进。",
         entries=[("记录的方法", "先写观察，再写推测。把前提、过程和结论分开，后来的人也能沿着同一条线索继续思考。"),
                  ("从简开始", "让最小的想法先运行起来，再决定哪些细节值得增加。清楚的边界往往比复杂的结构更有帮助。"),
                  ("整理工作台", "给资料一个明确的位置，为重要的内容留下索引。减少寻找，也就多出了一点专注的时间。"),
                  ("回看与修正", "记录做过的选择和当时的理由。复盘不必急着评判，先理解变化发生在哪里。")]),
    dict(kind="studio", titles=["原点工作室", "微光造物", "小型实践", "折线计划"], label="SMALL PROJECTS",
         headline=["让想法，慢慢成为作品。", "从草图走向日常。", "为简单的事，做细致的设计。"],
         intro="关注小而具体的创作：从需求到草图，从尝试到打磨，把注意力放在有用、清晰与长久。",
         about="好的作品来自持续的小步调整。保留过程，也为下一次尝试留下空间。",
         entries=[("纸面与结构", "从线条和比例开始，探索信息怎样排列才更容易被理解。让结构先回答问题，再加入装饰。"),
                  ("一件日常物", "观察一件常用物品的边缘、手感与使用方式，寻找不引人注意却让体验更顺畅的细节。"),
                  ("小工具的想法", "把重复的步骤整理成清楚的流程，为一个具体的小问题寻找轻巧的解法。"),
                  ("迭代中的片段", "收集草稿和试验留下的痕迹。没有采用的方向，也可能成为另一件作品的起点。")]),
    dict(kind="gallery", titles=["形色之间", "视觉散记", "构成练习", "一隅画室"], label="VISUAL STUDIES",
         headline=["在形与色之间，看见秩序。", "用简单的形状，记录感受。", "给视线，一点新的方向。"],
         intro="关于线条、色块、材质与留白的视觉练习。减少不必要的元素，让每一次观看都更轻松。",
         about="观察是创作的起点。把熟悉的事物重新排列，也会产生新的节奏。",
         entries=[("线的节奏", "平行、交错与轻微的偏移，可以为同一个平面带来不同的方向感。"),
                  ("留白的比例", "画面不必被填满。安静的区域也参与表达，给重要的信息留出呼吸的空间。"),
                  ("柔和的边界", "尝试让色彩靠近自然光下的变化，在对比与协调之间寻找平衡。"),
                  ("重复与变化", "在稳定的结构中加入一点差异，让相近的形状保持联系，也保留各自的个性。")]),
    dict(kind="library", titles=["页间时光", "案头阅读", "书页旁边", "阅读余白"], label="READING JOURNAL",
         headline=["读一段文字，也读一会儿自己。", "在书页之间，遇见新的问题。", "把阅读，留在日常里。"],
         intro="记录阅读带来的思考、联想与问题。不追求数量，愿意把一段值得回味的文字读得更慢。",
         about="每次重读都会带来不同的理解。让笔记保持开放，也让自己的观点有机会改变。",
         entries=[("阅读的节奏", "有时连续读上几页，有时只停留在一个段落。找到适合当下的速度，比赶往结尾更重要。"),
                  ("页边的问题", "把不确定的地方留下来，不急着寻找唯一答案。一个好问题常常会带来另一段阅读。"),
                  ("文字之外", "试着把书中的观察放回日常，看看它怎样与眼前的事情发生联系。"),
                  ("重新翻开", "隔一段时间回到旧笔记，看看哪些想法仍然清晰，哪些已经有了新的解释。")]),
    dict(kind="trail", titles=["沿路拾光", "远近之间", "漫步地图", "行走随笔"], label="WALK & WONDER",
         headline=["不必走远，也能遇见风景。", "让脚步，跟着好奇心。", "沿着小路，看看这个世界。"],
         intro="留意沿途的光线、建筑与季节。用短短的文字，收集那些容易从记忆里溜走的片刻。",
         about="保持开放的目光。熟悉的地方也会变化，一次普通的散步同样值得记录。",
         entries=[("雨后的街道", "路面映出另一层天空，树叶的颜色也更清晰。换一种天气，熟悉的街道就有了新的表情。"),
                  ("城市的边缘", "从热闹走向安静，观察建筑与空地之间的过渡，也感受一座城市不同的呼吸。"),
                  ("傍晚的方向", "跟着逐渐变长的影子慢慢走，留意一天结束之前，街边的声音和颜色。"),
                  ("季节的片段", "风的温度、树梢的新芽和渐晚的日落，常常比日历更早提醒季节正在变化。")]),
]
if len(sys.argv) > 1:
    previous = re.search(r'<body class="([a-z]+)"', pathlib.Path(sys.argv[1]).read_text(encoding="utf-8"))
    if previous:
        themes = [theme for theme in themes if theme["kind"] != previous[1]]
theme = themes[secrets.randbelow(len(themes))]
paper, panel, ink, muted, accent, line = secrets.choice([
    ("#f4f1e9", "#fffcf6", "#253a31", "#5d7063", "#397b61", "#cdd5c9"),
    ("#f2f4f7", "#ffffff", "#24394b", "#5d7183", "#336f9e", "#ced8e1"),
    ("#faf0e8", "#fffaf5", "#49352d", "#80675a", "#a14e35", "#e0cfc2"),
    ("#f4f0f7", "#fffaff", "#393047", "#74657f", "#815399", "#d9cde1"),
    ("#f6f3e4", "#fffdf2", "#424125", "#77734e", "#7c7835", "#ded9b9"),
    ("#192323", "#22302f", "#f0f0e5", "#b3c3b8", "#a3d8b1", "#3d514a"),
    ("#20232d", "#2a2e3c", "#f2ecdf", "#bcc2d0", "#dbb282", "#465066"),
    ("#faf5f0", "#ffffff", "#3c3936", "#77716a", "#9a6044", "#ddd3c9"),
])
font = secrets.choice(["system-ui,sans-serif", "Georgia,'Noto Serif CJK SC',serif", "'Trebuchet MS',system-ui,sans-serif"])
width = secrets.choice([960, 1040, 1120, 1200])
radius = secrets.choice([4, 12, 22])
title = secrets.choice(theme["titles"])
headline = secrets.choice(theme["headline"])
entries = SystemRandom().sample(theme["entries"], 3)
marks = [
    '<path d="M25 95C18 48 45 24 96 22c1 48-20 79-71 73Zm1-1 46-48"/>',
    '<circle cx="60" cy="60" r="38"/><path d="M22 60h76M60 22v76"/>',
    '<path d="m20 88 28-53 20 30 14-22 20 45Z"/><circle cx="83" cy="25" r="7"/>',
    '<rect x="24" y="24" width="30" height="30"/><rect x="66" y="24" width="30" height="30"/><rect x="24" y="66" width="30" height="30"/><circle cx="81" cy="81" r="15"/>',
    '<path d="M23 29c16-7 26-4 37 4 11-8 21-11 37-4v65c-16-7-26-4-37 4-11-8-21-11-37-4Zm37 4v65"/>',
    '<path d="M17 87c21-52 38 29 58-23s25-21 28-37M18 106h85"/>',
]
mark = secrets.choice(marks)
svg = '<svg viewBox="0 0 120 120" xmlns="http://www.w3.org/2000/svg" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">' + mark + '</svg>'
e = lambda value: html.escape(str(value), quote=True)
nav = '<nav aria-label="页面导航"><a href="#collection">浏览记录</a><a href="#about">关于这里</a></nav>'
brand = '<a class="brand" href="#top">' + svg + '<span>' + e(title) + '</span></a>'
lead = '<p class="eyebrow">' + e(theme["label"]) + '</p><h1>' + e(headline) + '</h1><p class="lead">' + e(theme["intro"]) + '</p>'
about = '<section class="about" id="about"><h2>关于这里</h2><p>' + e(theme["about"]) + '</p></section>'
cards = ''.join('<article><span class="number">0' + str(i + 1) + '</span><h2>' + e(name) + '</h2><p>' + e(text) + '</p></article>' for i, (name, text) in enumerate(entries))
kind = theme["kind"]
if kind == "profile":
    content = '<header>' + brand + nav + '</header><main><section class="hero split"><div>' + lead + '</div><div class="emblem">' + svg + '</div></section><section class="cards" id="collection">' + cards + '</section>' + about + '</main>'
    extra = '.split{display:grid;grid-template-columns:1.6fr 1fr;gap:7%;align-items:center}.emblem{border:1px solid var(--line);border-radius:50%;padding:18%;color:var(--accent)}.cards{display:grid;grid-template-columns:repeat(3,1fr);gap:32px}.cards article{border-top:2px solid var(--accent);padding-top:22px}'
elif kind == "journal":
    content = '<header class="masthead">' + brand + nav + '</header><main><section class="hero">' + lead + '</section><section class="entries" id="collection">' + cards + '</section>' + about + '</main>'
    extra = '.masthead{border-bottom:3px double var(--line)}.hero{max-width:820px}.entries article{display:grid;grid-template-columns:60px 1fr;gap:0 24px;padding:30px 0;border-top:1px solid var(--line)}.entries .number{grid-row:span 2}.entries h2{margin:0}.entries p{grid-column:2;margin-bottom:0}'
elif kind == "studio":
    content = '<header>' + brand + nav + '</header><main><section class="hero statement">' + lead + '</section><section class="projects" id="collection">' + cards + '</section>' + about + '</main>'
    extra = '.statement{padding:6%;background:var(--panel);border-left:6px solid var(--accent);border-radius:var(--radius)}.projects{display:grid;grid-template-columns:repeat(3,1fr);gap:24px}.projects article{padding:28px;border:1px solid var(--line);border-radius:var(--radius)}.projects h2{margin-top:36px}'
elif kind == "gallery":
    tiles = ''.join('<article><div class="study" style="transform:rotate(' + str(i - 1) + 'deg)">' + svg + '</div><h2>' + e(name) + '</h2><p>' + e(text) + '</p></article>' for i, (name, text) in enumerate(entries))
    content = '<header>' + brand + nav + '</header><main><section class="hero">' + lead + '</section><section class="gallery-grid" id="collection">' + tiles + '</section>' + about + '</main>'
    extra = '.hero{text-align:center;max-width:850px;margin-inline:auto}.gallery-grid{display:grid;grid-template-columns:repeat(3,1fr);gap:30px}.study{aspect-ratio:4/3;background:var(--panel);border:1px solid var(--line);border-radius:var(--radius);padding:18%;color:var(--accent)}.gallery-grid h2{font-size:1.2rem}'
elif kind == "library":
    content = '<header>' + brand + nav + '</header><main><section class="hero reading">' + lead + '</section><section class="shelf" id="collection">' + cards + '</section>' + about + '</main>'
    extra = '.reading{padding-bottom:34px;border-bottom:1px solid var(--line)}.shelf{display:grid;grid-template-columns:repeat(3,1fr);gap:26px}.shelf article{background:var(--panel);padding:32px 26px;border-left:9px solid var(--accent);box-shadow:4px 5px 0 var(--line)}.shelf h2{margin-top:44px}.shelf p{font-size:.95rem}'
else:
    content = '<header>' + brand + nav + '</header><main><section class="hero horizon"><div>' + lead + '</div><div class="landmark">' + svg + '</div></section><section class="trail-list" id="collection">' + cards + '</section>' + about + '</main>'
    extra = '.horizon{display:grid;grid-template-columns:1.7fr 1fr;gap:8%;align-items:center}.landmark{color:var(--accent);padding:10%}.trail-list{padding-left:30px;border-left:1px solid var(--line)}.trail-list article{position:relative;margin-bottom:38px}.trail-list article:before{content:"";position:absolute;left:-36px;top:8px;width:11px;height:11px;border-radius:50%;background:var(--accent)}.trail-list .number{font-size:.8rem}'
variables = ':root{' + f'--paper:{paper};--panel:{panel};--ink:{ink};--muted:{muted};--accent:{accent};--line:{line};--radius:{radius}px;--width:{width}px;--font:{font};' + '}'
base = '*{box-sizing:border-box}html{scroll-behavior:auto}body{margin:0;background:var(--paper);color:var(--ink);font:17px/1.8 var(--font)}a{color:inherit;text-decoration:none}a:focus-visible{outline:2px solid var(--accent);outline-offset:5px}header,main,footer{width:min(var(--width),88%);margin-inline:auto}header{display:flex;justify-content:space-between;align-items:center;gap:24px;padding-block:30px}.brand{display:flex;align-items:center;gap:12px;font-weight:650}.brand svg{width:36px;height:36px;color:var(--accent);flex-shrink:0}nav{display:flex;gap:24px;font-size:.85rem}nav a{border-bottom:1px solid var(--line)}.hero{padding-block:clamp(42px,7vw,100px);margin-bottom:40px}h1{font-size:clamp(2.4rem,6.5vw,5rem);line-height:1.2;font-weight:500;letter-spacing:-.035em;margin:20px 0 26px}h2{font-size:1.25rem;font-weight:600}p{color:var(--muted)}.lead{max-width:680px}.eyebrow,.number{color:var(--accent);font-size:.8rem;letter-spacing:.14em}.about{margin-top:70px;padding-top:30px;border-top:1px solid var(--line);max-width:740px}footer{display:flex;justify-content:space-between;gap:18px;margin-block:60px 28px;font-size:.78rem;color:var(--muted)}svg{display:block;width:100%;height:auto}'
mobile = '@media(max-width:680px){body{font-size:16px}header{align-items:flex-start;flex-direction:column;gap:14px}nav{gap:22px}.split,.horizon,.cards,.projects,.gallery-grid,.shelf{grid-template-columns:1fr}.emblem,.landmark{display:none}.hero{padding-block:36px}.statement{padding:8%}.entries article{grid-template-columns:36px 1fr;gap:0 12px}.study{aspect-ratio:2/1;padding:10% 32%}.about{margin-top:45px}footer{flex-direction:column;margin-top:45px}}'
footer = '<footer><span>' + e(title) + '</span><span>' + e(secrets.choice(['留给日常与好奇心的地方', '从小事开始，保持观察', '记录过程，也享受过程'])) + '</span></footer>'
print('<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta name="description" content="' + e(theme["intro"]) + '"><title>' + e(title) + '</title><style>' + variables + base + extra + mobile + '</style></head><body class="' + kind + '" id="top">' + content + footer + '</body></html>')
PY_SITE
}
self_site_write() (
    local tmp
    [[ -d "$SELF_DIR" && ! -L "$SELF_DIR" && -d "$SELF_DIR/work" && ! -L "$SELF_DIR/work" \
        && -f "$SELF_DIR/files.sha256" && ! -L "$SELF_DIR/files.sha256" ]] || return 1
    [[ ! -L "$SELF_WEB" && ( ! -e "$SELF_WEB" || -d "$SELF_WEB" ) ]] || return 1
    if [[ -e "$SELF_WEB/index.html" || -L "$SELF_WEB/index.html" ]]; then
        self_file_owned "$SELF_WEB/index.html" || { warn '网页已被修改或无法确认归属，未覆盖。' >&2; return 1; }
        return 0
    fi
    tmp="$(mktemp "$SELF_DIR/work/site.XXXXXX")" || return 1
    trap 'rm -f -- "$tmp"' EXIT
    self_site_render > "$tmp" || return 1
    [[ -s "$tmp" ]] || return 1
    install -d -m 755 "$SELF_WEB" || return 1
    self_publish "$tmp" "$SELF_WEB/index.html" 644
)
# 使用原已纳入卸载范围的挑战目录暂存公开 HTML，确保与首页同文件系统原子替换。
# 暂存文件无凭据，初始 600；目录/符号链接检查不依赖旧版宽松的挑战路径白名单。
self_site_stage_dir() {
    local path mode
    for path in "$SELF_WEB" "$SELF_WEB/.well-known" "$SELF_WEB/.well-known/acme-challenge"; do
        [[ ! -L "$path" ]] || return 1
        if [[ ! -e "$path" && "$path" != "$SELF_WEB" ]]; then install -d -m 755 "$path" || return 1; fi
        [[ -d "$path" && "$(stat -c %u "$path")" == 0 ]] || return 1
        mode="$(stat -c %a "$path")" || return 1
        (( (8#$mode & 0022) == 0 )) || return 1
        [[ "$(stat -c %d "$path")" == "$(stat -c %d "$SELF_WEB")" ]] || return 1
    done
    printf '%s' "$SELF_WEB/.well-known/acme-challenge"
}
self_site_atomic_publish() (
    local source="$1" directory tmp
    [[ -f "$source" && ! -L "$source" && -s "$source" ]] || return 1
    directory="$(self_site_stage_dir)" || return 1
    tmp="$(mktemp "$directory/.page.XXXXXX")" || return 1
    trap 'rm -f -- "$tmp"' EXIT
    cp -- "$source" "$tmp" && self_publish "$tmp" "$SELF_WEB/index.html" 644
)
self_site_http_matches() (
    local domain="$1" expected="$2" tmp result
    tmp="$(mktemp "$SELF_DIR/work/site-response.XXXXXX")" || return 1
    trap 'rm -f -- "$tmp"' EXIT
    result="$(curl --noproxy '*' --http2 --tlsv1.3 --tls-max 1.3 -fsS --connect-timeout 5 --max-time 15 \
        --resolve "$domain:8443:127.0.0.1" -o "$tmp" -w '%{http_version} %{http_code}' "https://$domain:8443/")" || return 1
    [[ "$result" == '2 200' ]] && cmp -s -- "$expected" "$tmp"
)
website_random() (
    need_root
    [[ $# == 0 ]] || fail '用法：website-random（仅更换自有域名网页）'
    self_operation_lock; load_metadata
    [[ "$NODE_MODE" == self ]] || fail '随机网页仅适用于自有域名模式。'
    [[ "$(self_site_mode)" != minimal ]] || fail "当前为 minimal 模式（网页不对外显示）：先运行 $(cmd_name) website mode normal，再更换网页。"
    if ! self_managed_paths_ok || ! self_cleanup_preflight || ! self_config_check; then fail '资源归属或节点配置异常，未更换网页。'; fi
    [[ -f "$SELF_WEB/index.html" && ! -L "$SELF_WEB/index.html" ]] || fail '原网页缺失或路径异常，未修改。'
    systemctl is-active --quiet nginx || fail 'Nginx 当前未运行，请先恢复原网站。'
    self_site_http_matches "$SNI" "$SELF_WEB/index.html" || fail '原网站 HTTPS/H2/200 或内容基线未通过，未修改。'
    self_site_stage_dir >/dev/null || fail '网站暂存目录权限、链接或文件系统异常，未修改。'
    local backup committed=0 changed=0 rc
    backup="$(mktemp -d "$SELF_DIR/work/site-backup.XXXXXX")" || exit 1
    if ! cp -a "$SELF_WEB/index.html" "$backup/index.html" || ! cp -a "$SELF_DIR/files.sha256" "$backup/files.sha256"; then
        rm -rf -- "$backup"; fail '网页备份失败，未修改。'
    fi
    trap 'rc=$?; trap - EXIT; trap "" HUP INT TERM
        if (( ! committed && changed )); then
            if ! self_site_atomic_publish "$backup/index.html" || ! cp -a "$backup/files.sha256" "$SELF_DIR/files.sha256"; then
                warn "网页回滚失败，保留备份：$backup" >&2; exit 1
            fi
        fi
        rm -rf -- "$backup" || exit 1
        exit "$rc"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    self_site_render "$backup/index.html" > "$backup/new.html" || fail '随机网页生成失败，原网页保留。'
    [[ -s "$backup/new.html" ]] || fail '随机网页为空，原网页保留。'
    # shellcheck disable=SC2034 # EXIT trap 读取事务状态。
    changed=1
    self_site_atomic_publish "$backup/new.html" || fail '网页发布失败，正在恢复原网页。'
    self_site_http_matches "$SNI" "$SELF_WEB/index.html" || fail '新网页 HTTPS/H2/200 或内容检查失败，正在恢复原网页。'
    # shellcheck disable=SC2034 # EXIT trap 读取事务状态。
    committed=1
    rm -rf -- "$backup" || fail "网页已更换，但备份清理失败：$backup"
    trap - EXIT HUP INT TERM
    ok '随机网页已更换；节点信息、证书和链接不变，无需重新导入，也未重启服务。'
)
self_scrub_logs() {
    # 轮换时同时脱敏旧/新 Token，按长度排序，避免短 Token 是长 Token 前缀时漏出尾部。
    [[ -f "$SELF_DIR/cloudflare.ini" || $# -gt 0 ]] || return 0
    python3 - "$SELF_DIR/logs" "$SELF_DIR/cloudflare.ini" "$@" <<'PY_SCRUB'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
tokens = set()
for name in sys.argv[2:]:
    source = pathlib.Path(name)
    if source.is_file() and not source.is_symlink():
        tokens.update(re.findall(rb"^dns_cloudflare_api_token\s*=\s*(\S+)", source.read_bytes(), re.M))
if tokens:
    for p in root.rglob("*"):
        if p.is_file() and not p.is_symlink():
            data = p.read_bytes()
            clean = data
            for token in sorted(tokens, key=len, reverse=True):
                clean = clean.replace(token, b"[REDACTED]")
            if clean != data:
                p.write_bytes(clean)
PY_SCRUB
}
self_http_challenge_check() {
    local domain="$1" ip="$2" path result=0
    path="$(openssl rand -hex 16)" || return 1
    install -d -m 755 "$SELF_WEB/.well-known/acme-challenge" || return 1
    printf '%s' "$path" > "$SELF_WEB/.well-known/acme-challenge/$path" || return 1
    chmod 644 "$SELF_WEB/.well-known/acme-challenge/$path" || return 1
    [[ "$(curl --noproxy '*' -fsS --max-time 10 --resolve "$domain:80:$ip" "http://$domain/.well-known/acme-challenge/$path")" == "$path" ]] || result=1
    rm -f "$SELF_WEB/.well-known/acme-challenge/$path" || return 1
    return "$result"
}
self_managed_paths_ok() {
    self_exists || return 1
    local path
    for path in "$SELF_DIR/acme" "$SELF_DIR/work" "$SELF_DIR/logs"; do
        [[ -d "$path" && ! -L "$path" && "$(stat -c %u "$path")" == 0 ]] || return 1
    done
    [[ -f "$SELF_DIR/state.json" ]] && self_file_owned "$SELF_DIR/state.json" || return 1
    if [[ -e "$SELF_DIR/cloudflare.ini" || -L "$SELF_DIR/cloudflare.ini" ]]; then
        self_file_owned "$SELF_DIR/cloudflare.ini" && [[ "$(stat -c %a "$SELF_DIR/cloudflare.ini")" == 600 ]] || return 1
    fi
}
self_certbot() {
    self_managed_paths_ok || { warn '证书目录或凭据归属异常，已停止 Certbot 操作。' >&2; return 1; }
    local result=0
    certbot "$@" --config "$SELF_DIR/cli.ini" --config-dir "$SELF_DIR/acme" --work-dir "$SELF_DIR/work" --logs-dir "$SELF_DIR/logs" || result=$?
    self_scrub_logs || return 1
    return "$result"
}
self_issue_cert() {
    local domain="$1" args=()
    if [[ "$SELF_METHOD" == cloudflare ]]; then
        self_cloudflare_zone "$domain" || { warn '域名的权威 DNS 不是 Cloudflare；请改用 HTTP-01 或独立 DNS 插件。' >&2; return 1; }
        args=(--dns-cloudflare --dns-cloudflare-credentials "$SELF_DIR/cloudflare.ini" --dns-cloudflare-propagation-seconds 60)
    else
        args=(--webroot --webroot-path "$SELF_WEB")
    fi
    self_certbot certonly --non-interactive --agree-tos --email "$SELF_EMAIL" \
        --server https://acme-v02.api.letsencrypt.org/directory --cert-name "$domain" -d "$domain" \
        --key-type ecdsa "${args[@]}" > "$SELF_DIR/logs/issue.log" 2>&1
}
self_tls_check() {
    local domain="$1" address="$2" output
    output="$(timeout 15 openssl s_client -connect "$address" -servername "$domain" -tls1_3 -groups X25519 \
        -alpn h2 -verify_hostname "$domain" -verify_return_error -CApath /etc/ssl/certs </dev/null 2>&1 | tr -d '\000')" || return 1
    [[ "$output" == *'Verify return code: 0 (ok)'* && "$output" == *'TLSv1.3'* \
        && "$output" == *'X25519'* && "$output" == *'ALPN protocol: h2'* ]]
}
self_loaded_cert_matches() {
    local domain="$1" loaded disk
    loaded="$(timeout 15 openssl s_client -connect 127.0.0.1:8443 -servername "$domain" -tls1_3 </dev/null 2>/dev/null | openssl x509 -noout -fingerprint -sha256)" || return 1
    disk="$(openssl x509 -in "$SELF_DIR/acme/live/$domain/cert.pem" -noout -fingerprint -sha256)" || return 1
    [[ "$loaded" == "$disk" ]]
}
# 网站设置保存在 state.json：site_mode（normal 随机网页 / minimal 返回 404）与 site_limit（回落限流参数，缺省为关闭）。
self_site_mode() {
    local mode=''
    [[ -f "$SELF_DIR/state.json" ]] && mode="$(jq -r '.site_mode // "normal"' "$SELF_DIR/state.json" 2>/dev/null)"
    if [[ "$mode" == minimal ]]; then printf minimal; else printf normal; fi
}
website_limit_valid() {
    local rate="$1" conn="$2" req="$3" number unit bytes
    [[ "$rate" =~ ^([1-9][0-9]{0,6})([kKmM]?)$ ]] || return 1
    number="${BASH_REMATCH[1]}"; unit="${BASH_REMATCH[2],,}"
    case "$unit" in k) bytes=$((number * 1024)) ;; m) bytes=$((number * 1048576)) ;; *) bytes="$number" ;; esac
    (( bytes >= 8192 && bytes <= 1073741824 )) || return 1
    [[ "$conn" =~ ^[1-9][0-9]{0,3}$ ]] && (( conn >= 4 && conn <= 1024 )) || return 1
    [[ "$req" =~ ^[1-9][0-9]{0,3}$ ]] && (( req >= 1 && req <= 1000 ))
}
# 输出“速率 连接数 每秒请求数”；未开启或记录无效时为空。
self_site_limit() {
    local values
    [[ -f "$SELF_DIR/state.json" ]] || return 0
    values="$(jq -r 'if (.site_limit | type) == "object" then "\(.site_limit.rate) \(.site_limit.conn) \(.site_limit.req)" else empty end' "$SELF_DIR/state.json" 2>/dev/null)" || return 0
    # shellcheck disable=SC2086 # 三个以空格分隔的字段。
    if [[ -n "$values" ]] && website_limit_valid $values; then printf '%s' "$values"; fi
}
self_expected_code() { if [[ "$(self_site_mode)" == minimal ]]; then printf 404; else printf 200; fi; }
website_settings_line() {
    local limit rate conn req
    limit="$(self_site_limit)"
    if [[ "$(self_site_mode)" == minimal ]]; then say '网页模式：minimal（访问域名返回 404，不显示网页）'; else say '网页模式：normal（显示随机网页）'; fi
    if [[ -n "$limit" ]]; then
        read -r rate conn req <<< "$limit"
        say "回落限流：已开启（每连接 ${rate}/s，同时连接 ${conn}，每秒请求 ${req}，超出返回 503）"
    else
        say '回落限流：未开启'
    fi
}
self_http_check() {
    local domain="$1" address="$2" port="$3" result
    result="$(curl --noproxy '*' --http2 --tlsv1.3 --tls-max 1.3 -sS --connect-timeout 5 --max-time 15 \
        --resolve "$domain:$port:$address" -o /dev/null -w '%{http_version} %{http_code}' "https://$domain:$port/")" || return 1
    [[ "$result" == "2 $(self_expected_code)" ]]
}
self_wait_tls() {
    local attempt
    for attempt in {1..10}; do
        if self_tls_check "$1" 127.0.0.1:8443 && self_loaded_cert_matches "$1" && self_http_check "$1" 127.0.0.1 8443; then return 0; fi
        sleep 1
    done
    return 1
}
self_listener_check() {
    local lines
    lines="$(ss -H -ltn 'sport = :8443')" || return 1
    [[ -n "$lines" ]] || return 1
    awk '$4 != "127.0.0.1:8443" {bad=1} END {exit bad}' <<< "$lines"
}
self_reload_hook_write() {
    install -d -m 700 "$SELF_DIR/acme/renewal-hooks/deploy"
    cat > "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx" <<'HOOK'
#!/bin/sh
# vless-reality-self deploy hook
set -eu
nginx -t
systemctl reload nginx
HOOK
    chmod 700 "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx"
    self_track "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx"
}
self_timer_write() {
    cat > "$SELF_DIR/work/cert.service" <<EOF
# vless-reality-self managed unit
[Unit]
Description=Renew isolated VLESS REALITY website certificate
After=network-online.target nginx.service
Wants=network-online.target
OnFailure=vless-reality-cert-alert.service
[Service]
Type=oneshot
UMask=0077
TimeoutStartSec=20min
ExecStart=/bin/bash $MANAGER __cert-renew
EOF
    self_publish "$SELF_DIR/work/cert.service" "$SELF_RENEW_SERVICE" 644 || return 1
    cat > "$SELF_DIR/work/cert.timer" <<'EOF'
# vless-reality-self managed unit
[Unit]
Description=VLESS REALITY isolated certificate renewal
[Timer]
OnCalendar=*-*-* 03,15:00:00
RandomizedDelaySec=3600
Persistent=true
[Install]
WantedBy=timers.target
EOF
    self_publish "$SELF_DIR/work/cert.timer" "$SELF_RENEW_TIMER" 644 || return 1
    cat > "$SELF_DIR/work/cert-alert.service" <<EOF
# vless-reality-self managed unit
[Unit]
Description=VLESS REALITY certificate alert
[Service]
Type=oneshot
ExecStart=/bin/bash $MANAGER __cert-alert
EOF
    self_publish "$SELF_DIR/work/cert-alert.service" "${SELF_RENEW_SERVICE%.service}-alert.service" 644 || return 1
    systemctl daemon-reload && systemctl enable --now vless-reality-cert.timer
}
self_cert_alert() {
    need_root
    self_exists || return 1
    local domain hook=/etc/vless-reality-cert-alert
    domain="$(self_state domain)" || return 1
    logger -p daemon.err -t vless-reality-cert -- "证书/DNS 监测异常或证书到期预警：$domain；请检查 journalctl -u vless-reality-cert。"
    if [[ -x "$hook" && -f "$hook" && ! -L "$hook" && "$(stat -c %u "$hook")" == 0 \
        && "$(stat -c %a "$hook")" =~ ^[57]00$ ]]; then "$hook" "$domain"; fi
}
self_cert_renew() (
    need_root
    self_exists || return 1
    exec 8> "$SELF_DIR/operation.lock"; flock -x 8 || return 1
    local domain rc=0
    domain="$(self_state domain)" || return 1
    if ! self_dns_check "$domain" > "$SELF_DIR/logs/dns-check.log" 2>&1; then
        logger -p daemon.err -t vless-reality-cert -- "DNS 与当前 VPS 不符或无法验证：$domain；未修改 DNS，需管理员检查。"
        rc=1
    fi
    local dns_result=0
    security_dns_changed "$domain" > "$SELF_DIR/logs/dns-baseline-check.log" 2>&1 || dns_result=$?
    if (( dns_result==2 )); then
        logger -p daemon.err -t vless-reality-cert -- "DNS 记录与已确认基线不同：$domain；未改 DNS、未封禁连接。"
        rc=1
    elif (( dns_result!=0 )); then logger -p daemon.warning -t vless-reality-cert -- "DNS 基线未验证：$domain；请运行 security-check 核对。"; fi
    self_certbot renew --non-interactive --quiet --cert-name "$domain" > "$SELF_DIR/logs/renew.log" 2>&1 || rc=1
    if ! self_wait_tls "$domain"; then rc=1; fi
    if ! openssl x509 -in "$SELF_DIR/acme/live/$domain/cert.pem" -checkend 1209600 -noout; then
        self_cert_alert
        rc=1
    fi
    local result=passed tmp
    (( rc == 0 )) || result=failed
    tmp="$(mktemp "$SELF_DIR/.renew.XXXXXX")" || return 1
    jq -n --arg domain "$domain" --arg result "$result" --arg time "$(date -u +%FT%TZ)" \
        '{domain:$domain,result:$result,time:$time}' > "$tmp" && mv "$tmp" "$SELF_DIR/renew-status.json" || return 1
    if (( rc )); then logger -p daemon.err -t vless-reality-cert -- "证书续期或 DNS 安全监测失败：$domain；请以 root 检查项目私有日志。"; fi
    return "$rc"
)
self_renew_test() {
    local domain="$1" result=failed tmp
    [[ -x "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx" ]] && self_file_owned "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx" && self_certbot renew --dry-run --non-interactive --cert-name "$domain" > "$SELF_DIR/logs/renew-test.log" 2>&1 \
        && "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx" >> "$SELF_DIR/logs/renew-test.log" 2>&1 \
        && self_wait_tls "$domain" && result=passed
    tmp="$(mktemp "$SELF_DIR/.renew.XXXXXX")" || return 1
    if ! jq -n --arg domain "$domain" --arg result "$result" --arg date "$(date -u +%FT%TZ)" \
        '{domain:$domain,result:$result,time:$date}' > "$tmp" || ! mv -f "$tmp" "$SELF_DIR/renew-test.json"; then
        rm -f -- "$tmp"; return 1
    fi
    [[ "$result" == passed ]]
}
self_read_cf_token() {
    local source="${1:-}" token
    export -n token # 不继承调用者同名变量的 export 属性。
    if [[ -n "$source" ]]; then
        if [[ ! -f "$source" || -L "$source" || "$(stat -c %u "$source")" != 0 || "$(stat -c %a "$source")" != 600 ]]; then
            warn '新凭据源文件必须为 root 所有、权限 600 的普通文件。' >&2; return 1
        fi
        token="$(sed -n 's/^dns_cloudflare_api_token *= *\([A-Za-z0-9_-]*\) *$/\1/p' "$source")" || return 1
    else
        [[ -t 0 ]] || { warn '非交互更换请设置 VLESS_CF_CREDENTIALS 为新凭据文件路径；不要将 Token 放入命令参数。' >&2; return 1; }
        read -r -s -p '新的 Cloudflare API Token（对应 Zone 的 DNS Edit + Zone Read，不回显）：' token || { printf '\n' >&2; return 1; }
        printf '\n' >&2
    fi
    [[ "$token" =~ ^[A-Za-z0-9_-]{20,200}$ ]] || { warn '新 Token 格式无效，未修改。' >&2; return 1; }
    printf '%s' "$token"
}
self_cf_renewal_binding() {
    local directory="$SELF_DIR/acme/renewal" path="$SELF_DIR/acme/renewal/$SNI.conf"
    [[ -d "$directory" && ! -L "$directory" && -f "$path" && ! -L "$path" && "$(stat -c %u "$path")" == 0 ]] || return 1
    python3 - "$path" "$SELF_DIR/cloudflare.ini" <<'PY_CF_BINDING'
import configparser, pathlib, sys
try:
    conf = configparser.RawConfigParser()
    conf.read_string("[lineage]\n" + pathlib.Path(sys.argv[1]).read_text())
    params = conf["renewalparams"]
    assert params.get("authenticator") == "dns-cloudflare"
    assert params.get("dns_cloudflare_credentials") == sys.argv[2]
except Exception:
    sys.exit(1)
PY_CF_BINDING
}
self_cf_token_probe() {
    local domain="$1" email="$2" credentials="$3" directory="$4" logs="$5"
    # 全新账户和目录，避免复用旧 ACME 授权而让无权限的新 Token 误通过。
    install -d -m 700 "$directory/acme" "$directory/work" || return 1
    certbot certonly --dry-run --non-interactive --agree-tos --email "$email" \
        --server https://acme-staging-v02.api.letsencrypt.org/directory \
        --dns-cloudflare --dns-cloudflare-credentials "$credentials" --dns-cloudflare-propagation-seconds 60 \
        --preferred-challenges dns-01 --cert-name "$domain" -d "$domain" --key-type ecdsa --no-directory-hooks \
        --config /dev/null --config-dir "$directory/acme" --work-dir "$directory/work" --logs-dir "$logs"
}
self_cf_token_rotate() (
    need_root
    [[ $- != *x* ]] || fail '凭据更换禁止使用 bash -x。'
    [[ $# == 0 ]] || fail '用法：cert token（隐藏输入，或用 VLESS_CF_CREDENTIALS 指定凭据源文件）'
    local token current_token email backup expected_domain expected_self probe_logs='' log_file='' changed=0 committed=0 rc rollback_ok=1
    export -n token current_token
    # 只读预检后收集输入，不让停留在提示符上的会话占用自动续期锁。
    load_metadata
    if [[ "$NODE_MODE" != self ]] || ! self_exists; then fail 'Token 更换仅用于自有域名模式。'; fi
    [[ -f "$SELF_DIR/state.json" && ! -L "$SELF_DIR/state.json" && "$(self_state method)" == cloudflare ]] || fail '此节点不是 Cloudflare DNS-01 模式。'
    expected_domain="$SNI"
    expected_self="$(stat -c '%d:%i' "$SELF_DIR")" || fail '安装目录发生变化，请重新执行。'
    say "当前证书域名：$expected_domain"
    token="$(self_read_cf_token "${VLESS_CF_CREDENTIALS:-}")" || fail '未取得有效的新 Token，未修改。'
    say '新 Token 已读取；如有正在执行的节点或续期任务，将等待它完成。'
    self_operation_lock; load_metadata
    [[ "$NODE_MODE" == self ]] || fail 'Token 更换仅用于自有域名模式。'
    [[ "$SNI" == "$expected_domain" && "$expected_self" == "$(stat -c '%d:%i' "$SELF_DIR" 2>/dev/null)" ]] || fail '等待输入期间域名或安装目录已改变，请重新执行；未修改。'
    if ! self_managed_paths_ok || ! self_cleanup_preflight; then fail '资源或凭据归属异常，未修改。'; fi
    [[ "$(self_state method)" == cloudflare && "$(self_state domain)" == "$SNI" ]] || fail '此节点不是使用 Cloudflare DNS-01 的当前自有域名。'
    [[ -f "$SELF_DIR/cloudflare.ini" && ! -L "$SELF_DIR/cloudflare.ini" && "$(stat -c %u "$SELF_DIR/cloudflare.ini")" == 0 ]] || fail '原凭据缺失或归属异常，未修改。'
    self_cf_renewal_binding || fail '保存的续期配置未指向本项目 Cloudflare 凭据，未修改。'
    [[ "$(stat -c %d "$SELF_DIR/work")" == "$(stat -c %d "$SELF_DIR")" ]] || fail '私有工作目录跨文件系统，无法安全更换凭据。'
    local path target
    for path in "$SELF_DIR/renew-test.json" "$SELF_DIR/logs/renew-test.log"; do
        if [[ -e "$path" || -L "$path" ]]; then
            [[ -f "$path" && ! -L "$path" && "$(stat -c %u "$path")" == 0 ]] || fail '续期记录路径异常，未修改。'
        fi
    done
    if [[ ! -x "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx" ]] || ! self_file_owned "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx"; then fail '续期 reload hook 异常，未修改。'; fi
    if ! systemctl is-enabled --quiet vless-reality-cert.timer || ! systemctl is-active --quiet vless-reality-cert.timer; then fail '自动续期 timer 未就绪，请先恢复续期任务。'; fi
    say '检查当前证书、网站和自动续期配置…'
    self_wait_tls "$SNI" || fail '当前网站或证书基线异常，未更换 Token。'
    email="$(self_state email)" || fail '缺少原证书通知邮箱。'
    current_token="$(self_read_cf_token "$SELF_DIR/cloudflare.ini" 2>/dev/null)" || fail '原凭据格式异常，未修改。'
    if [[ "$token" == "$current_token" ]]; then
        unset token current_token; fail '新 Token 与当前相同，未执行更换；请提供不同的新 Token。'
    fi
    backup="$(mktemp -d "$SELF_DIR/work/token-backup.XXXXXX")" || return 1
    if ! cp -a "$SELF_DIR/cloudflare.ini" "$backup/old.ini" || ! cp -a "$SELF_DIR/files.sha256" "$backup/files.sha256" \
        || ! cp -a "$SELF_DIR/acme/renewal/$SNI.conf" "$backup/renewal.conf"; then
        rm -rf -- "$backup"; fail '凭据备份失败，未修改。'
    fi
    for path in "$SELF_DIR/renew-test.json" "$SELF_DIR/logs/renew-test.log"; do
        if [[ -f "$path" ]] && ! cp -a "$path" "$backup/${path##*/}"; then
            rm -rf -- "$backup"; fail '续期记录备份失败，未修改。'
        fi
    done
    trap 'rc=$?; trap - EXIT; trap "" HUP INT TERM
        if (( ! committed && changed )); then
            if ! cp -a "$backup/old.ini" "$backup/restore.ini" || ! mv -f -- "$backup/restore.ini" "$SELF_DIR/cloudflare.ini" \
                || ! cp -a "$backup/files.sha256" "$SELF_DIR/files.sha256"; then rollback_ok=0; fi
            cp -a "$backup/renewal.conf" "$SELF_DIR/acme/renewal/$SNI.conf" || rollback_ok=0
            for path in renew-test.json renew-test.log; do
                target="$SELF_DIR/$path"; [[ "$path" != renew-test.log ]] || target="$SELF_DIR/logs/$path"
                if [[ -f "$backup/$path" ]]; then cp -a "$backup/$path" "$target" || rollback_ok=0
                else rm -f -- "$target" || rollback_ok=0; fi
            done
        fi
        if ! self_scrub_logs "$backup/old.ini" "$backup/new.ini"; then
            warn "日志脱敏失败，保留 root 专用备份：$backup" >&2; exit 1
        fi
        if (( ! rollback_ok )); then warn "Token 回滚失败，保留备份：$backup" >&2; exit 1; fi
        [[ -z "$probe_logs" ]] || rm -rf -- "$probe_logs" || exit 1
        rm -rf -- "$backup" || exit 1
        exit "$rc"' EXIT
    trap 'exit 129' HUP
    trap 'exit 130' INT
    trap 'exit 143' TERM
    printf 'dns_cloudflare_api_token = %s\n' "$token" > "$backup/new.ini" || fail '新凭据暂存失败，未修改。'
    unset token current_token
    chmod 600 "$backup/new.ini" || fail '新凭据权限设置失败。'
    probe_logs="$(mktemp -d "$SELF_DIR/logs/token-probe.XXXXXX")" || fail '测试日志目录创建失败。'
    log_file="$(mktemp "$SELF_DIR/logs/token-change.XXXXXX")" || fail '测试日志创建失败。'
    say '验证新 Token 的实际 DNS-01 权限（等待 DNS 传播，通常至少 60 秒）…'
    self_cf_token_probe "$SNI" "$email" "$backup/new.ini" "$backup/probe" "$probe_logs" > "$log_file" 2>&1 \
        || fail "新 Token 的 DNS-01 验证失败，原凭据保留；脱敏日志：$log_file"
    cp -a "$backup/new.ini" "$backup/publish.ini" || fail '新凭据发布暂存失败。'
    # shellcheck disable=SC2034 # EXIT trap 读取提交状态。
    changed=1
    self_publish "$backup/publish.ini" "$SELF_DIR/cloudflare.ini" 600 || fail '凭据或归属记录发布失败，正在回滚。'
    say '新 Token 的 DNS-01 已通过，正在验证原自动续期流程（可能再次等待 DNS 传播）…'
    if ! self_renew_test "$SNI"; then
        [[ ! -f "$SELF_DIR/logs/renew-test.log" ]] || cat "$SELF_DIR/logs/renew-test.log" >> "$log_file"
        fail "原续期流程或 Nginx reload hook 验证失败，正在回滚；脱敏日志：$log_file"
    fi
    if ! cmp -s "$backup/renewal.conf" "$SELF_DIR/acme/renewal/$SNI.conf" || ! self_cf_renewal_binding \
        || ! systemctl is-enabled --quiet vless-reality-cert.timer || ! systemctl is-active --quiet vless-reality-cert.timer; then
        fail '续期配置或 timer 复核失败，正在回滚。'
    fi
    self_scrub_logs "$backup/old.ini" "$backup/new.ini" || fail '日志脱敏失败，正在回滚。'
    # shellcheck disable=SC2034 # EXIT trap 读取提交状态。
    committed=1
    if ! rm -rf -- "$probe_logs" "$backup" || ! rm -f -- "$log_file"; then fail '新 Token 已验证并应用，但临时文件清理失败。'; fi
    trap - EXIT HUP INT TERM
    ok 'Cloudflare Token 已更换；新 DNS-01、原续期 dry-run 和 Nginx reload hook 均通过。'
    say '自动续期将使用新 Token；现有证书和节点信息不变，Xray 未重启。确认成功后再到 Cloudflare 撤销旧 Token。'
)
cert_status() {
    self_exists || { warn '未发现本脚本的自有域名证书。'; return 1; }
    local domain
    domain="$(self_state domain)" || return 1
    say "证书域名：$domain"
    openssl x509 -in "$SELF_DIR/acme/live/$domain/cert.pem" -noout -issuer -enddate -checkhost "$domain" || return 1
    if systemctl is-enabled --quiet vless-reality-cert.timer && systemctl is-active --quiet vless-reality-cert.timer; then
        ok '续期任务：已启用且运行中（每日两次，带随机延迟）'
    else warn '失败：证书续期 timer 未启用或未运行。'; fi
    if [[ ! -x "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx" ]] || ! self_file_owned "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx"; then warn '失败：证书 reload hook 缺失或已被修改。'; fi
    if [[ -f "$SELF_DIR/renew-status.json" ]]; then jq -r '"最近自动续期：\(.result) / \(.time)"' "$SELF_DIR/renew-status.json"; fi
    if [[ -f "$SELF_DIR/renew-test.json" ]]; then jq -r '"最近续期测试：\(.result) / \(.time) / \(.domain)"' "$SELF_DIR/renew-test.json"; else warn '未验证：尚无续期测试记录。'; fi
    if self_tls_check "$domain" 127.0.0.1:8443 && self_loaded_cert_matches "$domain"; then ok 'Nginx 证书加载：有效且匹配域名'; else warn '失败：Nginx TLS/证书检查未通过'; fi
    if ! openssl x509 -in "$SELF_DIR/acme/live/$domain/cert.pem" -checkend 1209600 -noout >/dev/null; then warn '警告：证书不足 14 天有效期。'; fi
}
cert_command() {
    need_root
    [[ $# -le 1 ]] || fail '用法：cert [status|renew-test|token]；不要把 Token 放入命令参数'
    self_exists || fail '仅自有域名模式有本脚本管理的证书。'
    case "${1:-status}" in
        status) cert_status ;;
        token) shift; self_cf_token_rotate "$@" ;;
        renew-test) if ( exec 8> "$SELF_DIR/operation.lock"; flock -x 8; self_renew_test "$(self_state domain)" ); then ok '证书续期 dry-run 和 Nginx reload hook 均通过。';
            else fail "续期验证失败；详见 $SELF_DIR/logs/renew-test.log（root 专用）。"; fi ;;
        *) fail '用法：cert [status|renew-test|token]' ;;
    esac
}
website_status() {
    need_root; load_metadata
    [[ "$NODE_MODE" == self ]] || fail '此命令仅用于自有域名模式。'
    local SELF_CHECK_FAILURES=0
    say "网站：https://$SNI（本机 127.0.0.1:8443）"
    website_settings_line
    self_report 'Nginx 服务运行' systemctl is-active --quiet nginx
    self_report '8443 仅回环监听' self_listener_check
    self_report 'TLS 1.3 / X25519 / H2 与证书' self_tls_check "$SNI" 127.0.0.1:8443
    self_report "首页 HTTP/2 $(self_expected_code)，无跳转" self_http_check "$SNI" 127.0.0.1 8443
    (( SELF_CHECK_FAILURES == 0 ))
}
website_usage() {
    fail "用法：$(cmd_name) website [status] | website mode normal|minimal | website limit on [每连接速率 同时连接数 每秒请求数] | website limit off"
}
# 回落限流开启时不填参数的默认值（允许的最小值）。
WEBSITE_LIMIT_RATE=8k WEBSITE_LIMIT_CONN=4 WEBSITE_LIMIT_REQ=1
# 菜单 18：查看网站状态，切换网页模式与回落限流；修改都经过 website_setting 的检查与失败回滚。
website_menu() {
    need_root
    load_metadata
    [[ "$NODE_MODE" == self ]] || fail '网站管理仅适用于自有域名模式。'
    local answer rate conn req
    website_settings_line
    say '  1. 查看网站状态（TLS / 证书 / 首页检查）'
    say '  2. 网页模式改为 normal（显示随机网页）'
    say '  3. 网页模式改为 minimal（访问域名返回 404，不显示网页）'
    say "  4. 开启回落限流（最小默认值：每连接 ${WEBSITE_LIMIT_RATE}/s，同时 ${WEBSITE_LIMIT_CONN} 个连接，每秒 ${WEBSITE_LIMIT_REQ} 个请求）"
    say '  5. 开启回落限流（自定义数值）'
    say '  6. 关闭回落限流'
    say ' 00. 返回'
    read -r -p '请选择 [1-6，回车返回]：' answer || return 0
    case "$answer" in
        1) website_command status ;;
        2) website_command mode normal ;;
        3) website_command mode minimal ;;
        4) website_command limit on ;;
        5)
            read -r -p "每连接速率（8k–1g，如 64k、1m；回车 $WEBSITE_LIMIT_RATE）：" rate || return 0
            read -r -p "同时连接数（4–1024；回车 $WEBSITE_LIMIT_CONN）：" conn || return 0
            read -r -p "每秒请求数（1–1000；回车 $WEBSITE_LIMIT_REQ）：" req || return 0
            website_command limit on "${rate:-$WEBSITE_LIMIT_RATE}" "${conn:-$WEBSITE_LIMIT_CONN}" "${req:-$WEBSITE_LIMIT_REQ}" ;;
        6) website_command limit off ;;
        *) return 0 ;;
    esac
}
website_command() {
    case "${1:-status}" in
        status) [[ $# -le 1 ]] || website_usage; website_status ;;
        mode)
            [[ $# == 2 && "$2" =~ ^(normal|minimal)$ ]] || website_usage
            website_setting mode "$2" ;;
        limit)
            case "${2:-}" in
                on)
                    [[ $# == 2 || $# == 5 ]] || website_usage
                    website_setting limit on "${3:-$WEBSITE_LIMIT_RATE}" "${4:-$WEBSITE_LIMIT_CONN}" "${5:-$WEBSITE_LIMIT_REQ}" ;;
                off) [[ $# == 2 ]] || website_usage; website_setting limit off ;;
                *) website_usage ;;
            esac ;;
        *) website_usage ;;
    esac
}
# 修改网页模式或回落限流：只重写并重载本脚本的 Nginx 站点，不改动 Xray（节点交给面板托管时同样适用）。
# 先核对当前基线，备份站点、state.json 与归属清单；新配置的 TLS、首页状态码、SNI/Host 检查未通过时回滚。
# 设置与限流区域都在本脚本的 state.json 和站点文件内，卸载时随之删除。
website_setting() (
    need_root; self_operation_lock; load_metadata
    [[ "$NODE_MODE" == self ]] || fail '网页模式和回落限流仅适用于自有域名模式。'
    local kind="$1" action="$2" filter description backup committed=0 rc current tmp
    case "$kind/$action" in
        mode/*)
            [[ "$(self_site_mode)" != "$action" ]] || { ok "网页模式已是 $action，无需修改。"; return 0; }
            filter='.site_mode = $mode'
            if [[ "$action" == minimal ]]; then description='网页模式已改为 minimal：访问域名返回 404，不再显示网页。'
            else description='网页模式已改为 normal：恢复显示随机网页。'; fi ;;
        limit/on)
            website_limit_valid "$3" "$4" "$5" \
                || fail '回落限流参数无效：每连接速率 8k–1g（如 64k、1m），同时连接数 4–1024，每秒请求数 1–1000。'
            current="$(self_site_limit)"
            [[ "$current" != "$3 $4 $5" ]] || { ok '回落限流已按相同参数开启，无需修改。'; return 0; }
            filter='.site_limit = {rate: $rate, conn: ($conn | tonumber), req: ($req | tonumber)}'
            description="回落限流已开启：每连接 $3/s，同时连接 $4，每秒请求 $5（超出返回 503）。" ;;
        limit/off)
            [[ -n "$(self_site_limit)" ]] || { ok '回落限流未开启，无需修改。'; return 0; }
            filter='del(.site_limit)'
            description='回落限流已关闭。' ;;
        *) fail '未知的网站设置。' ;;
    esac
    self_cleanup_preflight || fail '自有域名资源已改变或被共享，未修改。'
    systemctl is-active --quiet nginx || fail 'Nginx 当前未运行，请先恢复原网站。'
    self_wait_tls "$SNI" || fail '当前网站 TLS/证书/首页基线未通过，未修改。'
    backup="$(mktemp -d "$SELF_DIR/work/website-backup.XXXXXX")" || exit 1
    if ! cp -a "$SELF_SITE" "$backup/site.conf" || ! cp -a "$SELF_DIR/state.json" "$SELF_DIR/files.sha256" "$backup/"; then
        rm -rf -- "$backup"; fail '网站设置备份失败，未修改。'
    fi
    trap 'rc=$?; trap - EXIT
        if (( ! committed )); then
            if ! cp -a "$backup/site.conf" "$SELF_SITE" || ! cp -a "$backup/state.json" "$backup/files.sha256" "$SELF_DIR/" || ! self_nginx_apply; then
                warn "网站设置回滚失败，保留备份：$backup" >&2; exit 1
            fi
        fi
        rm -rf -- "$backup"; exit "$rc"' EXIT
    tmp="$backup/state.next"
    if ! jq --arg mode "$action" --arg rate "${3:-}" --arg conn "${4:-0}" --arg req "${5:-0}" "$filter" "$SELF_DIR/state.json" > "$tmp" \
        || ! chmod 600 "$tmp" || ! mv -f -- "$tmp" "$SELF_DIR/state.json" || ! self_track "$SELF_DIR/state.json"; then
        fail '无法保存网站设置，正在恢复。'
    fi
    SELF_METHOD="$(self_state method)"
    if ! self_nginx_write "$SNI" || ! self_nginx_apply; then fail 'Nginx 站点配置应用失败，正在恢复。'; fi
    self_wait_security "$SNI" || fail '新设置的 HTTPS、首页状态码或 SNI/Host 检查未通过，正在恢复。'
    # shellcheck disable=SC2034 # EXIT trap 读取提交状态。
    committed=1
    ok "$description"
    say '只重载了 Nginx；Xray、节点参数和证书均未改变。'
)
self_prepare() {
    local active=false enabled=false had_nginx=false token=''
    systemctl is-active --quiet nginx && active=true
    systemctl is-enabled --quiet nginx && enabled=true
    command -v nginx >/dev/null && had_nginx=true
    if [[ "$had_nginx" == true && "$active" == false ]] && self_nginx_shared; then
        fail 'Nginx 已有启用站点但服务未运行；请先处理已有站点，避免启动未审查的公网入口。'
    fi
    SELF_STARTED=1
    install -d -m 700 "$SELF_DIR" "$SELF_DIR/logs" "$SELF_DIR/work" "$SELF_DIR/acme"
    printf 'vless-reality-self-v1\n' > "$SELF_DIR/.owned"
    : > "$SELF_DIR/files.sha256"
    : > "$SELF_DIR/cli.ini"
    self_track "$SELF_DIR/cli.ini"
    jq -n --arg domain "$SNI" --arg method "$SELF_METHOD" --arg email "$SELF_EMAIL" \
        --argjson active "$active" --argjson enabled "$enabled" --argjson had "$had_nginx" \
        '{domain:$domain,method:$method,email:$email,nginx_active:$active,nginx_enabled:$enabled,had_nginx:$had}' > "$SELF_DIR/state.json"
    self_track "$SELF_DIR/state.json"
    if [[ "$SELF_METHOD" == cloudflare ]]; then
        if [[ -n "$SELF_CREDENTIALS" ]]; then
            [[ -f "$SELF_CREDENTIALS" && ! -L "$SELF_CREDENTIALS" && "$(stat -c %u "$SELF_CREDENTIALS")" == 0 \
                && "$(stat -c %a "$SELF_CREDENTIALS")" == 600 ]] || fail 'Cloudflare 凭据文件必须为 root 所有的 600 普通文件。'
            token="$(sed -n 's/^dns_cloudflare_api_token *= *\([A-Za-z0-9_-]*\) *$/\1/p' "$SELF_CREDENTIALS")"
        else
            [[ -t 0 ]] || fail '非交互 DNS-01 需要设置 VLESS_CF_CREDENTIALS 为 root:600 凭据文件路径。'
            read -r -s -p 'Cloudflare API Token（仅此 Zone 的 DNS Edit + Zone Read，不回显）：' token || fail '已取消。'
            say
        fi
        [[ "$token" =~ ^[A-Za-z0-9_-]{20,200}$ ]] || fail 'Cloudflare Token 格式无效。'
        printf 'dns_cloudflare_api_token = %s\n' "$token" > "$SELF_DIR/cloudflare.ini"
        chmod 600 "$SELF_DIR/cloudflare.ini"
        unset token
        self_track "$SELF_DIR/cloudflare.ini"
    fi
    self_extra_dependencies || fail '自有域名依赖安装失败。'
    # 前置预检之后再复核，避免依赖安装期间 DNS 改变仍继续签发。
    self_dns_check "$SNI" || fail '部署期间 DNS 复核未通过，正在回滚；请核对域名解析。'
    curl --version | grep -q HTTP2 || fail '系统 curl 必须支持 HTTP/2。'
    # 只处理本次新安装软件包创建的默认入口，预存站点不动。
    if [[ "$had_nginx" == false && -L /etc/nginx/sites-enabled/default ]]; then
        readlink /etc/nginx/sites-enabled/default > "$SELF_DIR/default-target"
        self_track "$SELF_DIR/default-target"
        rm -- /etc/nginx/sites-enabled/default
    fi
    nginx -T 2>&1 | grep -F 'include /etc/nginx/conf.d/*.conf;' >/dev/null || fail 'Nginx 主配置未包含 conf.d/*.conf，未修改已有主配置。'
    self_site_write || fail '本地静态网页生成失败；安装将回滚。'
    if [[ "$SELF_METHOD" == http ]]; then
        if ! { self_nginx_write "$SNI" no && self_nginx_apply; }; then fail 'HTTP-01 验证入口启动失败。'; fi
        self_http_challenge_check "$SNI" "$SERVER_IP" || fail 'HTTP-01 的公网地址回访失败；请检查 TCP 80 安全组、防火墙和路由。'
    fi
    self_issue_cert "$SNI" || fail "LE 证书申请失败；详见 $SELF_DIR/logs/issue.log。"
    if ! { self_nginx_write "$SNI" && self_nginx_apply; }; then fail 'Nginx HTTPS 配置或启动失败。'; fi
    systemctl enable nginx || fail '无法启用 Nginx 开机启动。'
    if ! { self_wait_tls "$SNI" && self_listener_check; }; then fail '本地 TLS 1.3 / X25519 / H2 / 证书 / HTTP 200 检查失败。'; fi
    self_reload_hook_write || fail '自动续期 hook 配置失败。'
    self_renew_test "$SNI" || fail '证书续期 dry-run 或 reload hook 失败。'
    self_timer_write || fail '自动续期任务配置失败。'
    if ! { systemctl is-enabled --quiet vless-reality-cert.timer && systemctl is-active --quiet vless-reality-cert.timer; }; then fail '续期 timer 未实际生效。'; fi
    security_dns_baseline "$SNI" || warn '警告：无法保存一致的 DNS 安全基线；安装后请运行 security-check 核对。'
    ok '证书自动续期配置成功（dry-run 与 reload hook 已验证）。'
}
install_self() (
    need_root
    trap finish_install EXIT
    [[ $- != *x* ]] || fail '包含 DNS 凭据的安装禁止使用 bash -x。'
    [[ $# -le 7 ]] || fail '用法：install-self [域名] [cloudflare|http] [邮箱] [名称] [TFO:on|off] [加密:on|off] [模式]'
    [[ $# -lt 7 || "${6:-off}" == on ]] || fail '指定加密模式时须同时开启 VLESS Encryption。'
    NODE_MODE=self
    self_nginx_version_gate
    local domain="${1:-}" method="${2:-}" email="${3:-}" name="${4:-Reality-Self}" tfo="${5:-off}" enc="${6:-off}" mode="${7:-native}" answer args=()
    if [[ -z "$domain" ]]; then
        [[ -t 0 ]] || fail '请指定自有域名。'
        self_prompt_domain || { say '已取消安装。'; return 0; }
        domain="$SELF_INPUT_DOMAIN"
        read -r -p '证书验证 [cloudflare DNS-01 / http HTTP-01]（回车 cloudflare）：' method || fail '已取消。'
        method="${method:-cloudflare}"
        read -r -p 'LE 通知邮箱：' email || fail '已取消。'
        read -r -p '节点名称（回车 Reality-Self）：' answer || fail '已取消。'
        name="${answer:-Reality-Self}"
        if confirm '是否开启 TCP Fast Open？默认关闭 [y/N]：'; then tfo=on; fi
        if confirm '是否开启 VLESS Encryption？默认关闭 [y/N]：'; then
            enc=on; show_vlessenc_modes
            read -r -p '选择模式（回车 native）：' mode || fail '已取消。'
            mode="${mode:-native}"
        fi
        say "自有域名 $domain；公网 443 → 本机 8443；证书方式 $method。"
        confirm '同意 LE 服务条款并开始安装？[y/N]：' || return 0
    fi
    SELF_METHOD="$method"; SELF_EMAIL="$email"; SELF_CREDENTIALS="${VLESS_CF_CREDENTIALS:-}"
    domain="${domain,,}"
    args=(443 "$domain" "$name" "$tfo" "$enc")
    [[ "$enc" != on ]] || args+=("$mode")
    install_node "${args[@]}"
)

self_cleanup_preflight() {
    [[ -e "$SELF_DIR" || -L "$SELF_DIR" ]] || return 0
    self_exists || { warn '自有域名目录无有效归属记录，未删除。' >&2; return 1; }
    [[ -f "$SELF_DIR/files.sha256" && ! -L "$SELF_DIR/files.sha256" ]] || return 1
    local _sum path reference entry
    for path in "$SELF_WEB" "$SELF_DIR/acme" "$SELF_DIR/logs" "$SELF_DIR/work"; do
        [[ ! -L "$path" ]] || { warn "管理目录已变成符号链接，保留：$path" >&2; return 1; }
    done
    while read -r _sum path; do
        case "$path" in
            "$SELF_POLICY"|"$SELF_SITE"|"$SELF_WEB/index.html"|"$SELF_DIR/cli.ini"|"$SELF_DIR/state.json"|"$SELF_DIR/default-target"|"$SELF_DIR/cloudflare.ini"|"$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx"|"$SELF_RENEW_SERVICE"|"$SELF_RENEW_TIMER"|"${SELF_RENEW_SERVICE%.service}-alert.service") ;;
            *) warn '归属清单中出现未知路径，未继续清理。' >&2; return 1 ;;
        esac
        self_file_owned "$path" || { warn "文件已被修改或不是普通文件，保留：$path" >&2; return 1; }
    done < "$SELF_DIR/files.sha256"
    for path in "$SELF_SITE" "$SELF_RENEW_SERVICE" "$SELF_RENEW_TIMER" "${SELF_RENEW_SERVICE%.service}-alert.service"; do
        self_file_owned "$path" || return 1
    done
    for entry in "$SELF_DIR"/* "$SELF_DIR"/.[!.]*; do
        [[ -e "$entry" || -L "$entry" ]] || continue
        case "${entry##*/}" in
            .owned|.receipt.??????|.renew.??????|files.sha256|cli.ini|state.json|cloudflare.ini|default-target|renew-test.json|renew-status.json|network-check.json|security-last.json|security-dns.json|operation.lock|acme|logs|work) ;;
            *) warn "自有域名目录含有未知文件，已保留：$entry" >&2; return 1 ;;
        esac
    done
    if [[ -d "$SELF_WEB" ]]; then
        while IFS= read -r path; do
            case "$path" in "$SELF_WEB/index.html"|"$SELF_WEB/.well-known"|"$SELF_WEB/.well-known/acme-challenge"|"$SELF_WEB/.well-known/acme-challenge/"*) ;;
                *) warn "网站目录有其他数据，已保留：$path" >&2; return 1 ;; esac
        done < <(find "$SELF_WEB" -mindepth 1 -print)
    fi
    # 检测常见 Web 服务是否引用了本项目网站或证书，防止删除共享资源。
    for entry in /etc/nginx /etc/apache2 /etc/caddy /etc/haproxy; do
        [[ -d "$entry" ]] || continue
        while IFS= read -r reference; do
            [[ "$reference" == "$SELF_SITE" ]] || { warn "其他配置引用自有域名资源，已保留：$reference" >&2; return 1; }
        done < <(grep -rlF -e "$SELF_DIR/acme" -e "$SELF_WEB" "$entry" 2>/dev/null || true)
    done
}
self_nginx_shared() {
    local entry
    for entry in /etc/nginx/conf.d/*.conf /etc/nginx/sites-enabled/*; do
        [[ -e "$entry" || -L "$entry" ]] || continue
        [[ "$entry" == "$SELF_SITE" ]] || return 0
    done
    return 1
}
self_cleanup() (
    [[ -e "$SELF_DIR" || -L "$SELF_DIR" ]] || return 0
    self_cleanup_preflight || return 1
    if (( SELF_OPERATION_LOCKED == 0 )); then
        exec 8> "$SELF_DIR/operation.lock"
        flock -x 8 || return 1
    fi
    self_cleanup_preflight || return 1
    local unit active=false enabled=false
    active="$(self_state nginx_active)" || return 1
    enabled="$(self_state nginx_enabled)" || return 1
    # 先停专用续期任务，绝不操作共享的 certbot.timer。
    for unit in vless-reality-cert.timer vless-reality-cert.service vless-reality-cert-alert.service; do
        if systemctl is-active --quiet "$unit"; then systemctl stop "$unit" || return 1; fi
        if systemctl is-failed --quiet "$unit"; then systemctl reset-failed "$unit" || return 1; fi
    done
    if systemctl is-enabled --quiet vless-reality-cert.timer 2>/dev/null; then systemctl disable vless-reality-cert.timer || return 1; fi
    if [[ -f "$SELF_SITE" ]]; then
        cp -a "$SELF_SITE" "$SELF_DIR/work/site-before-cleanup"
        rm -- "$SELF_SITE" || return 1
    fi
    if [[ "$active" == false ]] && ! self_nginx_shared; then
        if systemctl is-active --quiet nginx; then systemctl stop nginx || return 1; fi
        if [[ "$enabled" == false ]] && systemctl is-enabled --quiet nginx; then systemctl disable nginx || return 1; fi
    elif systemctl is-active --quiet nginx; then
        [[ "$active" != false ]] || warn 'Nginx 现由其他站点共享，保留它的运行及开机状态。' >&2
        if ! nginx -t || ! systemctl reload nginx; then
            if [[ -f "$SELF_DIR/work/site-before-cleanup" ]]; then cp -a "$SELF_DIR/work/site-before-cleanup" "$SELF_SITE"; fi
            warn 'Nginx 移除站点后重载失败，已恢复站点；保留全部证书供修复。' >&2
            return 1
        fi
    fi
    if [[ -f "$SELF_DIR/default-target" && ! -e /etc/nginx/sites-enabled/default && ! -L /etc/nginx/sites-enabled/default ]]; then
        ln -s "$(< "$SELF_DIR/default-target")" /etc/nginx/sites-enabled/default || return 1
    fi
    rm -f -- "$SELF_RENEW_SERVICE" "$SELF_RENEW_TIMER" "${SELF_RENEW_SERVICE%.service}-alert.service" || return 1
    systemctl daemon-reload || return 1
    # 专用目录在创建时必须不存在，且上面已验证归属、额外数据和共享引用。
    if awk -v path="$SELF_POLICY" 'substr($0,67)==path {found=1} END {exit !found}' "$SELF_DIR/files.sha256"; then
        self_file_owned "$SELF_POLICY" && rm -f -- "$SELF_POLICY" || return 1
    fi
    rm -rf -- "$SELF_WEB" "$SELF_DIR" || return 1
    [[ ! -e "$SELF_SITE" && ! -e "$SELF_WEB" && ! -e "$SELF_DIR" ]]
)
stop_client_residue() {
    local dir="$1" pid start actual state attempt
    [[ -f "$dir/client.pid" && ! -L "$dir/client.pid" ]] || return 0
    read -r pid start < "$dir/client.pid" || return 1
    [[ "$pid" =~ ^[0-9]+$ && "$start" =~ ^[0-9]+$ ]] && (( pid > 1 )) || return 1
    [[ -r "/proc/$pid/stat" ]] || return 0
    state="$(awk '{print $3}' "/proc/$pid/stat")" || return 1
    [[ "$state" != Z ]] || return 0
    actual="$(awk '{print $22}' "/proc/$pid/stat")" || return 1
    [[ "$actual" == "$start" ]] || return 0
    local args=()
    mapfile -d '' -t args < "/proc/$pid/cmdline" || return 1
    [[ "${args[1]:-}" == run && "${args[2]:-}" == -config && "${args[3]:-}" == "$dir/client.json" \
        && "$(stat -c %u "/proc/$pid")" == "$EUID" ]] || return 1
    kill "$pid" 2>/dev/null || return 1
    for attempt in {1..10}; do
        [[ -r "/proc/$pid/stat" ]] || return 0
        state="$(awk '{print $3}' "/proc/$pid/stat" 2>/dev/null)" || return 0
        [[ "$state" != Z ]] || return 0
        sleep 0.2
    done
    return 1
}
transport_probe_https() {
    local socks_port="$1" url curl_status
    local targets=(https://www.debian.org/ https://www.cloudflare.com/cdn-cgi/trace)
    # curl 的连接超时还包含代理链路与目标站的 TLS 握手。允许该阶段用满单次预算。
    # 两个代理请求各 8 秒，均失败再做各 2 秒的直连诊断。
    for url in "${targets[@]}"; do
        if curl --noproxy '' --proxy "socks5h://127.0.0.1:$socks_port" -fsS --connect-timeout 8 --max-time 8 \
            "$url" -o /dev/null 2>/dev/null; then
            return 0
        else
            curl_status=$?
            warn "代理验证 $url 失败（curl 退出码 $curl_status）。" >&2
        fi
    done
    for url in "${targets[@]}"; do
        if curl --noproxy '*' -fsS --connect-timeout 2 --max-time 2 "$url" -o /dev/null 2>/dev/null; then return 1; fi
    done
    return 3
}

self_client_probe() (
    local domain="$1" address="$2" server_port="${3:-443}" kind="${4:-valid}" test_dir pid='' socks_port uuid sid="$SHORT_ID" pub="$PUBLIC_KEY" tries=5 seconds=20 ready=0
    local network path='' flow='xtls-rprx-vision'
    network="$(config_transport)" || return 2
    if [[ "$network" == xhttp ]]; then
        path="$(config_xhttp_path)" || return 2
        flow=''
    fi
    test_dir="$(mktemp -d /tmp/vless-reality-client.XXXXXX)" || return 2
    trap 'rc=$?; trap - EXIT
        if [[ -n "$pid" ]]; then
            if stop_client_residue "$test_dir"; then wait "$pid" 2>/dev/null || true;
            else warn "检查客户端未能安全停止；保留归属目录供卸载重试：$test_dir" >&2; exit 2; fi
        fi
        rm -rf -- "$test_dir"; exit "$rc"' EXIT
    printf 'vless-reality-setup\n' > "$test_dir/.vless-reality-owned"
    if command -v python3 >/dev/null; then
        socks_port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')" || return 2
    else
        # 普通模式没有 Python 依赖；下方仍核对临时监听确由本次客户端创建。
        socks_port="$(shuf -i 32768-60999 -n 1)" || return 2
    fi
    uuid="$(config_uuid)" || return 2
    case "$kind" in
        valid|switch) ;;
        bad-uuid)
            local wrong
            wrong="$("$XRAY_BIN" uuid)" || return 2
            [[ "$wrong" != "$uuid" && "$wrong" =~ ^[0-9a-f-]{36}$ ]] || return 2
            uuid="$wrong"; tries=1; seconds=4 ;;
        bad-reality) sid=0000000000000000; tries=1; seconds=4 ;;
        bad-public-key)
            local pair=()
            mapfile -t pair < <(generate_reality_keys)
            [[ ${#pair[@]} == 2 && "${pair[1]}" != "$PUBLIC_KEY" ]] || return 2
            pub="${pair[1]}"; tries=1; seconds=4 ;;
        *) return 2 ;;
    esac
    printf '%s\n' "$uuid" "$sid" "$CLIENT_ENCRYPTION" > "$test_dir/credentials" || return 2
    jq -n --rawfile credentials "$test_dir/credentials" --arg host "$address" --argjson port "$server_port" --argjson socks "$socks_port" \
        --arg sni "$domain" --arg pub "$pub" --arg network "$network" --arg flow "$flow" --arg path "$path" \
        '($credentials | split("\n")) as $secret | {
        log:{loglevel:"warning"}, inbounds:[{listen:"127.0.0.1",port:$socks,protocol:"socks",settings:{auth:"noauth"}}],
        outbounds:[{protocol:"vless",settings:{vnext:[{address:$host,port:$port,users:[{id:$secret[0],flow:$flow,encryption:$secret[2]}]}]},
          streamSettings:({network:$network,security:"reality",realitySettings:{serverName:$sni,fingerprint:"chrome",publicKey:$pub,shortId:$secret[1]}}
            + if $network=="xhttp" then {xhttpSettings:{path:$path,mode:"auto"}} else {} end)}]
        }' > "$test_dir/client.json" || return 2
    rm -f -- "$test_dir/credentials" || return 2
    "$XRAY_BIN" run -test -config "$test_dir/client.json" > "$test_dir/test.log" 2>&1 || return 2
    # 临时检测客户端不继承管理锁；异常退出后也不能阻塞后续管理/卸载。
    "$XRAY_BIN" run -config "$test_dir/client.json" 7>&- 8>&- 9>&- > "$test_dir/client.log" 2>&1 &
    pid=$!
    printf '%s %s\n' "$pid" "$(awk '{print $22}' "/proc/$pid/stat")" > "$test_dir/client.pid"
    local attempt
    for attempt in {1..20}; do
        kill -0 "$pid" 2>/dev/null || return 2
        if ss -H -ltnp "sport = :$socks_port" | grep -F "pid=$pid," >/dev/null; then ready=1; break; fi
        sleep 0.1
    done
    (( ready )) || return 2
    if [[ "$kind" == switch ]]; then
        local request_rc=0
        transport_probe_https "$socks_port" || request_rc=$?
        kill -0 "$pid" 2>/dev/null || return 2
        return "$request_rc"
    fi
    for (( attempt=1; attempt<=tries; attempt++ )); do
        if curl --noproxy '' --proxy "socks5h://127.0.0.1:$socks_port" -fsS --connect-timeout 3 --max-time "$seconds" \
            'https://www.debian.org/' -o /dev/null 2>/dev/null; then
            kill -0 "$pid" 2>/dev/null && return 0
            return 2
        fi
        kill -0 "$pid" 2>/dev/null || return 2
        (( attempt >= tries )) || sleep 1
    done
    # 只有准备成功且客户端仍运行时，才把请求失败分类为没有获得代理访问。
    return 1
)
self_reject_check() {
    local domain="$1" address="${2:-127.0.0.1:8443}" output
    output="$(timeout 10 openssl s_client -connect "$address" -servername invalid.example -tls1_3 </dev/null 2>&1 || true)"
    [[ "$output" == *'no peer certificate available'* ]] || return 1
    output="$(timeout 10 openssl s_client -connect "$address" -noservername -tls1_3 </dev/null 2>&1 || true)"
    [[ "$output" == *'no peer certificate available'* && "$domain" != invalid.example ]]
}
self_report() {
    local label="$1"; shift
    if "$@"; then ok "通过：$label"; else warn "失败：$label"; SELF_CHECK_FAILURES=$((SELF_CHECK_FAILURES + 1)); fi
}
self_config_policy() {
    local file="$1" domain="$2"
    valid_host "$domain" || return 1
    jq -e --arg sni "$domain" "$TRANSPORT_JQ"'
      def uuid: type=="string" and test("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$") and .!="00000000-0000-0000-0000-000000000000";
      def limit: type=="object" and all([.afterBytes,.bytesPerSec,.burstBytesPerSec][]; type=="number" and .>=0 and .<=1073741824 and floor==.);
      (.inbounds|length)==1 and all(.inbounds[];
        .protocol=="vless" and .listen=="0.0.0.0" and .port==443 and
        managed_transport and all(.settings.clients[]; .id|uuid) and
        ([.settings.clients[].id|ascii_downcase]|length)==([.settings.clients[].id|ascii_downcase]|unique|length) and
        (.streamSettings.realitySettings as $r |
          $r.target=="127.0.0.1:8443" and $r.xver==0 and $r.show==false and $r.serverNames==[$sni] and
          ($r.privateKey|type=="string" and test("^[A-Za-z0-9_-]{43}$")) and
          ($r.shortIds|length)==1 and all($r.shortIds[]; type=="string" and test("^[0-9a-f]{16}$") and .!="0000000000000000") and
          (($r.masterKeyLog // "")=="") and
          (if $r|has("limitFallbackUpload") then $r.limitFallbackUpload|limit else true end) and
          (if $r|has("limitFallbackDownload") then $r.limitFallbackDownload|limit else true end)))' "$file" >/dev/null 2>&1
}
self_config_check() { self_config_policy "$CONFIG" "$SNI" && config_ok; }
self_renew_ready() {
    if systemctl is-failed --quiet vless-reality-cert.service; then return 1; fi
    if [[ -f "$SELF_DIR/renew-status.json" ]] && jq -e --arg domain "$SNI" '.domain==$domain and .result=="failed"' "$SELF_DIR/renew-status.json" >/dev/null; then return 1; fi
    systemctl is-enabled --quiet vless-reality-cert.timer && systemctl is-active --quiet vless-reality-cert.timer \
        && jq -e --arg domain "$SNI" '.result=="passed" and .domain==$domain' "$SELF_DIR/renew-test.json" >/dev/null \
        && [[ -x "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx" ]] && self_file_owned "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx"
}
# 仅凭连接失败不能判定 NAT；还须确认公网地址不在本机、路由经网关，且源地址是已配置的私网地址。
self_public_uses_nat() {
    local address="$1" addresses route
    addresses="$(ip -j -4 address show 2>/dev/null)" || return 1
    route="$(ip -j -4 route get "$address" 2>/dev/null)" || return 1
    python3 - "$address" "$addresses" "$route" <<'PY_NAT'
import ipaddress, json, sys
try:
    public = ipaddress.IPv4Address(sys.argv[1])
    configured = {ipaddress.IPv4Address(a['local']) for interface in json.loads(sys.argv[2])
                  for a in interface.get('addr_info', []) if a.get('family') == 'inet'}
    routes = json.loads(sys.argv[3])
    route = routes[0]
    source = ipaddress.IPv4Address(route.get('prefsrc') or route.get('src'))
    private = tuple(ipaddress.IPv4Network(n) for n in ('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '100.64.0.0/10'))
    valid = (public.is_global and public not in configured and len(routes) == 1
             and not public.is_multicast and route.get('gateway') and route.get('dev') != 'lo' and route.get('type') != 'local'
             and source in configured and any(source in net for net in private))
    sys.exit(0 if valid else 1)
except (ValueError, TypeError, KeyError, IndexError, AttributeError):
    sys.exit(1)
PY_NAT
}
self_public_probe() {
    local domain="$1" address="$2" result rc=0 protocol code connected tls_connected
    result="$(curl --noproxy '*' --http2 --tlsv1.3 --tls-max 1.3 -fsS --connect-timeout 5 --max-time 15 \
        --resolve "$domain:443:$address" -o /dev/null -w '%{http_version} %{http_code} %{time_connect} %{time_appconnect}' "https://$domain:443/")" || rc=$?
    read -r protocol code connected tls_connected <<< "$result" || return 1
    if (( rc == 0 )) && [[ "$protocol $code" == '2 200' ]]; then return 0; fi
    # 只把 NAT 上未建立 TCP 的拒绝/超时分类为未验证；证书、TLS、HTTP/H2 等错误仍是失败。
    if [[ "$rc" == 7 || "$rc" == 28 ]] && [[ "$code" == 000 \
        && "$connected" =~ ^0([.]0+)?$ && "$tls_connected" =~ ^0([.]0+)?$ ]] && self_public_uses_nat "$address"; then
        return 3
    fi
    return 1
}
self_network_write() {
    local address="$1" public="$2" external="$3" result="$4" tmp
    tmp="$(mktemp "$SELF_DIR/.renew.XXXXXX")" || return 1
    if jq -n --arg domain "$SNI" --arg ip "$address" --arg public "$public" --arg external "$external" \
        --arg result "$result" --arg time "$(date -u +%FT%TZ)" \
        '{domain:$domain,ip:$ip,time:$time,public_probe:$public,external:$external,result:$result}' > "$tmp" \
        && chmod 600 "$tmp" && mv -f -- "$tmp" "$SELF_DIR/network-check.json"; then return 0; fi
    rm -f -- "$tmp"; return 1
}
self_network_status() {
    local file="$SELF_DIR/network-check.json" brief="${1:-}" result
    [[ -e "$file" || -L "$file" ]] || return 0
    if [[ ! -f "$file" || -L "$file" || "$(stat -c %u "$file")" != 0 || "$(stat -c %a "$file")" != 600 ]]; then
        warn '未验证：网络检查记录归属或权限异常。'; return 0
    fi
    if ! jq -e --arg domain "$SNI" 'def probe: .=="passed" or .=="failed" or .=="unverified";
        .domain==$domain and (.time|type=="string") and (.public_probe|probe) and (.external|probe) and
        (.result=="pending" or .result=="failed" or .result=="local_verified" or .result=="external_verified")' "$file" >/dev/null 2>&1; then
        warn '未验证：网络检查记录无效或对应其他域名，请重新运行 check-self。'; return 0
    fi
    result="$(jq -r .result "$file")" || return 1
    if [[ "$brief" == brief ]]; then
        case "$result" in
            pending) warn ' 公网连接：待外部验证（NAT 公网地址回访未通过；服务已保留）' ;;
            failed) warn ' 最近网络检查：失败，请运行 check-self 查看详情' ;;
        esac
        return 0
    fi
    jq -r 'def zh: if .=="passed" then "通过" elif .=="failed" then "失败" else "未验证" end;
        "最近网络检查：\(.time)\n公网 443 回访（本机源）：\(.public_probe|zh)\n外部程序验证：\(.external|zh)"' "$file"
    [[ "$result" != pending ]] || warn '公网可用性未验证：本地部署已保留，请从其他网络测试 HTTPS 与 VLESS。'
}
check_self() {
    need_root; self_operation_lock; load_metadata
    handoff_guard '用本脚本的节点参数实测连接'
    [[ "$NODE_MODE" == self ]] || fail 'check-self 只用于自有域名模式。'
    local SELF_CHECK_FAILURES=0 ip external="${VLESS_EXTERNAL_CHECK:-}" public_result=failed external_result=unverified rc=0 result
    ip="$(public_ipv4)" || fail '无法确认当前公网 IPv4。'
    self_report 'DNS A 直连当前 VPS、无 CNAME/CDN、无 AAAA（两个解析器）' self_dns_check "$SNI"
    self_report 'Xray TCP 443 服务和监听' service_ok
    self_report 'Nginx 8443 仅 IPv4 回环监听' self_listener_check
    self_report 'REALITY 本机 target、域名和传输配置' self_config_check
    self_report 'Nginx TLS 1.3 / X25519 / ALPN h2 / 证书链与域名' self_tls_check "$SNI" 127.0.0.1:8443
    self_report 'Nginx 已加载磁盘上的当前证书' self_loaded_cert_matches "$SNI"
    self_report "本机网站 HTTP/2 $(self_expected_code)，无跳转" self_http_check "$SNI" 127.0.0.1 8443
    self_report '拒绝未知 SNI 和无 SNI' self_reject_check "$SNI"
    self_report 'SNI 与 Host/:authority 一致性' self_authority_check "$SNI"
    self_report "Xray 本机 443 HTTPS 回落，HTTP/2 $(self_expected_code)" self_http_check "$SNI" 127.0.0.1 443
    if self_public_probe "$SNI" "$ip"; then
        public_result=passed; ok '通过：公网地址 443 HTTPS 回落（检测源为本机）'
    else
        rc=$?
        if (( rc == 3 )); then
            public_result=unverified
            warn '未验证：NAT 公网地址 443 回访未建立 TCP 连接，不能据此判断外部可达性。'
            warn '请检查服务商 TCP 443 映射/安全组并从外部网络验证；此项不会被标记为通过。'
        else
            warn '失败：公网地址 443 HTTPS 回落（检测源为本机）'
            SELF_CHECK_FAILURES=$((SELF_CHECK_FAILURES + 1))
        fi
    fi
    self_report '证书 timer、最近续期 dry-run 与 deploy hook 记录' self_renew_ready
    self_report '实际 Xray 客户端 REALITY 握手和 HTTPS 代理请求（本机源）' self_client_probe "$SNI" 127.0.0.1
    if [[ -n "$external" ]]; then
        if [[ -x "$external" && -f "$external" && ! -L "$external" && "$(stat -c %u "$external")" == 0 \
            && "$(stat -c %a "$external")" =~ ^[57]00$ ]]; then
            if timeout 120 "$external" "$SNI" "$ip"; then
                external_result=passed; ok '通过：用户配置的外部网络验证程序'
            else external_result=failed; warn '失败：用户配置的外部网络验证程序'; SELF_CHECK_FAILURES=$((SELF_CHECK_FAILURES + 1)); fi
        else external_result=failed; warn '失败：外部验证程序需为 root:700 的普通可执行文件。'; SELF_CHECK_FAILURES=$((SELF_CHECK_FAILURES + 1)); fi
    else
        warn '未验证：真正外部网络的 HTTPS/VLESS 连接。请从其他网络访问并导入测试；可用 VLESS_EXTERNAL_CHECK 配置外部验证程序。'
    fi
    if (( SELF_CHECK_FAILURES )); then result=failed;
    elif [[ "$external_result" == passed ]]; then result=external_verified;
    elif [[ "$public_result" == unverified ]]; then result=pending;
    else result=local_verified; fi
    self_network_write "$ip" "$public_result" "$external_result" "$result" || { warn '失败：无法保存网络检查结果。'; return 1; }
    (( SELF_CHECK_FAILURES == 0 )) || return 1
    [[ "$result" != pending ]] || return 3
    return 0
}
change_self_domain() {
    local domain="${1:-}" handoff=0
    panel_running_guard
    if handoff_active; then
        handoff=1
        say '节点已交给面板托管：只更换本脚本的网站与证书，不修改 Xray 配置（Xray 由面板运行）。'
        say '完成后须在面板中把节点的 SNI 改为新域名，在此之前节点暂时无法连接。'
    fi
    if [[ -z "$domain" ]]; then
        [[ -t 0 ]] || fail '请指定新自有域名；不支持 auto。'
        self_prompt_domain || { say '已取消修改。'; return 0; }
        domain="$SELF_INPUT_DOMAIN"
    fi
    domain="${domain,,}"
    valid_host "$domain" || fail '新自有域名格式无效；自有域名模式不允许 auto。'
    [[ "$domain" != "$SNI" ]] || { ok '域名未改变。'; return 0; }
    self_dns_precheck "$domain" || fail '新域名预检未通过；原节点保持不变。'
    if (( handoff )); then
        run_node_job vless-reality-self-change "即将为新域名申请证书并切换网站；Xray 不会重启。" __self-domain-handoff "$domain" \
            || fail '域名修改失败，网站与证书已恢复为原域名；查看 journalctl -u vless-reality-self-change。'
        load_metadata
        [[ "$SNI" == "$domain" ]] || fail "后台任务已结束，但网站域名不是 $domain；请查看 journalctl -u vless-reality-self-change。"
        ok "网站与证书已改为 $domain；Xray 配置与面板节点未修改。"
        say '接下来请在面板中修改这个 VLESS REALITY 节点：'
        say "  - SNI（serverNames）改为 $domain；"
        say '  - 目标（target / dest）保持 127.0.0.1:8443，不要改；'
        say "  - 连接地址如使用域名，也改为 $domain；客户端随后更新订阅。"
        say "修改后可运行 $(cmd_name) status 确认面板节点的 SNI 与网站域名一致。"
        return 0
    fi
    run_node_job vless-reality-self-change "即将申请新证书，成功后须重新导入链接。$NODE_JOB_NOTE" __self-domain "$domain" \
        || fail '域名修改失败；查看 journalctl -u vless-reality-self-change。'
    show_node
}
# 托管中更换自有域名：只换证书、Nginx 站点、安装记录和已保存的可用配置；不改动 Xray 配置（属于面板）与服务。
# 由独立 systemd 任务运行；任一步失败都恢复原域名的站点、证书引用与记录。
self_domain_handoff_apply() (
    need_root; self_operation_lock; load_metadata
    [[ "$NODE_MODE" == self && $# == 1 ]] || fail '仅自有域名模式支持更换域名。'
    handoff_active || fail '节点不在面板托管状态；请用 sni 同步修改网站、证书和 Xray。'
    self_cleanup_preflight || fail '管理文件已改变，无法安全修改。'
    local domain="${1,,}" old_sni="$SNI" backup committed=0 timer_active=0 record='' new_ip good tmp
    valid_host "$domain" || fail '域名无效。'
    [[ "$domain" != "$old_sni" ]] || { ok '域名未改变。'; return 0; }
    self_dns_check "$domain" || fail '新域名 DNS 检查失败。'
    new_ip="$(public_ipv4)" || fail '无法确认当前公网 IPv4。'
    valid_ipv4 "$new_ip" || fail '公网 IPv4 格式无效。'
    SELF_METHOD="$(self_state method)"; SELF_EMAIL="$(self_state email)"
    good="$(good_config_file)"
    backup="$(mktemp -d "$SELF_DIR/work/domain-backup.XXXXXX")" || fail '无法创建备份。'
    if ! cp -a "$MARKER" "$backup/marker" || ! cp -a "$SELF_SITE" "$backup/nginx-site.conf" \
        || ! cp -a "$SELF_DIR/state.json" "$SELF_DIR/files.sha256" "$backup/" \
        || { [[ -f "$good" ]] && ! cp -a "$good" "$backup/good.json"; }; then
        rm -rf -- "$backup"; fail '无法备份网站与安装记录。'
    fi
    for record in security-dns.json renew-test.json; do
        if [[ -f "$SELF_DIR/$record" ]] && ! cp -a "$SELF_DIR/$record" "$backup/"; then rm -rf -- "$backup"; fail '无法备份证书记录。'; fi
    done
    systemctl is-active --quiet vless-reality-cert.timer && timer_active=1
    # 回滚不触碰 Xray 配置：托管期间它属于面板，面板可能随时改写。
    trap 'rc=$?; trap - EXIT; if (( ! committed )); then
        if ! cp -a "$backup/nginx-site.conf" "$SELF_SITE" || ! cp -a "$backup/state.json" "$backup/files.sha256" "$SELF_DIR/" \
            || ! cp -a "$backup/marker" "$MARKER"; then
            warn "域名文件回滚未完成，保留备份：$backup" >&2; exit 1
        fi
        if [[ -f "$backup/good.json" ]]; then
            if ! cp -a "$backup/good.json" "$good"; then warn "可用配置回滚失败，保留备份：$backup" >&2; exit 1; fi
        elif ! rm -f -- "$good"; then warn "可用配置回滚失败，保留备份：$backup" >&2; exit 1; fi
        for record in renew-test.json security-dns.json; do
            if [[ -f "$backup/$record" ]]; then
                if ! cp -a "$backup/$record" "$SELF_DIR/"; then warn "域名记录回滚失败，保留备份：$backup" >&2; exit 1; fi
            elif ! rm -f "$SELF_DIR/$record"; then warn "域名记录回滚失败，保留备份：$backup" >&2; exit 1; fi
        done
        if ! nginx -t || ! systemctl reload nginx; then warn "原域名网站未能恢复，保留备份：$backup" >&2; exit 1; fi
    fi
    if (( timer_active )) && ! systemctl start vless-reality-cert.timer; then warn "续期任务未恢复，保留备份：$backup" >&2; exit 1; fi
    rm -rf -- "$backup"; exit "$rc"' EXIT
    if (( timer_active )); then systemctl stop vless-reality-cert.timer; fi
    if systemctl is-active --quiet vless-reality-cert.service; then systemctl stop vless-reality-cert.service; fi
    if [[ "$SELF_METHOD" == http ]]; then
        if ! { self_nginx_write "$old_sni" yes "$domain" && self_nginx_apply; }; then fail '新域名 HTTP 验证入口失败。'; fi
    fi
    self_issue_cert "$domain" || fail '新域名证书申请失败。'
    if ! { self_nginx_write "$domain" && self_nginx_apply; }; then fail '新域名 Nginx 配置失败。'; fi
    self_wait_tls "$domain" || fail '新域名网站验证失败。'
    SNI="$domain"; SERVER_IP="$new_ip"
    write_marker || fail '安装记录更新失败。'
    # 已保存的可用配置随之改用新域名，收回时与网站一致；无法同步时删除，收回改用 --rebuild。
    if [[ -f "$good" && ! -L "$good" ]]; then
        tmp="$(mktemp "$CONFIG_DIR/.good.XXXXXX")" || fail '无法更新已保存的可用配置。'
        if jq --arg sni "$domain" '(.inbounds[] | select(.protocol=="vless") | .streamSettings.realitySettings.serverNames)=[$sni]' "$good" > "$tmp" \
            && chmod 600 "$tmp" && config_ok "$tmp" && mv -f -- "$tmp" "$good"; then
            :
        else
            rm -f -- "$tmp" "$good" || fail '无法更新已保存的可用配置。'
            warn "已保存的可用配置无法改用新域名，已删除；之后收回须运行 $(cmd_name) takeback --rebuild。"
        fi
    fi
    self_renew_test "$domain" || fail '新域名证书续期验证失败。'
    jq --arg domain "$domain" '.domain=$domain' "$SELF_DIR/state.json" > "$backup/new-state.json" || fail '无法更新网站记录。'
    if ! mv "$backup/new-state.json" "$SELF_DIR/state.json" || ! self_track "$SELF_DIR/state.json"; then fail '无法更新网站记录。'; fi
    if ! security_dns_baseline "$SNI"; then rm -f "$SELF_DIR/security-dns.json"; warn '新域名 DNS 基线未保存，请独立核对后手动确认。'; fi
    # shellcheck disable=SC2034 # 由 EXIT trap 读取。
    committed=1
    ok "自有域名的证书与网站已改为 $domain；Xray 配置未修改，请在面板中把节点 SNI 改为新域名。"
)
self_domain_apply() (
    need_root; self_operation_lock; load_metadata
    [[ "$NODE_MODE" == self && $# == 1 ]] || fail '仅自有域名模式支持同步域名修改。'
    self_cleanup_preflight || fail '管理文件已改变，无法安全修改。'
    local domain="${1,,}" old_sni="$SNI" backup committed=0 active=0 timer_active=0 record='' new_ip
    valid_host "$domain" || fail '域名无效。'
    self_dns_check "$domain" || fail '新域名 DNS 检查失败。'
    new_ip="$(public_ipv4)" || fail '无法确认当前公网 IPv4。'
    valid_ipv4 "$new_ip" || fail '公网 IPv4 格式无效。'
    SELF_METHOD="$(self_state method)"; SELF_EMAIL="$(self_state email)"
    backup="$(mktemp -d "$SELF_DIR/work/domain-backup.XXXXXX")"
    backup_state "$backup" || fail '无法备份节点。'
    cp -a "$SELF_SITE" "$backup/nginx-site.conf"
    cp -a "$SELF_DIR/state.json" "$SELF_DIR/files.sha256" "$backup/"
    [[ ! -f "$SELF_DIR/security-dns.json" ]] || cp -a "$SELF_DIR/security-dns.json" "$backup/"
    [[ ! -f "$SELF_DIR/renew-test.json" ]] || cp -a "$SELF_DIR/renew-test.json" "$backup/"
    [[ ! -f "$LINK_FILE" ]] || cp -a "$LINK_FILE" "$backup/link.txt"
    systemctl is-active --quiet xray && active=1
    systemctl is-active --quiet vless-reality-cert.timer && timer_active=1
    # trap 的恢复不能依赖 SSH 会话；本函数由独立 systemd 任务运行。
    trap 'rc=$?; trap - EXIT; if (( ! committed )); then
        if ! cp -a "$backup/nginx-site.conf" "$SELF_SITE" || ! cp -a "$backup/state.json" "$backup/files.sha256" "$SELF_DIR/"; then
            warn "域名文件回滚未完成，保留备份：$backup" >&2; exit 1
        fi
        for record in renew-test.json security-dns.json; do
            if [[ -f "$backup/$record" ]]; then
                if ! cp -a "$backup/$record" "$SELF_DIR/"; then warn "域名记录回滚失败，保留备份：$backup" >&2; exit 1; fi
            elif ! rm -f "$SELF_DIR/$record"; then warn "域名记录回滚失败，保留备份：$backup" >&2; exit 1; fi
        done
        SNI="$old_sni"
        if ! nginx -t || ! systemctl reload nginx || ! restore_state "$backup" "$active"; then
            warn "域名修改回滚未完成，备份保留：$backup" >&2; exit 1
        fi
        if [[ -f "$backup/link.txt" ]] && ! cp -a "$backup/link.txt" "$LINK_FILE"; then warn "链接回滚失败，保留备份：$backup" >&2; exit 1; fi
    fi
    if (( timer_active )) && ! systemctl start vless-reality-cert.timer; then warn "续期任务未恢复，保留备份：$backup" >&2; exit 1; fi
    rm -rf -- "$backup"; exit "$rc"' EXIT
    if (( timer_active )); then systemctl stop vless-reality-cert.timer; fi
    if systemctl is-active --quiet vless-reality-cert.service; then systemctl stop vless-reality-cert.service; fi
    if [[ "$SELF_METHOD" == http ]]; then
        if ! { self_nginx_write "$old_sni" yes "$domain" && self_nginx_apply; }; then fail '新域名 HTTP 验证入口失败。'; fi
    fi
    self_issue_cert "$domain" || fail '新域名证书申请失败。'
    if ! { self_nginx_write "$domain" && self_nginx_apply; }; then fail '新域名 Nginx 配置失败。'; fi
    if ! { self_wait_tls "$domain"; }; then fail '新域名网站验证失败。'; fi
    SNI="$domain"
    SERVER_IP="$new_ip"
    edit_config --arg sni "$SNI" '(.inbounds[] | select(.protocol=="vless") | .streamSettings.realitySettings.serverNames)=[$sni] |
        (.inbounds[] | select(.protocol=="vless") | .streamSettings.realitySettings.target)="127.0.0.1:8443"' || fail '新域名 Xray 修改失败。'
    if ! { write_marker && config_ok; }; then fail '新域名 Xray 配置校验失败。'; fi
    if (( active )); then
        if ! systemctl restart xray || ! wait_service 10; then fail '新域名节点启动失败。'; fi
    fi
    self_renew_test "$domain" || fail '新域名证书续期验证失败。'
    jq --arg domain "$domain" '.domain=$domain' "$SELF_DIR/state.json" > "$backup/new-state.json"
    mv "$backup/new-state.json" "$SELF_DIR/state.json"
    self_track "$SELF_DIR/state.json"
    if ! security_dns_baseline "$SNI"; then rm -f "$SELF_DIR/security-dns.json"; warn '新域名 DNS 基线未保存，请独立核对后手动确认。'; fi
    (show_node >/dev/null) || fail '新域名链接保存失败。'
    if (( active )); then self_client_probe "$domain" 127.0.0.1 || fail '新域名节点实际握手失败。'; fi
    # shellcheck disable=SC2034 # 由 EXIT trap 读取。
    committed=1
    ok '自有域名的证书、Nginx、Xray 和客户端链接已同步修改。'
)

# 将前一开发版本的自有域名站点升级到本版本安全模板，不更换 UUID、密钥或证书。
security_apply() (
    need_root; self_operation_lock; load_metadata
    [[ "$NODE_MODE" == self ]] || fail 'security-apply 仅用于自有域名模式。'
    if ! self_cleanup_preflight || ! self_config_check; then fail '资源归属或 REALITY 安全约束检查失败，未修改。'; fi
    systemctl is-active --quiet nginx || fail 'Nginx 当前未运行，请先恢复原网站再应用安全模板。'
    self_wait_tls "$SNI" || fail '原网站 TLS/证书基线未通过，未修改。'
    local backup committed=0 rc
    backup="$(mktemp -d "$SELF_DIR/work/security-backup.XXXXXX")" || exit 1
    if ! cp -a "$SELF_SITE" "$backup/site.conf" || ! cp -a "$SELF_DIR/files.sha256" "$backup/files.sha256"; then
        rm -rf "$backup"; fail '安全模板备份失败，未修改。'
    fi
    trap 'rc=$?; trap - EXIT
        if (( ! committed )); then
            if ! cp -a "$backup/site.conf" "$SELF_SITE" || ! cp -a "$backup/files.sha256" "$SELF_DIR/files.sha256" || ! self_nginx_apply; then
                warn "安全模板回滚失败，保留备份：$backup" >&2; exit 1
            fi
        fi
        rm -rf "$backup"; exit "$rc"' EXIT
    SELF_METHOD="$(self_state method)"
    if ! self_nginx_write "$SNI" || ! self_nginx_apply; then fail '安全站点配置应用失败。'; fi
    self_wait_security "$SNI" || fail '新安全规则的 HTTPS 检测失败。'
    if systemctl is-active --quiet xray; then self_client_probe "$SNI" 127.0.0.1 || fail '合法节点验证失败。'; fi
    if [[ ! -f "$SELF_DIR/security-dns.json" ]]; then security_dns_baseline "$SNI" || warn 'DNS 基线未验证，请独立核对后运行 security-check --accept-dns。'; fi
    # shellcheck disable=SC2034 # EXIT trap 读取提交状态。
    committed=1
    ok '自有域名 HTTPS 安全模板已更新；节点认证参数保持原值。'
)
self_wait_security() {
    local attempt
    for attempt in {1..10}; do
        if self_wait_tls "$1" && self_reject_check "$1" && self_authority_check "$1"; then return 0; fi
        sleep 0.3
    done
    return 1
}
self_authority_check() {
    local domain="$1" port="${2:-8443}" address="${3:-127.0.0.1}" protocol result
    for protocol in --http1.1 --http2; do
        result="$(curl --noproxy '*' -sS "$protocol" --connect-timeout 5 --max-time 10 \
            --resolve "$domain:$port:$address" -H 'Host: invalid.example' -o /dev/null -w '%{http_version} %{http_code}' "https://$domain:$port/")" || return 1
        if [[ "$protocol" == --http2 ]]; then [[ "$result" == '2 421' ]] || return 1;
        else [[ "$result" == '1.1 421' ]] || return 1; fi
    done
}
self_key_pair_check() {
    python3 - "$CONFIG" "$PUBLIC_KEY" <<'PY_KEY'
import base64, json, sys
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives import serialization
try:
    key = json.load(open(sys.argv[1]))['inbounds'][0]['streamSettings']['realitySettings']['privateKey']
    value = base64.urlsafe_b64decode(key + '=')
    pub = X25519PrivateKey.from_private_bytes(value).public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    if base64.urlsafe_b64encode(pub).decode().rstrip('=') != sys.argv[2]:
        raise ValueError()
except Exception:
    sys.exit(1)
PY_KEY
}
security_permissions() {
    local path mode group
    group="$(id -g xray)" || return 1
    for path in "$CONFIG" "$MARKER"; do
        [[ -f "$path" && ! -L "$path" && "$(stat -c %u "$path")" == 0 && "$(stat -c %g "$path")" == "$group" && "$(stat -c %a "$path")" == 640 ]] || return 1
    done
    [[ -d "$CONFIG_DIR" && ! -L "$CONFIG_DIR" && "$(stat -c %u "$CONFIG_DIR")" == 0 && "$(stat -c %g "$CONFIG_DIR")" == "$group" && "$(stat -c %a "$CONFIG_DIR")" == 750 ]] || return 1
    path="$LINK_FILE"; mode="$(stat -c %a "$path" 2>/dev/null)" || return 1
    [[ -f "$path" && ! -L "$path" && "$mode" == 600 && "$(stat -c %u "$path")" == 0 ]]
}
security_link_check() {
    local private link uuid sid address network path
    address="$(client_address)" || return 1
    private="$(jq -er '.inbounds[0].streamSettings.realitySettings.privateKey' "$CONFIG")" || return 1
    link="$(< "$LINK_FILE")"; uuid="$(config_uuid)" || return 1
    sid="$(jq -er '.inbounds[0].streamSettings.realitySettings.shortIds | if length==1 then .[0] else empty end' "$CONFIG")" || return 1
    [[ "$sid" == "$SHORT_ID" && "$link" != *"$private"* && "$link" == "vless://$uuid@$address:$PORT?"* && "$link" == *"&sni=$SNI&"* \
        && "$link" == *"&pbk=$PUBLIC_KEY&"* && "$link" == *"&sid=$SHORT_ID&"* ]] || return 1
    network="$(config_transport)" || return 1
    if [[ "$network" == xhttp ]]; then
        path="$(config_xhttp_path)" || return 1
        [[ "$link" == *"&type=xhttp&path=%2F${path#/}&mode=auto"* && "$link" != *'&flow='* ]]
    else
        [[ "$link" == *'&type=tcp&headerType=none'* && "$link" == *'&flow=xtls-rprx-vision&'* ]]
    fi
}
security_xray_listener() {
    local pid
    systemctl is-active --quiet xray || return 1
    pid="$(systemctl show xray -p MainPID --value)" || return 1
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
    ss -H -ltnp 'sport = :443' | grep -F "pid=$pid," >/dev/null
}
security_service_user() {
    local user pid uid
    user="$(systemctl show xray -p User --value)" || return 1
    [[ "$user" == xray ]] || return 1
    pid="$(systemctl show xray -p MainPID --value)" || return 1
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
    uid="$(stat -c %u "/proc/$pid")" || return 1
    [[ "$uid" != 0 && "$uid" == "$(id -u xray)" ]]
}
security_dns_effective() {
    local resolver="$1" domain="$2" type="$3" output records
    while [[ -n "$domain" ]]; do
        output="$(self_dns_query "$resolver" "$domain" "$type")" || return 1
        [[ "$output" == *'status: NOERROR'* ]] || return 1
        records="$(awk -v type="$type" '$4==type {for(i=5;i<=NF;i++) printf "%s%s",$i,(i==NF?"\n":" ")}' <<< "$output" | sort -u)"
        if [[ -n "$records" || ( "$type" != NS && "$type" != CAA ) ]]; then printf '%s' "$records"; return 0; fi
        [[ "$domain" == *.* ]] || break
        domain="${domain#*.}"
    done
    [[ "$type" != NS ]]
}
security_dns_snapshot() {
    local domain="$1" resolver type value first='' current
    for resolver in 1.1.1.1 8.8.8.8; do
        current='{}'
        for type in A AAAA CNAME NS CAA; do
            value="$(security_dns_effective "$resolver" "$domain" "$type")" || return 1
            current="$(jq -c --arg type "$type" --arg value "$value" '.[$type]=$value' <<< "$current")" || return 1
        done
        current="$(jq -cS --arg domain "$domain" '.+{domain:$domain}' <<< "$current")" || return 1
        if [[ -n "$first" && "$first" != "$current" ]]; then return 1; fi
        first="$current"
    done
    printf '%s\n' "$first"
}
security_dns_baseline() {
    local domain="$1" snapshot tmp
    self_dns_check "$domain" || return 1
    snapshot="$(security_dns_snapshot "$domain")" || return 1
    tmp="$(mktemp "$SELF_DIR/.renew.XXXXXX")" || return 1
    printf '%s\n' "$snapshot" > "$tmp" && mv "$tmp" "$SELF_DIR/security-dns.json"
}
security_dns_changed() {
    local domain="$1" old current
    [[ -f "$SELF_DIR/security-dns.json" && ! -L "$SELF_DIR/security-dns.json" ]] || { warn '尚无 DNS 基线，请确认域名账户安全后运行 security-check --accept-dns。'; return 3; }
    old="$(jq -ecS --arg domain "$domain" 'select(.domain==$domain)' "$SELF_DIR/security-dns.json")" || return 3
    current="$(security_dns_snapshot "$domain")" || return 3
    if [[ "$old" != "$current" ]]; then warn 'A/AAAA/CNAME/权威 NS/有效 CAA 与已确认基线不同；无法判断变更意图，请核对注册商/DNS 账户。'; return 2; fi
}

security_caa_check() {
    local domain="$1" resolver zone output records summaries=() result
    for resolver in 1.1.1.1 8.8.8.8; do
        zone="$domain"; records=''
        while [[ -n "$zone" ]]; do
            output="$(self_dns_query "$resolver" "$zone" CAA)" || return 3
            [[ "$output" == *'status: NOERROR'* ]] || return 3
            records="$(awk '$4=="CAA" {for(i=5;i<=NF;i++) printf "%s%s",$i,(i==NF?"\n":" ")}' <<< "$output" | sort)"
            [[ -z "$records" ]] || break
            [[ "$zone" == *.* ]] || break
            zone="${zone#*.}"
        done
        summaries+=("$records")
    done
    [[ "${summaries[0]}" == "${summaries[1]}" ]] || { warn 'CAA 两个解析器结果不一致。'; return 3; }
    result="$(printf '%s' "${summaries[0]}" | python3 -c '
import shlex,sys
rows=[shlex.split(line) for line in sys.stdin if line.strip()]
try:
    issues=[r[2] for r in rows if r[1].lower()=="issue"]
    unknown=any(int(r[0]) & 128 and r[1].lower() not in ("issue","issuewild","iodef") for r in rows)
    le=[x for x in issues if x.split(";",1)[0].strip().lower()=="letsencrypt.org"]
    print("unknown" if unknown else "unrestricted" if not issues else "blocked" if not le else "constraints" if any(";" in x for x in le) else "ok")
except Exception: print("unknown")')" || return 3
    case "$result" in
        ok) return 0 ;;
        blocked) warn 'CAA issue 不允许 LE，后续续期可能失败；未修改 DNS。'; return 1 ;;
        constraints) warn 'CAA 允许 LE，但包含账户/验证方式等约束，请用 cert renew-test 验证。'; return 2 ;;
        unrestricted) warn '未设置有效的非通配符 CAA issue 限制；可考虑仅允许 letsencrypt.org。'; return 2 ;;
        *) warn '无法确认 CAA 的 critical 标志或内容；需人工核对。'; return 3 ;;
    esac
}
security_net_bytes() {
    awk -F: 'NR>2 {name=$1; gsub(/^[[:space:]]+|[[:space:]]+$/, "", name); if(name=="lo") next;
        data=$2; sub(/^[[:space:]]+/, "", data); split(data,c,/[[:space:]]+/); s+=c[1]+c[9]} END{printf "%.0f",s}' /proc/net/dev
}
security_bandwidth() {
    local count first second threshold="${VLESS_WARN_CONNECTIONS:-1000}" rate_threshold="${VLESS_WARN_MIBPS:-100}" rate
    [[ "$threshold" =~ ^[1-9][0-9]{0,6}$ && "$rate_threshold" =~ ^[1-9][0-9]{0,6}$ ]] || return 1
    count="$(ss -H -tn state established '( sport = :443 )' | wc -l)" || return 1
    first="$(security_net_bytes)" || return 1
    sleep 1
    second="$(security_net_bytes)" || return 1
    (( second >= first )) || { warn '接口计数重置，带宽样本未验证。'; return 1; }
    rate=$(( (second-first)/1048576 ))
    say "TCP 443 已建立连接：$count；全机非回环接口 1 秒样本约 ${rate} MiB/s（含其他进程和可能重复统计的虚拟接口）。"
    if (( count > threshold || rate > rate_threshold )); then warn '警告：样本较高，请结合业务核对；这不是恶意访问证据，不自动封禁。'; fi
}
security_item() {
    local label="$1" result=0; shift
    "$@" || result=$?
    case "$result" in
        0) ok "通过：$label" ;;
        2) warn "警告：$label" ;;
        3) warn "未验证：$label" ;;
        *) warn "失败：$label"; SELF_CHECK_FAILURES=$((SELF_CHECK_FAILURES+1)) ;;
    esac
}
security_unauthorized() {
    local result=0
    self_client_probe "$SNI" 127.0.0.1 443 "$1" || result=$?
    (( result != 2 )) || return 3
    [[ "$result" == 1 ]]
}
security_check() {
    need_root
    [[ $# -le 1 ]] || fail '用法：security-check [--accept-dns]'
    self_operation_lock
    load_metadata
    [[ "$NODE_MODE" == self ]] || fail 'security-check 用于自有域名模式；普通模式仍可使用 status。'
    # 确认 DNS 基线只更新本脚本的 DNS 记录，不涉及节点，托管中同样允许（如 VPS 换 IP 后）。
    if [[ -n "${1:-}" ]]; then
        [[ "$1" == --accept-dns ]] || fail '用法：security-check [--accept-dns]'
        warn '此操作只确认当前 DNS 基线，不会修改 DNS；应先独立确认注册商和 DNS 账户安全。'
        if [[ -t 0 ]]; then confirm '确认当前 DNS 记录是预期设置？[y/N]：' || return 0; fi
        security_dns_baseline "$SNI" || fail '无法保存直连且一致的 DNS 基线。'
        ok 'DNS 安全基线已确认。'; return 0
    fi
    handoff_guard '用本脚本的节点参数做认证测试'
    local SELF_CHECK_FAILURES=0 baseline=0 tmp
    self_report 'Xray TCP 443 正常运行且监听归属正确' security_xray_listener
    self_report 'Nginx 服务运行' systemctl is-active --quiet nginx
    self_report 'Xray 实际以非 root xray 用户运行' security_service_user
    self_report 'Nginx 8443 仅监听本机回环' self_listener_check
    self_report 'REALITY target/SNI/传输/UUID/非空 Short ID 安全约束' self_config_check
    self_report '配置、目录、安装记录和链接权限' security_permissions
    self_report 'REALITY 私钥与客户端公钥配对' self_key_pair_check
    self_report '客户端链接地址符合当前模式且不含私钥' security_link_check
    self_report 'DNS 直连当前 VPS，无 CDN/CNAME/AAAA' self_dns_check "$SNI"
    if [[ "$(public_ipv4 || true)" != "$SERVER_IP" ]]; then warn '警告：当前出口 IPv4 与安装记录的 IP 缓存不同，请确认 VPS IP/DNS 变更是否符合预期。'; fi
    security_item 'DNS 与已确认基线一致' security_dns_changed "$SNI"
    security_item 'CAA 证书颁发机构约束' security_caa_check "$SNI"
    self_report 'TLS 1.3 / X25519 / H2 和有效证书' self_tls_check "$SNI" 127.0.0.1:8443
    self_report 'Nginx 已加载当前证书' self_loaded_cert_matches "$SNI"
    self_report "网站 HTTP/2 $(self_expected_code)，无跳转" self_http_check "$SNI" 127.0.0.1 443
    self_report '未知和无 SNI 被拒绝' self_reject_check "$SNI"
    self_report 'SNI 与 Host/:authority 不匹配返回 421' self_authority_check "$SNI"
    self_report '证书续期 timer、dry-run 和 hook' self_renew_ready
    self_report '证书剩余有效期至少 14 天' openssl x509 -in "$SELF_DIR/acme/live/$SNI/cert.pem" -checkend 1209600 -noout
    if self_client_probe "$SNI" 127.0.0.1; then baseline=1; ok '通过：合法 REALITY 实际代理请求（本机源）';
    else warn '失败：合法节点基线未通过'; SELF_CHECK_FAILURES=$((SELF_CHECK_FAILURES+1)); fi
    if (( baseline )); then
        security_item '错误 UUID 未获得代理访问（本机负向测试）' security_unauthorized bad-uuid
        security_item '错误 REALITY Short ID 未获得代理访问（本机负向测试）' security_unauthorized bad-reality
        security_item '错误 REALITY 公钥未获得代理访问（本机负向测试）' security_unauthorized bad-public-key
    else warn '未验证：错误认证负向测试（合法基线失败，不能把网络失败算作安全通过）'; fi
    self_network_status
    security_bandwidth || warn '未验证：无法读取连接/带宽样本。'
    warn '未验证：注册商 MFA/Registrar Lock/自动续费、DNSSEC、DNS 修改提醒和 Token 最小权限须在账户面板确认。'
    warn '未验证：真正外部网络的 8443 可达性和节点连接；本命令的连接检测源为 VPS 本机。'
    warn '公开 SNI 可被任何人填写；普通 HTTPS 访问不等于恶意行为，本检查不自动封禁。'
    tmp="$(mktemp "$SELF_DIR/.renew.XXXXXX")" || return 1
    jq -n --arg domain "$SNI" --arg time "$(date -u +%FT%TZ)" --argjson failures "$SELF_CHECK_FAILURES" \
        '{domain:$domain,time:$time,failed_checks:$failures,external:"unverified"}' > "$tmp" \
        && mv "$tmp" "$SELF_DIR/security-last.json" || return 1
    (( SELF_CHECK_FAILURES==0 ))
}

print_help() {
    local cmd
    cmd="$(cmd_name)"
    cat <<EOF
VLESS + REALITY + Vision 节点管理脚本 v${SCRIPT_VERSION}
用法：${cmd} [命令]
  install [端口] [SNI] [名称] [TFO:on|off] [VLESS加密:on|off] [模式]  安装节点
  install-self [域名] [cloudflare|http] [邮箱] [名称] [TFO] [加密] [模式]
                               安装自有域名 REALITY（固定 443）
  check-self                   检查自有域名完整部署
  cert [status|renew-test|token] 证书状态、续期测试或安全更换 Cloudflare Token
  website [status]             查看本地网站状态、网页模式与回落限流
  website mode normal|minimal  网页模式：normal 显示随机网页；minimal 访问域名返回 404
  website limit on [速率 连接 请求]|off  回落限流（默认关闭；开启时默认取最小值 8k 4 1，超出返回 503）
  website-random               更换自有域名随机网页，保留节点信息且不重启服务
  security-check               检查自有域名认证、权限、DNS、TLS 和回落安全
  security-apply               更新自有域名 Nginx 安全配置，不更换网页
  show                         显示 vless:// 导入链接
  addr [ip|domain [连接域名]|refresh]  切换客户端连接地址（不修改 REALITY SNI）；refresh 刷新公网 IPv4 并保持当前选择
  status                       查看服务、配置、端口和伪装站点状态
  transport [status|tcp|xhttp]  查看或切换 TCP + Vision / XHTTP 传输
  transport recover             恢复中断的传输切换
  port [新端口]                修改端口
  sni [新域名|auto]            修改或自动优选 REALITY 伪装域名（自有域名托管中：只换网站与证书）
  sni-best                     查看当前测速延迟最低的域名，不修改节点
  tfo [on|off]                 查看或切换 TCP Fast Open
  vlessenc [on [native|xorpub|random]|off]  查看或切换 VLESS Encryption 模式
  uuid                         重新生成 UUID
  rotate-keys                  轮换 REALITY 密钥和 Short ID
  rename [新名称]              修改节点名称
  start|stop|restart           管理服务
  log [-f|行数]                查看日志
  update [版本]                升级 Xray-core 到最新稳定版，或切换到指定稳定版（可回退）
  self-update                  更新本管理脚本（不重启 Xray、不改节点）
  restore-config [--yes]       配置被其他程序改坏时，恢复最近一次确认可用的配置（UUID、密钥不变）
  handoff [--yes]              节点交给面板（内联 Xray）托管：停用本脚本的 Xray，不再修改节点
  takeback [--rebuild] [--yes] 从面板收回：用已保存的可用配置恢复；没有时 --rebuild 保留网站/证书/端口/SNI 并生成新 UUID 与密钥
  uninstall                    卸载并清理
  cleanup-packages             清理旧版本（≤2.7.0）卸载后遗留的、本脚本安装的软件包
EOF
}

menu_status() {
    if transport_pending; then transport_pending_message; return 0; fi
    if [[ ! -f "$MARKER" ]]; then say " 当前状态：${RED}● 未安装${RESET}"; return 0; fi
    if handoff_active; then say " 当前状态：${GREEN}● 已交给面板托管${RESET}（节点由面板运行，客户端使用面板的订阅；23 可收回）"; return 0; fi
    if [[ ! -f "$CONFIG" ]]; then
        warn ' 当前状态：● 节点文件不完整；可选择 26 重试卸载'
        return 0
    fi
    # 安装记录损坏时 load_metadata 会退出；先在子 shell 中校验，菜单仍可进入卸载等操作。
    if ! (load_metadata); then
        warn ' 当前状态：● 安装记录无效（原因见上方）；可选择 26 卸载后重新安装'
        return 0
    fi
    local state color label
    state="$(systemctl is-active xray 2>/dev/null || true)"
    case "$state" in
        active) color="$GREEN"; label='运行中' ;;
        failed) color="$RED"; label='运行失败' ;;
        *) color="$YELLOW"; label="${state:-未知}" ;;
    esac
    load_metadata
    say " 当前状态：${GREEN}● 已安装${RESET} [Xray $(installed_version)]  ${color}● ${label}${RESET}"
    say " 当前节点：${NODE_NAME}（$(client_address):${PORT}，SNI ${SNI}）"
    client_address_status
    [[ "$NODE_MODE" != self ]] || self_network_status brief
}

show_menu() {
    if [[ -t 1 ]]; then clear -x 2>/dev/null || true; fi
    say '=================================='
    say " VLESS + REALITY + Vision ${RED}[v${SCRIPT_VERSION}]${RESET}"
    say '=================================='
    say '【安装】'
    say '  1. 安装普通 REALITY（第三方 SNI）'
    say '  2. 安装自有域名 REALITY（偷自己）'
    say '----------------------------------'
    say '【节点管理】'
    say '  3. 查看导入链接'
    say '  4. 查看运行状态'
    say '  5. 启动服务'
    say '  6. 停止服务'
    say '  7. 重启服务'
    say '  8. 重新生成 UUID'
    say '  9. 轮换 REALITY 密钥'
    say ' 10. 修改端口'
    say ' 11. 修改节点名称'
    say ' 12. 服务器地址管理（IP / 域名 / 刷新 IP）'
    say ' 13. 升级 Xray-core'
    say '----------------------------------'
    say '【高级功能】'
    say ' 14. 修改伪装域名（支持自动优选）'
    say ' 15. 查看当前测速延迟最低的域名'
    say ' 16. 开关 TCP Fast Open'
    say ' 17. 开关 VLESS Encryption / 修改模式'
    say '----------------------------------'
    say '【自有域名管理（仅自有域名模式）】'
    say ' 18. 网站管理（状态 / 网页模式 / 回落限流）'
    say ' 19. 查看 SSL 证书'
    say ' 20. 测试证书自动续期'
    say ' 21. 一键检查自有域名配置'
    say ' 22. 自有域名安全检查'
    say ' 23. 面板托管（交给面板 / 收回管理）'
    say ' 24. 更新 Nginx 安全配置（原安全模板）'
    say '----------------------------------'
    say '【其他】'
    say ' 25. 查看运行日志'
    say ' 26. 卸载节点'
    say ' 27. 更换自有域名随机网页（节点信息不变）'
    say ' 28. 更换 Cloudflare API Token（验证证书续期）'
    say ' 29. 切换节点传输（TCP + Vision / XHTTP）'
    say ' 30. 更新管理脚本（节点不变）'
    say ' 00. 退出'
    say '=================================='
    menu_status
    say
}
menu_action() {
    case "$1" in
        1) install_node ;; 2) install_self ;;
        3) show_command ;; 4) status_node ;;
        5) start_node ;; 6) stop_node ;; 7) restart_node ;;
        8) warn '操作后旧链接立即失效。'; uuid_node ;;
        9) warn '操作后旧链接立即失效。'; rotate_keys_node ;;
        10) port_node ;; 11) rename_node ;; 12) address_node ;; 13) update_menu ;;
        14) sni_node ;; 15) show_fastest_sni ;; 16) tfo_node ;; 17) vlessenc_node ;;
        18) website_menu ;; 19) cert_command status ;; 20) cert_command renew-test ;;
        21) check_self ;; 22) security_check ;; 23) panel_menu ;; 24) security_apply ;;
        25) log_node ;; 26) uninstall_node ;; 27) website_random ;; 28) cert_command token ;;
        29) transport_command ;; 30) manager_update ;; *) return 2 ;;
    esac
}
interactive_menu() {
    if [[ ! -t 0 ]]; then print_help; return 0; fi
    need_root
    if [[ -f "$MARKER" ]]; then ensure_shortcut quiet || true; fi
    local choice rc manager_before
    while true; do
        show_menu
        read -r -p '请输入数字 [1-30，00 退出]：' choice || { say; return 0; }
        case "$choice" in 00|q|Q) return 0 ;; [1-9]|[12][0-9]|30) ;; *) warn '请输入菜单中的数字。'; sleep 1; continue ;; esac
        say
        manager_before="$(stat -c %i -- "$MANAGER" 2>/dev/null || true)"
        set +e
        ( set -e; menu_action "$choice" )
        rc=$?
        set -e
        [[ "$choice" == 26 && ! -f "$MANAGER" ]] && return 0
        # 本菜单进程仍运行旧代码；管理脚本被替换后退出，提示重新进入新版菜单。
        if [[ "$choice" == 30 && "$manager_before" != "$(stat -c %i -- "$MANAGER" 2>/dev/null || true)" ]]; then
            say; ok "请重新运行 $(cmd_name) 进入新版菜单。"
            return 0
        fi
        (( rc == 0 )) || say
        say
        read -r -p '* 按回车返回主菜单 *' || return 0
    done
}

main() {
    if [[ $- == *x* ]] && { [[ "${1:-}" == install-self ]] || { [[ -f "$MARKER" ]] && [[ "$(sed -n '8p' "$MARKER")" == self ]]; }; }; then
        fail '自有域名操作包含私密配置，禁止使用 bash -x；请使用状态命令和受保护日志排查。'
    fi
    case "${1:-}" in
        '') interactive_menu ;;
        help|-h|--help) print_help ;;
        install) shift; install_node "$@" ;;
        install-self) shift; install_self "$@" ;;
        check-self) check_self ;;
        security-check) shift; security_check "$@" ;;
        security-apply) security_apply ;;
        website) shift; website_command "$@" ;;
        website-random) shift; website_random "$@" ;;
        cert) shift; cert_command "$@" ;;
        __self-domain) shift; self_domain_apply "$@" ;;
        __self-domain-handoff) shift; self_domain_handoff_apply "$@" ;;
        __cert-renew) self_cert_renew ;;
        __cert-alert) self_cert_alert ;;
        show) show_command ;;
        handoff) shift; handoff_node "$@" ;;
        takeback) shift; takeback_node "$@" ;;
        addr) shift; address_node "$@" ;;
        status) status_node ;;
        transport) shift; transport_command "$@" ;;
        __transport-apply) shift; transport_apply "$@" ;;
        __transport-recover) transport_recover ;;
        port) shift; port_node "$@" ;;
        __port-apply) shift; change_port "$@" ;;
        sni) shift; sni_node "$@" ;;
        __sni-apply) shift; change_sni "$@" ;;
        sni-best) show_fastest_sni ;;
        tfo) shift; tfo_node "$@" ;;
        __tfo-apply) shift; tfo_apply "$@" ;;
        vlessenc) shift; vlessenc_node "$@" ;;
        __vlessenc-apply) shift; vlessenc_apply "$@" ;;
        uuid) uuid_node ;;
        __uuid-apply) change_uuid ;;
        rotate-keys) rotate_keys_node ;;
        __keys-apply) rotate_keys ;;
        rename) shift; rename_node "$@" ;;
        start) start_node ;;
        stop) stop_node ;;
        restart) restart_node ;;
        log|logs) shift; log_node "$@" ;;
        update) shift; update_node "$@" ;;
        __update-apply) shift; update_xray "$@" ;;
        self-update) shift; manager_update "$@" ;;
        uninstall) uninstall_node ;;
        restore-config) shift; restore_config_node "$@" ;;
        __restore-config-apply) restore_config_apply ;;
        cleanup-packages) shift; cleanup_packages "$@" ;;
        *) print_help; exit 2 ;;
    esac
}

main "$@"
