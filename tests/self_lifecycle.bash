#!/usr/bin/env bash
# 故障注入：ACME、DNS、systemd 为替身；实际协议测试见 integration/self_tls.bash。
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "${1:-}" != --child ]]; then
    for stage in success dns dns-late provider credentials site-render site-publish cert renewal renew-record timer nginx xray target nat-pending nat-auth public-http; do
        bash "${BASH_SOURCE[0]}" --child "$stage" cloudflare
    done
    bash "${BASH_SOURCE[0]}" --child success http
    printf '自有域名安装、证书/服务失败回滚、域名切换和卸载保护测试通过\n'
    exit 0
fi
STAGE="$2"; METHOD="$3"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TEST_DIR"' EXIT
CONFIG_DIR="$TEST_DIR/xray"; CONFIG="$CONFIG_DIR/config.json"; MARKER="$CONFIG_DIR/.vless-reality-owned"
SERVICE="$TEST_DIR/xray.service"; XRAY_BIN="$TEST_DIR/xray-bin"; LINK_FILE="$TEST_DIR/link"
SELF_POLICY="$TEST_DIR/policy-rc.d"; SELF_DIR="$TEST_DIR/self"; SELF_SITE="$TEST_DIR/site.conf"; SELF_WEB="$TEST_DIR/web"
SELF_RENEW_SERVICE="$TEST_DIR/cert.service"; SELF_RENEW_TIMER="$TEST_DIR/cert.timer"
MANAGER="$TEST_DIR/manager.sh"; SHORTCUT="$TEST_DIR/shortcut"; TFO_SYSCTL="$TEST_DIR/tfo"
mkdir -p "$TEST_DIR/bin" "$TEST_DIR/units"
export PATH="$TEST_DIR/bin:$PATH"
for program in nginx systemctl; do printf '#!/bin/sh\nexit 0\n' > "$TEST_DIR/bin/$program"; chmod 755 "$TEST_DIR/bin/$program"; done
printf 'dns_cloudflare_api_token = abcdefghijklmnopqrstuvwxyz12345\n' > "$TEST_DIR/credentials.ini"
chmod 600 "$TEST_DIR/credentials.ini"
[[ "$STAGE" != credentials ]] || chmod 644 "$TEST_DIR/credentials.ini"
export VLESS_CF_CREDENTIALS="$TEST_DIR/credentials.ini"
need_root() { :; }; need_command() { :; }; ensure_dependencies() { :; }; self_extra_dependencies() { touch "$TEST_DIR/deploy-dependencies"; }; ensure_dns_tool() { :; }
security_dns_snapshot() { printf '{"domain":"%s","A":"203.0.113.1","AAAA":"","CNAME":"","NS":"ns1.example.com.","CAA":""}\n' "$1"; }
DNS_CHECK_COUNT=0
self_dns_check() { (( DNS_CHECK_COUNT += 1 )); [[ "$STAGE" != dns ]] && { [[ "$STAGE" != dns-late ]] || (( DNS_CHECK_COUNT == 1 )); }; }
self_cloudflare_zone() { [[ "$STAGE" != provider ]]; }; self_tls_check() { :; }; self_reject_check() { :; }; self_authority_check() { [[ "$STAGE" != security-rule && "$STAGE" != security-rollback ]]; }; self_loaded_cert_matches() { :; }
public_ipv4() { printf '203.0.113.1'; }; chown() { :; }; getent() { return 2; }; groupadd() { :; }; useradd() { :; }
stat() { if [[ "$*" == '-c %u '* ]]; then printf 0; else command stat "$@"; fi; }
install() {
    local args=() skip=0 arg
    for arg in "$@"; do
        if (( skip )); then skip=0; continue; fi
        case "$arg" in -o|-g) skip=1 ;; *) args+=("$arg") ;; esac
    done
    command install "${args[@]}"
}
save_manager() { cp "$ROOT/install.sh" "$MANAGER"; MANAGER_COPIED=1; }
fetch_release_metadata() { RELEASE_VERSION=26.11.9; }
download_verified_release() { : > "$1"; }
unzip() {
    cat > "${@: -1}/xray" <<'EOF'
#!/bin/sh
case "$1" in
 uuid) echo 00000000-0000-4000-8000-000000000000 ;;
 x25519) printf 'PrivateKey: AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\nPublicKey: BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB\n' ;;
 run) exit 0 ;;
 version) echo 'Xray 26.11.9' ;;
esac
EOF
}
ss() {
    case "$*" in
        *:443*) [[ ! -f "$TEST_DIR/units/active-xray" ]] || printf 'LISTEN 0 1 0.0.0.0:443\n' ;;
        *:8443*) [[ ! -f "$TEST_DIR/units/active-nginx" ]] || printf 'LISTEN 0 1 127.0.0.1:8443\n' ;;
    esac
    return 0
}
nginx() {
    case "$1" in -v) echo nginx/1.22.1 >&2 ;; -T) echo 'include /etc/nginx/conf.d/*.conf;' ;; *) return 0 ;; esac
}
systemctl() {
    local cmd="$1" unit="${@: -1}"
    case "$cmd" in
        cat) return 1 ;;
        is-active) [[ -f "$TEST_DIR/units/active-$unit" ]] ;;
        is-enabled)
            if [[ "$unit" == vless-reality-cert.timer && ! -f "$SELF_RENEW_TIMER" ]]; then
                printf 'Failed to get unit file state for vless-reality-cert.timer: No such file or directory\n' >&2
                return 1
            fi
            [[ -f "$TEST_DIR/units/enabled-$unit" ]] ;;
        is-failed) [[ -f "$TEST_DIR/units/failed-$unit" ]] ;;
        reset-failed) rm -f "$TEST_DIR/units/failed-$unit" ;;
        daemon-reload|reload) return 0 ;;
        start|restart|enable)
            [[ "$STAGE" != nginx || "$unit" != nginx ]] || return 1
            [[ "$STAGE" != xray || "$unit" != xray ]] || return 1
            [[ "$STAGE" != timer || "$unit" != vless-reality-cert.timer ]] || return 1
            [[ "$cmd" != enable ]] || touch "$TEST_DIR/units/enabled-$unit"
            touch "$TEST_DIR/units/active-$unit" ;;
        stop) rm -f "$TEST_DIR/units/active-$unit" ;;
        disable) rm -f "$TEST_DIR/units/enabled-$unit" ;;
        *) return 1 ;;
    esac
}
curl() {
    if [[ "$1" == --version ]]; then printf 'curl HTTP2\n';
    elif [[ "$*" == *'.well-known/acme-challenge/'* ]]; then cat "$SELF_WEB/.well-known/acme-challenge/${*: -1:1}" 2>/dev/null || printf '%s' "${*: -1}" | awk -F/ '{print $NF}';
    # 按实际生成的站点决定首页状态码：minimal 模式的 location 直接返回 404。
    elif [[ -f "$SELF_SITE" ]] && grep -qF 'try_files /.vless-reality-404 =404;' "$SELF_SITE"; then printf '2 404'
    else printf '2 200'; fi
}
mv() {
    [[ "$STAGE" != renew-record || "${@: -1}" != "$SELF_DIR/renew-test.json" ]] || return 1
    [[ "$STAGE" != site-publish || "${@: -1}" != "$SELF_WEB/index.html" ]] || return 1
    command mv "$@"
}
python3() {
    if [[ "$STAGE" == site-render ]]; then printf 'partial page\n'; return 1; fi
    command python3 "$@"
}
self_certbot() {
    if [[ "$1" == certonly ]]; then
        [[ "$STAGE" != cert ]] || return 1
        if [[ "$METHOD" == cloudflare ]]; then
            [[ "$*" == *'--dns-cloudflare --dns-cloudflare-credentials '* && "$*" == *'--dns-cloudflare-propagation-seconds 60'* ]] || return 1
        else [[ "$*" == *'--webroot --webroot-path '* ]] || return 1; fi
        local domain='' previous='' arg
        for arg in "$@"; do [[ "$previous" != -d ]] || domain="$arg"; previous="$arg"; done
        mkdir -p "$SELF_DIR/acme/live/$domain"
        touch "$SELF_DIR/acme/live/$domain/"{cert,fullchain,privkey}.pem
    else
        [[ "$*" == *'--dry-run'* ]] || return 1
        [[ "$STAGE" != renewal && "$STAGE" != domain-renewal ]] || return 1
    fi
}
cp() {
    if [[ "$STAGE" == security-rollback && "${2:-}" == *security-backup.*/site.conf ]]; then return 1; fi
    command cp "$@"
}
self_client_probe() { [[ "$STAGE" != nat-auth ]]; }
self_site_http_matches() { return 0; } # 实际 H2 与逐字节内容比较由协议测试执行。
self_public_probe() {
    case "$STAGE" in nat-pending|nat-auth) return 3 ;; public-http) return 1 ;; *) return 0 ;; esac
}
self_nginx_shared() { return 1; }
# 目标配置错误必须让安装最终检查失败。
if [[ "$STAGE" == target ]]; then self_config_check() { return 1; }; fi
set +e
( set -e; install_self node.example.com "$METHOD" admin@example.com Test > "$TEST_DIR/install.log" 2>&1 )
result=$?
set -e
if (( result == 0 )) || [[ "$STAGE" == nat-pending && "$result" == 3 ]]; then
    [[ "$STAGE" == success || "$STAGE" == nat-pending ]] || { echo "故障 $STAGE 未阻止安装"; exit 1; }
    if [[ "$STAGE" == nat-pending ]]; then
        [[ -f "$CONFIG" && -f "$MARKER" && -f "$LINK_FILE" && -f "$MANAGER" ]]
        [[ -f "$TEST_DIR/units/active-xray" && -f "$TEST_DIR/units/active-nginx" ]]
        jq -e '.result=="pending" and .external=="unverified"' "$SELF_DIR/network-check.json" >/dev/null
        [[ "$(< "$TEST_DIR/install.log")" != *'安装完成：'* && "$(< "$TEST_DIR/install.log")" == *'本地部署已保留'* ]]
    fi
else
    [[ "$STAGE" != success ]] || { cat "$TEST_DIR/install.log"; exit 1; }
    [[ ! -e "$SELF_DIR" && ! -e "$SELF_WEB" && ! -e "$SELF_SITE" && ! -e "$SELF_RENEW_TIMER" && ! -e "$XRAY_BIN" && ! -e "$CONFIG_DIR" ]] || { echo "故障 $STAGE 回滚有残留"; ls -la "$TEST_DIR"; exit 1; }
    [[ "$(< "$TEST_DIR/install.log")" != *'Failed to get unit file state for vless-reality-cert.timer'* ]]
    if [[ "$STAGE" == dns ]]; then
        [[ ! -e "$TEST_DIR/deploy-dependencies" && ! -e "$MANAGER" && ! -e "$SHORTCUT" ]]
        [[ "$(< "$TEST_DIR/install.log")" == *'未开始部署'* && "$(< "$TEST_DIR/install.log")" != *'正在撤销'* ]]
    fi
    exit 0
fi
load_metadata
self_managed_paths_ok
mv "$SELF_DIR/work" "$TEST_DIR/work-kept"
ln -s "$TEST_DIR/work-kept" "$SELF_DIR/work"
if self_managed_paths_ok; then echo '不能沿符号链接操作共享证书目录'; exit 1; fi
rm "$SELF_DIR/work"; mv "$TEST_DIR/work-kept" "$SELF_DIR/work"
# 重复安装受保护。
if (install_self node.example.com "$METHOD" admin@example.com Test >/dev/null 2>&1); then exit 1; fi
[[ "$NODE_MODE" == self && "$(< "$LINK_FILE")" == *'@node.example.com:443?'* ]]
# 旧版本把连接地址改成了 IP（地址切换已移除，记录照常沿用）。
ADDR_MODE=ip; write_marker; show_node >/dev/null; load_metadata
[[ "$ADDR_MODE" == ip && "$(< "$LINK_FILE")" == *'@203.0.113.1:443?'* ]]
old_config="$(sha256sum "$CONFIG")"; old_site="$(sha256sum "$SELF_SITE")"
old_page="$(sha256sum "$SELF_WEB/index.html")"
old_address="$(sha256sum "$MARKER" "$LINK_FILE")"
STAGE=domain-renewal
if (self_domain_apply other.example.com >/dev/null 2>&1); then echo '域名续期失败应回滚'; exit 1; fi
[[ "$(sha256sum "$CONFIG")" == "$old_config" && "$(sha256sum "$SELF_SITE")" == "$old_site" ]]
[[ "$(sha256sum "$SELF_WEB/index.html")" == "$old_page" ]]
[[ "$(sha256sum "$MARKER" "$LINK_FILE")" == "$old_address" ]]
[[ "$(self_state domain)" == node.example.com ]]
STAGE=security-rule
site_before="$(sha256sum "$SELF_SITE" "$SELF_DIR/files.sha256")"
if (security_apply >/dev/null 2>&1); then echo '安全规则检测失败应回滚'; exit 1; fi
[[ "$(sha256sum "$SELF_SITE" "$SELF_DIR/files.sha256")" == "$site_before" ]]
STAGE=security-rollback
if (security_apply >/dev/null 2>&1); then echo '回滚失败必须报错'; exit 1; fi
rollback_dir="$(find "$SELF_DIR/work" -type d -name 'security-backup.*' | head -1)"
[[ -n "$rollback_dir" && -f "$rollback_dir/site.conf" && -f "$rollback_dir/files.sha256" ]]
STAGE=success
cp -a "$rollback_dir/site.conf" "$SELF_SITE"; cp -a "$rollback_dir/files.sha256" "$SELF_DIR/files.sha256"; rm -rf "$rollback_dir"
self_domain_apply other.example.com > "$TEST_DIR/domain.log" 2>&1 || { cat "$TEST_DIR/domain.log"; exit 1; }
load_metadata
[[ "$SNI" == other.example.com && "$ADDR_MODE" == ip && "$(< "$LINK_FILE")" == *'@203.0.113.1:443?'* && "$(< "$LINK_FILE")" == *'&sni=other.example.com&'* ]]
[[ "$(sha256sum "$SELF_WEB/index.html")" == "$old_page" ]]
ADDR_MODE=auto; write_marker; show_node >/dev/null; load_metadata
[[ "$(< "$LINK_FILE")" == *'@other.example.com:443?'* ]]
# 未托管但面板程序在运行：换域名在输入与预检之前就被拒绝。
(
    other_xray_managers() { printf 'mmw-agent '; }
    self_dns_precheck() { touch "$TEST_DIR/precheck-ran"; }
    output="$( (change_self_domain third.example.com) 2>&1)" && exit 1
    [[ "$output" == *'面板等 Xray 管理程序正在运行'* && "$(self_state domain)" == other.example.com && ! -e "$TEST_DIR/precheck-ran" ]] || { printf '%s\n' "$output"; exit 1; }
)
# 托管中更换自有域名：只换证书、站点、安装记录与已保存的可用配置；面板的 Xray 配置与服务不变；失败回滚。
show_node >/dev/null
script_config="$TEST_DIR/script-config.json"; cp -a "$CONFIG" "$script_config"
printf 'vless-reality-handoff-v1\nmanager=mmw-agent\n' > "$(handoff_file)"
jq '.inbounds[0].settings.clients = [{id: "33333333-3333-4333-8333-333333333333", email: "panel"}] | .stats = {}' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
rm -f "$TEST_DIR/units/active-xray"
panel_config="$(sha256sum "$CONFIG")"; good_before="$(sha256sum "$(good_config_file)")"
handoff_before="$(sha256sum "$MARKER" "$SELF_SITE" "$SELF_DIR/state.json" "$SELF_DIR/files.sha256" "$LINK_FILE")"
STAGE=domain-renewal
if (self_domain_handoff_apply third.example.com > "$TEST_DIR/handoff-fail.log" 2>&1); then echo '托管中域名续期失败应回滚'; exit 1; fi
[[ "$(< "$TEST_DIR/handoff-fail.log")" == *'新域名证书续期验证失败'* ]] || { cat "$TEST_DIR/handoff-fail.log"; exit 1; }
[[ "$(sha256sum "$MARKER" "$SELF_SITE" "$SELF_DIR/state.json" "$SELF_DIR/files.sha256" "$LINK_FILE")" == "$handoff_before" ]]
[[ "$(sha256sum "$CONFIG")" == "$panel_config" && "$(sha256sum "$(good_config_file)")" == "$good_before" ]]
[[ -z "$(find "$SELF_DIR/work" -name 'domain-backup.*')" && ! -f "$TEST_DIR/units/active-xray" ]]
STAGE=success
# 前台入口（菜单 14 / sni）：托管中不被拒绝，后台任务完成后提示在面板修改 SNI，不输出旧链接。
SCRIPT_PATH="$ROOT/install.sh"
systemd-run() { [[ "$*" == *' __self-domain-handoff third.example.com' ]] && self_domain_handoff_apply "${@: -1}"; }
output="$(sni_node third.example.com 2>&1)" || { printf '%s\n' "$output"; exit 1; }
[[ "$output" == *'只更换本脚本的网站与证书'* && "$output" == *'SNI（serverNames）改为 third.example.com'* && "$output" == *'127.0.0.1:8443'* && "$output" != *'vless://'* ]] || { printf '%s\n' "$output"; exit 1; }
load_metadata
[[ "$SNI" == third.example.com && "$(self_state domain)" == third.example.com ]]
[[ "$(sha256sum "$CONFIG")" == "$panel_config" && ! -f "$TEST_DIR/units/active-xray" ]]
grep -qF 'server_name third.example.com;' "$SELF_SITE" && self_file_owned "$SELF_SITE" && self_file_owned "$SELF_DIR/state.json"
jq -e '.inbounds[0].streamSettings.realitySettings.serverNames == ["third.example.com"] and .inbounds[0].settings.clients[0].id == "00000000-0000-4000-8000-000000000000"' "$(good_config_file)" >/dev/null
[[ "$(stat -c %a "$(good_config_file)")" == 600 && -z "$(find "$SELF_DIR/work" -name 'domain-backup.*')" ]]
# 托管状态：面板节点仍用旧 SNI 时提示；面板改好后显示一致。
[[ "$(handoff_sni_report 2>&1)" == *'other.example.com，与网站域名 third.example.com 不一致'* ]]
jq '.inbounds[0].streamSettings.realitySettings.serverNames = ["third.example.com"]' "$CONFIG" > "$CONFIG.new" && mv "$CONFIG.new" "$CONFIG"
[[ "$(handoff_sni_report 2>&1)" == *'与网站域名 third.example.com 一致'* ]]
[[ "$(sni_node third.example.com 2>&1)" == *'域名未改变'* ]]
# 托管中面板程序运行是正常状态，换网站域名不受“面板运行时拒绝”的限制。
( other_xray_managers() { printf 'mmw-agent '; }; [[ "$(sni_node third.example.com 2>&1)" == *'域名未改变'* ]] )
# 托管中：确认 DNS 安全基线允许执行（换 IP 后使用），完整安全检查仍拒绝。
rm -f "$SELF_DIR/security-dns.json"
security_check --accept-dns > "$TEST_DIR/accept.log" 2>&1 || { cat "$TEST_DIR/accept.log"; exit 1; }
jq -e '.domain == "third.example.com"' "$SELF_DIR/security-dns.json" >/dev/null
output="$( (security_check) 2>&1)" && exit 1
[[ "$output" == *'节点已交给面板托管'* ]] || { printf '%s\n' "$output"; exit 1; }
# 托管中换 IP：只更新记录的公网 IPv4，提示更新面板与 DNS 基线；DNS 未指向新 IP 时警告。
(
    public_ipv4() { printf '198.51.100.9'; }
    link_before="$(sha256sum "$LINK_FILE" "$CONFIG")"
    output="$(refresh_ip 2>&1)"
    [[ "$output" == *'→ 198.51.100.9'* && "$output" == *'security-check --accept-dns'* && "$output" != *'A 记录尚未指向'* ]] || { printf '%s\n' "$output"; exit 1; }
    [[ "$(sed -n 4p "$MARKER")" == 198.51.100.9 && "$(sha256sum "$LINK_FILE" "$CONFIG")" == "$link_before" ]]
    self_dns_check() { return 1; }
    public_ipv4() { printf '198.51.100.10'; }
    [[ "$(refresh_ip 2>&1)" == *'A 记录尚未指向当前 VPS（198.51.100.10）'* ]]
)
# 已保存的可用配置无法改用新域名时删除它（收回改用 --rebuild），域名仍完成切换。
printf '{}\n' > "$(good_config_file)"; chmod 600 "$(good_config_file)"
self_domain_handoff_apply fourth.example.com > "$TEST_DIR/handoff-domain.log" 2>&1 || { cat "$TEST_DIR/handoff-domain.log"; exit 1; }
[[ ! -e "$(good_config_file)" && "$(< "$TEST_DIR/handoff-domain.log")" == *'takeback --rebuild'* ]]
load_metadata; [[ "$SNI" == fourth.example.com ]]
# 恢复本脚本管理的配置，供后续测试使用。
jq '.inbounds[0].streamSettings.realitySettings.serverNames = ["fourth.example.com"]' "$script_config" > "$CONFIG"
rm -f -- "$(handoff_file)"; touch "$TEST_DIR/units/active-xray"
# hook 缺失不能仅凭旧的 dry-run 记录报续期正常。
mv "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx" "$SELF_DIR/work/hook-backup"
if self_renew_ready >/dev/null 2>&1; then echo '缺失 hook 不应通过检查'; exit 1; fi
mv "$SELF_DIR/work/hook-backup" "$SELF_DIR/acme/renewal-hooks/deploy/reload-nginx"
before_page_change="$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE" "$SELF_SITE" "$SELF_DIR/state.json")"
website_random >/dev/null
[[ "$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE" "$SELF_SITE" "$SELF_DIR/state.json")" == "$before_page_change" ]]
[[ "$(sha256sum "$SELF_WEB/index.html")" != "$old_page" ]]; self_file_owned "$SELF_WEB/index.html"
# 网页模式与回落限流：只改站点和 state.json 并同步归属记录；检查失败回滚；卸载时一并删除。
website_limit_valid 64k 32 10 && website_limit_valid 1m 4 1000 && website_limit_valid 8k 1024 1
for bad in '4k 32 10' '2g 32 10' '64x 32 10' '64k 3 10' '64k 2000 10' '64k 32 0' '64k 32 1001' '0 32 10'; do
    # shellcheck disable=SC2086
    if website_limit_valid $bad; then echo "应拒绝限流参数：$bad"; exit 1; fi
done
if (website_command limit on 4k 32 10 >/dev/null 2>&1); then echo '无效参数不应修改'; exit 1; fi
if (website_command mode hidden >/dev/null 2>&1); then exit 1; fi
STAGE=security-rule
site_before="$(sha256sum "$SELF_SITE" "$SELF_DIR/state.json" "$SELF_DIR/files.sha256")"
if (website_command mode minimal >/dev/null 2>&1); then echo '检查失败时网页模式应回滚'; exit 1; fi
[[ "$(sha256sum "$SELF_SITE" "$SELF_DIR/state.json" "$SELF_DIR/files.sha256")" == "$site_before" ]]
STAGE=success
website_command mode minimal > "$TEST_DIR/website.log" 2>&1 || { cat "$TEST_DIR/website.log"; exit 1; }
website_command limit on > "$TEST_DIR/website.log" 2>&1 || { cat "$TEST_DIR/website.log"; exit 1; }
# 不带参数时默认取最小值 8k 4 1（突发 2）。
[[ "$(self_site_mode)" == minimal && "$(self_site_limit)" == '8k 4 1' && "$(self_expected_code)" == 404 ]]
grep -qF 'try_files /.vless-reality-404 =404;' "$SELF_SITE" && ! grep -qF 'try_files $uri' "$SELF_SITE" || exit 1
grep -qF 'limit_req_zone $server_name zone=vless_reality_self_req:1m rate=1r/s;' "$SELF_SITE"
grep -qF 'limit_conn vless_reality_self_conn 4;' "$SELF_SITE" && grep -qF 'limit_rate 8k;' "$SELF_SITE"
grep -qF 'burst=2 nodelay' "$SELF_SITE" && grep -qF 'limit_req_status 503;' "$SELF_SITE"
self_file_owned "$SELF_SITE" && self_file_owned "$SELF_DIR/state.json"
[[ "$(website_command mode minimal 2>&1)" == *'无需修改'* && "$(website_command limit on 8k 4 1 2>&1)" == *'无需修改'* ]]
wr="$( (website_random) 2>&1)" || true
[[ "$wr" == *'minimal 模式'* ]] || { printf '%s\n' "$wr"; exit 1; }
ws="$(website_status 2>&1)" || true
[[ "$ws" == *'网页模式：minimal'*'回落限流：已开启（每连接 8k/s，同时连接 4，每秒请求 1'*'首页 HTTP/2 404'* ]] || { printf '%s\n' "$ws"; exit 1; }
# 换回 normal 与关闭限流；再开启后卸载，验证不留残留。
website_command mode normal >/dev/null 2>&1 && website_command limit off >/dev/null 2>&1
grep -qF 'try_files $uri $uri/ =404;' "$SELF_SITE" && ! grep -qE 'limit_(req|conn|rate)' "$SELF_SITE" && [[ "$(self_expected_code)" == 200 ]] || exit 1
website_command mode minimal >/dev/null 2>&1 && website_command limit on 128k 64 20 >/dev/null 2>&1
grep -qF 'limit_rate 128k;' "$SELF_SITE" && grep -qF 'burst=40 nodelay' "$SELF_SITE"
[[ -z "$(find "$SELF_DIR/work" -name 'website-backup.*')" ]]
mkdir "$SELF_DIR/work/site-backup.orphan"; cp "$SELF_WEB/index.html" "$SELF_DIR/work/site-backup.orphan/index.html"
printf 'interrupted page\n' > "$SELF_WEB/.well-known/acme-challenge/.page.orphan"
# 安全检查记录应随项目目录一起清理。
printf '{"external":"unverified"}\n' > "$SELF_DIR/security-last.json"
# 中断的包安装保护文件也应随卸载清理。
printf '#!/bin/sh\n# vless-reality-self package guard\nexit 101\n' > "$SELF_POLICY"
self_track "$SELF_POLICY"
# 改动的站点文件、用户新增数据必须被保护。
printf '\n# user change\n' >> "$SELF_SITE"
if self_cleanup_preflight >/dev/null 2>&1; then echo '不能删除已修改站点'; exit 1; fi
sed -i '$d' "$SELF_SITE"; sed -i '$d' "$SELF_SITE"
printf 'foreign\n' > "$SELF_WEB/user.txt"
if self_cleanup_preflight >/dev/null 2>&1; then echo '不能删除用户网站数据'; exit 1; fi
rm "$SELF_WEB/user.txt"
confirm() { return 0; }
touch "$TEST_DIR/units/failed-vless-reality-cert.service"
(uninstall_node) > "$TEST_DIR/uninstall.log" 2>&1 || { cat "$TEST_DIR/uninstall.log"; exit 1; }
[[ ! -e "$SELF_DIR" && ! -e "$SELF_WEB" && ! -e "$SELF_SITE" && ! -e "$SELF_RENEW_SERVICE" && ! -e "$SELF_RENEW_TIMER" && ! -e "$CONFIG_DIR" && ! -e "$MANAGER" && ! -e "$LINK_FILE" && ! -e "$SELF_POLICY" && ! -e "${SELF_RENEW_SERVICE%.service}-alert.service" ]]
[[ ! -e "$TEST_DIR/units/failed-vless-reality-cert.service" ]]
