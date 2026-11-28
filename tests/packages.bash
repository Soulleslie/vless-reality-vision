#!/usr/bin/env bash
# 软件包记录与卸载：只移除本脚本新装的软件包，且不得连带删除其他软件或在用/改过配置的软件包。
# dpkg-query/apt-get 为替身：用状态文件模拟已安装列表、依赖关系、手动/自动标记和 .deb 缓存。
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"; trap 'rm -rf -- "$TEST_DIR"' EXIT
CONFIG_DIR="$TEST_DIR/xray"; MARKER="$CONFIG_DIR/.vless-reality-owned"; SELF_DIR="$TEST_DIR/no-self"
APT_ARCHIVES="$TEST_DIR/archives"; STATE="$TEST_DIR/state"
mkdir -p "$APT_ARCHIVES" "$STATE"
# 依赖关系：包名 → 依赖。
declare -A DEPENDS=(
    [nginx]='nginx-common libssl3' [certbot]='python3-certbot python3' [python3-certbot]='python3-acme'
    [python3-acme]='python3' [python3-certbot-dns-cloudflare]='certbot python3-cloudflare'
    [jq]='libjq1' [libjq1]='libonig5' [dnsutils]='bind9-dnsutils' [bind9-dnsutils]='liblmdb0'
    [iproute2]='libbpf1' [user-tool]='liblmdb0' [user-certbot-plugin]='certbot'
)
reset_system() {
    printf '%s\n' bash coreutils libc6 python3 libssl3 iproute2 libbpf1 | sort > "$STATE/installed"
    printf '%s\n' bash coreutils libc6 python3 iproute2 | sort > "$STATE/manual"
    rm -f "$APT_ARCHIVES"/*.deb "$STATE"/conffile-*; : > "$STATE/log"
    touch "$APT_ARCHIVES/python3_3.11_amd64.deb" # 安装前已存在的缓存，不得删除。
    TRACKED_PACKAGES=''
}
is_installed() { grep -qxF -- "$1" "$STATE/installed"; }
closure_up() { # 依赖闭包（安装时）
    local package dep
    for package; do
        printf '%s\n' "$package"
        for dep in ${DEPENDS[$package]:-}; do closure_up "$dep"; done
    done | sort -u
}
reverse_closure() { # 删除这些包时，所有依赖它们的已安装包也会被删除
    local current next
    current="$(printf '%s\n' "$@" | sort -u)"
    while true; do
        next="$current"
        while IFS= read -r package; do
            for dep in ${DEPENDS[$package]:-}; do
                if grep -qxF -- "$dep" <<< "$current"; then next+=$'\n'"$package"; fi
            done
        done < "$STATE/installed"
        next="$(sort -u <<< "$next")"
        [[ "$next" != "$current" ]] || break
        current="$next"
    done
    grep -xF -f "$STATE/installed" <<< "$current" || true
}
orphans() {
    local needed
    needed="$(closure_up $(cat "$STATE/manual"))"
    grep -vxF -f <(printf '%s\n' "$needed") "$STATE/installed" || true
}
dpkg-query() {
    case "$*" in
        *'${Package}'*) awk '{print $0 "\tinstalled"}' "$STATE/installed" ;;
        *'${Essential}'*) [[ "${*: -1}" =~ ^(bash|coreutils)$ ]] && printf yes || printf no ;;
        *'${Conffiles}'*) cat "$STATE/conffile-${*: -1}" 2>/dev/null || true ;;
        *'${db:Status-Status}'*) if is_installed "${*: -1}"; then printf installed; else printf not-installed; fi ;;
        *) return 1 ;;
    esac
}
apt-get() {
    local args=("$@") simulate=0 action='' packages=() arg
    for arg in "${args[@]}"; do
        case "$arg" in
            -s) simulate=1 ;; -y|-o|--purge|DPkg::Lock::Timeout=*) ;;
            update|install|purge|autoremove) action="$arg" ;;
            *) packages+=("$arg") ;;
        esac
    done
    printf '%s %s %s\n' "$action" "$simulate" "${packages[*]}" >> "$STATE/log"
    case "$action" in
        update) return 0 ;;
        install)
            local new package version
            new="$(closure_up "${packages[@]}" | grep -vxF -f "$STATE/installed" || true)"
            for package in $new; do
                version=1.0; [[ "$package" != libssl3 ]] || version=1:3.0
                touch "$APT_ARCHIVES/${package}_${version//:/%3a}_amd64.deb"
            done
            { cat "$STATE/installed"; printf '%s\n' $new; } | sed '/^$/d' | sort -u > "$STATE/new"; mv "$STATE/new" "$STATE/installed"
            { cat "$STATE/manual"; printf '%s\n' "${packages[@]}"; } | sort -u > "$STATE/new"; mv "$STATE/new" "$STATE/manual"
            ;;
        purge|autoremove)
            local remove
            if [[ "$action" == autoremove ]]; then remove="$(orphans)"; else remove="$(reverse_closure "${packages[@]}")"; fi
            if (( simulate )); then sed '/^$/d; s/^/Purg /' <<< "$remove"; return 0; fi
            grep -vxF -f <(printf '%s\n' "$remove") "$STATE/installed" > "$STATE/new" || true; mv "$STATE/new" "$STATE/installed"
            grep -vxF -f <(printf '%s\n' "$remove") "$STATE/manual" > "$STATE/new" || true; mv "$STATE/new" "$STATE/manual"
            ;;
    esac
}
nginx_in_use() { [[ -f "$STATE/nginx-busy" ]]; }

# 1. 记录：只记录本次新装的包（含依赖）和新下载的缓存；已安装的包即使被请求也不记录。
reset_system
INSTALL_STARTED=1; mkdir -p "$CONFIG_DIR"
apt_install_tracked jq python3 >/dev/null
record="$(load_package_record)"
[[ "$(package_field installed "$record" | tr '\n' ' ')" == 'jq libjq1 libonig5 ' ]]
[[ "$(package_field requested "$record")" == jq ]]
[[ "$(package_field deb "$record" | tr '\n' ' ')" == 'jq_1.0_amd64.deb libjq1_1.0_amd64.deb libonig5_1.0_amd64.deb ' ]]
[[ "$(head -n 1 "$(package_record_file)")" == "$PACKAGE_RECORD_HEADER" && "$(stat -c %a "$(package_record_file)")" == 600 ]]
# 后续安装追加到同一记录，不覆盖。
apt_install_tracked nginx certbot python3-certbot-dns-cloudflare dnsutils >/dev/null
record="$(load_package_record)"
package_field installed "$record" | grep -qxF libjq1
package_field installed "$record" | grep -qxF nginx-common
! package_field installed "$record" | grep -qxF libssl3 || exit 1 # 安装前已存在
[[ -z "$(find "$CONFIG_DIR" -name '.packages.*' -print)" ]]

# 2. 卸载：用户之后安装的软件依赖了记录中的包，这些包必须保留，用户软件不得被连带删除。
apt-get install -y user-tool user-certbot-plugin >/dev/null
output="$(remove_recorded_packages "$record" 2>&1)"
for package in user-tool user-certbot-plugin liblmdb0 certbot python3-certbot python3-acme; do
    is_installed "$package" || { echo "不应删除 $package"; printf '%s\n' "$output"; exit 1; }
done
for package in jq libjq1 libonig5 nginx nginx-common dnsutils bind9-dnsutils python3-certbot-dns-cloudflare python3-cloudflare; do
    ! is_installed "$package" || { echo "应删除 $package"; printf '%s\n' "$output"; exit 1; }
done
is_installed libssl3 && is_installed python3 && is_installed iproute2 && is_installed libbpf1 || exit 1
# 报告按实际剩余：被用户软件依赖而保留的依赖包（liblmdb0 不是候选）也要列出，且不能声称已恢复到安装前。
[[ "$output" == *'已保留'*'certbot'* && "$output" == *'已保留'*'liblmdb0'* && "$output" != *'恢复到安装前'* ]]
# 缓存：只删已卸载软件包的 .deb；保留仍安装的包和安装前就有的缓存。
[[ ! -e "$APT_ARCHIVES/jq_1.0_amd64.deb" && ! -e "$APT_ARCHIVES/nginx_1.0_amd64.deb" ]]
[[ -e "$APT_ARCHIVES/certbot_1.0_amd64.deb" && -e "$APT_ARCHIVES/liblmdb0_1.0_amd64.deb" && -e "$APT_ARCHIVES/python3_3.11_amd64.deb" ]]
# 实际卸载前必须先模拟；任何真实 purge 只包含记录中的包。
grep -q '^purge 1 ' "$STATE/log"
while read -r action simulate packages; do
    [[ "$action $simulate" == 'purge 0' ]] || continue
    for package in $packages; do package_field installed "$record" | grep -qxF -- "$package"; done
done < "$STATE/log"

# 3. 完整往返：无其他软件时，卸载后的软件包和缓存与安装前完全一致。
reset_system; rm -rf "$CONFIG_DIR"; mkdir -p "$CONFIG_DIR"
before="$(cat "$STATE/installed")"; debs_before="$(ls "$APT_ARCHIVES")"
apt_install_tracked curl jq unzip >/dev/null 2>&1 || true
apt_install_tracked dnsutils nginx certbot python3-cryptography python3-certbot-dns-cloudflare >/dev/null
[[ "$(remove_recorded_packages "$(load_package_record)" 2>&1)" == *'软件包状态已恢复到安装前'* ]]
[[ "$(cat "$STATE/installed")" == "$before" && "$(ls "$APT_ARCHIVES")" == "$debs_before" ]]

# 4. Nginx 仍承载其他站点，或软件包配置文件被修改：对应软件包保留。
reset_system; TRACKED_PACKAGES=''
apt_install_tracked nginx jq >/dev/null
touch "$STATE/nginx-busy"
remove_recorded_packages "$TRACKED_PACKAGES" >/dev/null 2>&1
is_installed nginx && is_installed nginx-common && ! is_installed jq || exit 1
rm -f "$STATE/nginx-busy"
reset_system; TRACKED_PACKAGES=''
apt_install_tracked nginx >/dev/null
printf 'changed\n' > "$TEST_DIR/nginx.conf"
printf ' %s 0123456789abcdef0123456789abcdef\n' "$TEST_DIR/nginx.conf" > "$STATE/conffile-nginx-common"
remove_recorded_packages "$TRACKED_PACKAGES" >/dev/null 2>&1
is_installed nginx-common && ! is_installed nginx || exit 1
# 未修改的配置文件（md5 一致）不阻止卸载。
reset_system; TRACKED_PACKAGES=''
apt_install_tracked nginx >/dev/null
printf ' %s %s\n' "$TEST_DIR/nginx.conf" "$(md5sum < "$TEST_DIR/nginx.conf" | cut -d' ' -f1)" > "$STATE/conffile-nginx-common"
remove_recorded_packages "$TRACKED_PACKAGES" >/dev/null 2>&1
! is_installed nginx-common || exit 1

# 5. 记录被篡改：非法行忽略，不会把未记录的包交给 apt。
reset_system
: > "$STATE/log"
remove_recorded_packages $'installed bash\ninstalled ../etc\nrequested bash\ninstalled libc6\nrequested libc6' >/dev/null 2>&1
is_installed bash && is_installed libc6 && ! grep -q '^purge 0' "$STATE/log" || exit 1
# .deb 名称含路径时忽略，不能借记录删除缓存目录之外的文件。
reset_system; TRACKED_PACKAGES=''
apt_install_tracked jq >/dev/null
mkdir -p "$APT_ARCHIVES/jq_"; printf 'keep\n' > "$TEST_DIR/victim.deb"
remove_recorded_packages "$TRACKED_PACKAGES"$'\ndeb jq_/../../victim.deb' >/dev/null 2>&1
! is_installed jq && [[ -f "$TEST_DIR/victim.deb" ]] || exit 1
rmdir "$APT_ARCHIVES/jq_"

# 6. 安装未完成（失败或取消）：回滚时撤销本次新装的软件包。
reset_system; rm -rf "$CONFIG_DIR"
INSTALL_STARTED=0; INSTALL_COMMITTED=0; SELF_STARTED=0; TEMP_DIR=''
apt_install_tracked jq >/dev/null
is_installed jq || exit 1
(exit 1) || finish_install >/dev/null 2>&1 || true
! is_installed jq && ! is_installed libonig5 || exit 1
# 安装成功则不撤销。
reset_system; INSTALL_COMMITTED=1
apt_install_tracked jq >/dev/null
finish_install >/dev/null 2>&1 || true
is_installed jq || exit 1
INSTALL_COMMITTED=0

# 7. 旧版本（无记录）：只从 apt 历史中识别本脚本固定格式的安装事务，且限定在节点目录创建时间附近。
reset_system; TRACKED_PACKAGES=''; mkdir -p "$CONFIG_DIR"
apt-get install -y jq unzip dnsutils nginx >/dev/null
NODE_BIRTH="$(date +%s)"
stat() { if [[ "$1 $2" == '-c %W' ]]; then printf '%s\n' "$NODE_BIRTH"; else command stat "$@"; fi; }
at() { date -d "@$(( NODE_BIRTH + $1 ))" '+%F  %T'; }
APT_HISTORY="$TEST_DIR/history.log"
cat > "$APT_HISTORY" <<EOF
Start-Date: $(at -7200)
Commandline: apt-get install -y unzip
Install: unzip:amd64 (6.0, automatic)
End-Date: $(at -7199)

Start-Date: $(at -300)
Commandline: apt-get install -y jq
Install: jq:amd64 (1.0), libjq1:amd64 (1.0, automatic), libonig5:amd64 (1.0, automatic)
End-Date: $(at -299)

Start-Date: $(at -250)
Commandline: aptitude install -y unzip
Install: unzip:amd64 (6.0)
End-Date: $(at -249)

Start-Date: $(at -200)
Commandline: apt-get install -y nginx jq
Install: nginx:amd64 (1.0)
End-Date: $(at -199)

Start-Date: $(at -100)
Commandline: apt-get install -y -qq dnsutils
Install: dnsutils:amd64 (1.0)
End-Date: $(at -99)

Start-Date: $(at 60)
Commandline: apt-get install -y dnsutils
Install: dnsutils:amd64 (1.0), bind9-dnsutils:amd64 (1.0, automatic), liblmdb0:amd64 (1.0, automatic)
End-Date: $(at 61)
EOF
gzip -c /dev/null > "$APT_HISTORY.1.gz"
record="$(load_package_record)"
[[ "$(package_field installed "$record" | tr '\n' ' ')" == 'bind9-dnsutils dnsutils jq libjq1 liblmdb0 libonig5 ' ]]
[[ "$(package_field requested "$record" | tr '\n' ' ')" == 'dnsutils jq ' ]]
package_field deb "$record" | grep -qxF jq_1.0_amd64.deb
remove_recorded_packages "$record" >/dev/null 2>&1
! is_installed jq && ! is_installed dnsutils && ! is_installed liblmdb0 || exit 1
is_installed unzip && is_installed nginx || exit 1 # 时间窗外或命令行不符的事务不属于本脚本
unset -f stat
APT_HISTORY=/nonexistent/vless-apt-history
[[ -z "$(load_package_record)" ]] # 新版本：节点目录无记录且无历史时为空记录

# 8. cleanup-packages：节点已被旧版本卸载后，按完整 apt 历史（含轮转日志）清理本脚本装过、至今仍在的包。
reset_system; rm -rf "$CONFIG_DIR"
need_root() { :; }
apt-get install -y nginx certbot user-tool >/dev/null
apt-get install -y jq unzip >/dev/null
APT_HISTORY="$TEST_DIR/history2.log"
# 较旧的轮转日志：本脚本的自有域名安装事务（早于任何时间窗也计入）。
printf '%s\n' 'Start-Date: 2026-01-02  10:00:00' 'Commandline: apt-get install -y nginx certbot' \
    'Install: nginx:amd64 (1.0), nginx-common:amd64 (1.0, automatic), certbot:amd64 (1.0), python3-certbot:amd64 (1.0, automatic), python3-acme:amd64 (1.0, automatic)' \
    'End-Date: 2026-01-02  10:00:30' '' | gzip -c > "$APT_HISTORY.2.gz"
printf '%s\n' 'Start-Date: 2026-02-01  10:00:00' 'Commandline: apt-get install -y jq unzip' \
    'Install: jq:amd64 (1.0), libjq1:amd64 (1.0, automatic), libonig5:amd64 (1.0, automatic), unzip:amd64 (6.0)' \
    'End-Date: 2026-02-01  10:00:10' '' | gzip -c > "$APT_HISTORY.1.gz"
# 之后用户自己卸载并重新安装了 unzip：最近一次安装不是本脚本，必须保留。
printf '%s\n' 'Start-Date: 2026-03-01  10:00:00' 'Commandline: apt install unzip' 'Install: unzip:amd64 (6.0)' \
    'End-Date: 2026-03-01  10:00:05' '' 'Start-Date: 2026-03-02  10:00:00' 'Commandline: apt install user-tool' \
    'Install: user-tool:amd64 (1.0)' 'End-Date: 2026-03-02  10:00:05' > "$APT_HISTORY"
record="$(packages_from_history all)"
[[ "$(package_field installed "$record" | tr '\n' ' ')" == 'certbot jq libjq1 libonig5 nginx nginx-common python3-acme python3-certbot ' ]]
# 节点或自有域名目录仍在时拒绝，引导使用 uninstall。
touch "$MARKER" 2>/dev/null || { mkdir -p "$CONFIG_DIR"; touch "$MARKER"; }
[[ "$( (cleanup_packages) 2>&1 )" == *'请使用'*'uninstall'* ]]
rm -rf "$CONFIG_DIR"
# 取消：不做任何修改。
confirm() { return 1; }
before="$(cat "$STATE/installed")"; : > "$STATE/log"
[[ "$(cleanup_packages 2>&1)" == *'已取消'* && "$(cat "$STATE/installed")" == "$before" ]]
if grep -q '^purge 0' "$STATE/log"; then echo '取消后不应真实卸载'; exit 1; fi
# 确认：卸载本脚本的包；用户自己的 unzip、user-tool 及其依赖保留。
confirm() { return 0; }
output="$(cleanup_packages 2>&1)"
for package in nginx nginx-common certbot python3-certbot python3-acme jq libjq1 libonig5; do
    ! is_installed "$package" || { echo "应删除 $package"; printf '%s\n' "$output"; exit 1; }
done
is_installed unzip && is_installed user-tool && is_installed liblmdb0 && is_installed python3 || exit 1
# 再次运行：没有可清理的包。
[[ "$(cleanup_packages 2>&1)" == *'未发现本脚本安装且仍在系统中的软件包'* ]]
# 仅剩被用户软件依赖的包（liblmdb0 ← user-tool）：模拟后直接说明，不询问、不调用真实卸载。
reset_system
apt-get install -y user-tool >/dev/null
printf '%s\n' 'Start-Date: 2026-04-01  10:00:00' 'Commandline: apt-get install -y dnsutils' \
    'Install: liblmdb0:amd64 (1.0, automatic)' 'End-Date: 2026-04-01  10:00:05' > "$APT_HISTORY"
rm -f "$APT_HISTORY".*.gz
confirm() { echo '不应询问'; return 1; }
: > "$STATE/log"
output="$(cleanup_packages 2>&1)"
[[ "$output" == *'liblmdb0'* && "$output" == *'没有可以安全卸载的软件包'* && "$output" != *'不应询问'* ]] || { printf '%s\n' "$output"; exit 1; }
if grep -q '^purge 0' "$STATE/log"; then echo '模拟阶段不得真实卸载'; exit 1; fi
is_installed liblmdb0 || exit 1
# 有可卸载的包时，确认提示前列出模拟通过的包。
apt-get install -y jq >/dev/null
printf '%s\n' '' 'Start-Date: 2026-04-02  10:00:00' 'Commandline: apt-get install -y jq' \
    'Install: jq:amd64 (1.0), libjq1:amd64 (1.0, automatic), libonig5:amd64 (1.0, automatic)' 'End-Date: 2026-04-02  10:00:05' >> "$APT_HISTORY"
confirm() { return 1; }
output="$(cleanup_packages 2>&1)"
[[ "$output" == *'模拟通过，将卸载：jq '* && "$output" == *'已取消'* ]] || { printf '%s\n' "$output"; exit 1; }
is_installed jq || exit 1
APT_HISTORY=/nonexistent/vless-apt-history
printf '软件包记录、依赖保护、在用/改配置保护、缓存清理、安装回滚、旧版历史恢复与 cleanup-packages 测试通过\n'
