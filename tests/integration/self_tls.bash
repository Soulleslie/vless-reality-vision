#!/usr/bin/env bash
# 仅在一次性测试容器内运行；真实 Nginx/OpenSSL/Xray，本地测试 CA，不接触 ACME 生产环境。
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
XRAY_BIN="${1:?请指定官方 Xray 二进制}"
TEST_DIR="$(mktemp -d)"; server_pid=''; http_pid=''; https_pid=''
trap 'for pid in "$server_pid" "$http_pid" "$https_pid"; do [[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true; done; nginx -s quit 2>/dev/null || true; rm -rf "$TEST_DIR"' EXIT
[[ $EUID == 0 && -f /.dockerenv ]] || { echo '仅限一次性容器'; exit 1; }
rm -f /etc/nginx/sites-enabled/default
SELF_DIR=/etc/vless-reality-self; SELF_WEB=/var/www/vless-reality-self
mkdir -p "$SELF_DIR/acme/live/node.example.test" "$SELF_DIR/work" "$SELF_DIR/logs"; : > "$SELF_DIR/files.sha256"
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -subj /CN=Test-CA -keyout "$TEST_DIR/ca.key" -out "$TEST_DIR/ca.crt" >/dev/null 2>&1
cp "$TEST_DIR/ca.crt" /usr/local/share/ca-certificates/vless-test-ca.crt
update-ca-certificates >/dev/null 2>&1
openssl req -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -subj /CN=node.example.test \
    -keyout "$SELF_DIR/acme/live/node.example.test/privkey.pem" -out "$TEST_DIR/leaf.csr" >/dev/null 2>&1
printf 'subjectAltName=DNS:node.example.test\nextendedKeyUsage=serverAuth\n' > "$TEST_DIR/ext"
openssl x509 -req -in "$TEST_DIR/leaf.csr" -CA "$TEST_DIR/ca.crt" -CAkey "$TEST_DIR/ca.key" -CAcreateserial -days 30 \
    -extfile "$TEST_DIR/ext" -out "$SELF_DIR/acme/live/node.example.test/cert.pem" >/dev/null 2>&1
cat "$SELF_DIR/acme/live/node.example.test/cert.pem" "$TEST_DIR/ca.crt" > "$SELF_DIR/acme/live/node.example.test/fullchain.pem"
SELF_METHOD=cloudflare
security_dns_baseline() { return 0; } # DNS 由独立单元测试覆盖；本容器域名非公网 DNS。
self_site_write; self_nginx_write node.example.test
nginx -t; nginx
self_listener_check
self_tls_check node.example.test 127.0.0.1:8443
self_http_check node.example.test 127.0.0.1 8443
self_loaded_cert_matches node.example.test
self_reject_check node.example.test
self_authority_check node.example.test
page_digest="$(sha256sum "$SELF_WEB/index.html")"
for attempt in 1 2; do
    curl --noproxy '*' --http2 -fsS --resolve node.example.test:8443:127.0.0.1 https://node.example.test:8443/ -o "$TEST_DIR/page.html"
    cmp "$SELF_WEB/index.html" "$TEST_DIR/page.html"
done
printf 'vless-reality-self-v1\n' > "$SELF_DIR/.owned"
printf '# external site references %s/acme\n' "$SELF_DIR" > /etc/nginx/conf.d/other-test.conf
if self_cleanup_preflight >/dev/null 2>&1; then echo '共享证书引用未受保护'; exit 1; fi
rm /etc/nginx/conf.d/other-test.conf
# 使用实际的非 root Xray 服务和客户端；代理请求进入独立的本地 HTTP 测试源。
groupadd --system xray; useradd --system --gid xray --shell /usr/sbin/nologin xray
CONFIG_DIR=/usr/local/etc/xray; CONFIG="$CONFIG_DIR/config.json"; MARKER="$CONFIG_DIR/.vless-reality-owned"
install -d -o root -g xray -m 750 "$CONFIG_DIR"
NODE_MODE=self; PORT=443; SNI=node.example.test; TFO_ENABLED=0; SHORT_ID=0123456789abcdef
uuid="$("$XRAY_BIN" uuid)"; mapfile -t keys < <(generate_reality_keys)
PUBLIC_KEY="${keys[1]}"
container_ip="$(hostname -I | awk '{print $1}')"
SERVER_IP="$container_ip"; NODE_NAME=Self-Test
# 测试域名仅在一次性容器内解析；公网 DNS 校验由独立故障用例覆盖。
printf '%s node.example.test connect.example.test\n' "$container_ip" >> /etc/hosts
jq -n --arg domain "$SNI" '{domain:$domain,method:"cloudflare",nginx_active:false,nginx_enabled:false}' > "$SELF_DIR/state.json"
self_track "$SELF_DIR/state.json"
if command curl --noproxy '*' --connect-timeout 2 --max-time 3 --resolve "$SNI:8443:$container_ip" -fsS "https://$SNI:8443/" -o /dev/null 2>/dev/null; then echo '非回环接口不应能访问 8443'; exit 1; fi
start_server() {
    setpriv --reuid=xray --regid=xray --init-groups "$XRAY_BIN" run -config "$CONFIG" 7>&- 8>&- 9>&- >> "$TEST_DIR/server.log" 2>&1 & server_pid=$!
    printf '%s\n' "$server_pid" > "$TEST_DIR/server.pid"
    sleep 0.3
}
stop_server() {
    local attempt
    kill "$server_pid"
    wait "$server_pid" 2>/dev/null || true
    for attempt in {1..30}; do
        if [[ -z "$(ss -H -ltn 'sport = :443')" ]]; then server_pid=''; return 0; fi
        sleep 0.1
    done
    return 1
}
systemctl() {
    local attempt
    case "$1" in
        is-active) if [[ "${@: -1}" == nginx ]]; then [[ -s /run/nginx.pid ]] && kill -0 "$(< /run/nginx.pid)" 2>/dev/null;
            elif [[ "${@: -1}" == xray ]]; then [[ -n "$server_pid" ]] && kill -0 "$server_pid" 2>/dev/null; else return 1; fi ;;
        restart) stop_server; start_server ;;
        reload) nginx -s reload ;;
        stop) if [[ "${@: -1}" == nginx ]]; then
                nginx -s quit || return 1
                for attempt in {1..30}; do [[ -s /run/nginx.pid ]] || return 0; sleep 0.1; done
                return 1
            else [[ -z "$server_pid" ]] || stop_server; fi ;;
        daemon-reload|disable) return 0 ;;
        show) if [[ "$*" == *MainPID* ]]; then printf '%s\n' "$server_pid"; else printf 'xray\n'; fi ;;
        *) return 1 ;;
    esac
}
mkdir -p "$TEST_DIR/origin"; chmod 755 "$TEST_DIR" "$TEST_DIR/origin"
printf 'proxy transport reached\n' > "$TEST_DIR/origin/index.html"
python3 -m http.server 18080 --bind 0.0.0.0 --directory "$TEST_DIR/origin" > "$TEST_DIR/origin.log" 2>&1 & http_pid=$!
openssl s_server -quiet -www -accept 18443 -cert "$SELF_DIR/acme/live/$SNI/cert.pem" \
    -cert_chain "$TEST_DIR/ca.crt" -key "$SELF_DIR/acme/live/$SNI/privkey.pem" > "$TEST_DIR/https-origin.log" 2>&1 & https_pid=$!
for attempt in {1..20}; do
    if [[ -n "$(ss -H -ltn 'sport = :18443')" ]]; then break; fi
    sleep 0.1
done
# 切换验证通过真实 SOCKS/Xray 连接本地 HTTPS 源，包含目标 TLS 握手。
curl() {
    local args=() arg
    for arg in "$@"; do
        if [[ "${NAT_TEST:-0}" == 1 && "$arg" == "$SNI:443:93.184.215.14" ]]; then
            printf '0 000 0.000000 0.000000'; return 28
        fi
        case "$arg" in
            https://www.debian.org/|https://www.cloudflare.com/cdn-cgi/trace)
                if [[ "$*" == *'--max-time 8 '* ]]; then arg="https://$SNI:18443/";
                else arg="http://$container_ip:18080/"; fi ;;
        esac
        args+=("$arg")
    done
    if [[ "$*" == *'--proxy '* && "$*" == *'--max-time 8 '* ]]; then
        local result=0
        command curl "${args[@]}" 2>> "$TEST_DIR/transport-curl.log" || result=$?
        printf '请求退出码：%s\n' "$result" >> "$TEST_DIR/transport-curl.log"
        return "$result"
    fi
    command curl "${args[@]}"
}
switch_address() (
    public_ipv4() { printf '%s' "$container_ip"; }
    self_dns_check() { return 0; }
    address_node "$@" > "$TEST_DIR/address.log"
)
switch_transport() {
    local result=0
    transport_apply "$1" > "$TEST_DIR/transport.log" 2>&1 || result=$?
    # transport_apply 模拟后台任务，子进程重启的 Xray 仍须由测试主进程清理。
    server_pid="$(< "$TEST_DIR/server.pid")"
    if (( result )); then
        cat "$TEST_DIR/transport.log"
        if [[ -f "$TEST_DIR/transport-curl.log" ]]; then cat "$TEST_DIR/transport-curl.log"; fi
        tail -25 "$TEST_DIR/server.log"
        return "$result"
    fi
}
for mode in off native xorpub random; do
    CLIENT_ENCRYPTION=none; VLESS_DECRYPTION=none
    if [[ "$mode" != off ]]; then mapfile -t pair < <(generate_vless_encryption_pair "$mode"); VLESS_DECRYPTION="${pair[0]}"; CLIENT_ENCRYPTION="${pair[1]}"; fi
    write_config "$uuid" "${keys[0]}"
    # 测试源为私网地址；仅在隔离容器的配置中显式放行该地址和端口。
    jq --arg ip "$container_ip/32" '(.outbounds[] | select(.protocol=="freedom") | .settings.finalRules)=[{action:"allow",network:"tcp",ip:[$ip],port:"18080,18443"}]' "$CONFIG" > "$TEST_DIR/scoped.json"
    cat "$TEST_DIR/scoped.json" > "$CONFIG"
    config_ok
    write_marker
    start_server
    self_http_check "$SNI" "$container_ip" 443
    self_reject_check "$SNI" "$container_ip:443"
    self_authority_check "$SNI" 443 "$container_ip"
    for protocol in --http1.1 --http2; do
        for host in "NODE.EXAMPLE.TEST" "$SNI:443"; do
            result="$(command curl --noproxy '*' -sS "$protocol" --resolve "$SNI:443:$container_ip" -H "Host: $host" -o /dev/null -w '%{http_code}' "https://$SNI/")"
            [[ "$result" == 200 ]]
        done
    done
    result="$(command curl --noproxy '*' -sS --http1.0 --resolve "$SNI:443:$container_ip" -H 'Host:' -o /dev/null -w '%{http_code}' "https://$SNI/")"
    [[ "$result" == 421 ]]
    result="$(command curl --noproxy '*' -sS --http1.1 --resolve "$SNI:443:$container_ip" --request-target 'http://invalid.example/' -o /dev/null -w '%{http_code}' "https://$SNI/")"
    [[ "$result" == 421 ]]
    self_client_probe "$SNI" "$container_ip"
    show_node >/dev/null
    security_permissions; security_link_check; self_key_pair_check; security_service_user
    # IP/域名两种 Address 均进行真实 REALITY/Vision 请求；地址操作不能触碰配置、网站、证书或运行进程。
    address_before="$(sha256sum "$CONFIG" "$SELF_SITE" "$SELF_WEB/index.html" "$SELF_DIR/state.json" "$SELF_DIR/acme/live/$SNI/"*.pem)"
    address_pid="$server_pid"
    switch_address ip; load_metadata
    [[ "$(< "$LINK_FILE")" == *"@$container_ip:443?"* && "$(< "$LINK_FILE")" == *"&sni=$SNI&"* ]]
    security_link_check; self_client_probe "$SNI" "$(client_address)"
    switch_address domain; load_metadata
    [[ "$(< "$LINK_FILE")" == *"@$SNI:443?"* ]]
    security_link_check; self_client_probe "$SNI" "$(client_address)"
    if [[ "$mode" == off ]]; then
        # 普通模式复用同一真实 TLS 目标作隔离替身；连接域名和第三方 SNI 独立保存。
        NODE_MODE=external; ADDR_MODE=auto; ADDR_DOMAIN=''; write_marker
        switch_address domain connect.example.test; load_metadata
        [[ "$(< "$LINK_FILE")" == *'@connect.example.test:443?'* && "$SNI" == node.example.test ]]
        self_client_probe "$SNI" "$(client_address)"
        switch_address ip; load_metadata
        [[ "$(client_address)" == "$container_ip" ]]
        self_client_probe "$SNI" "$(client_address)"
        NODE_MODE=self; ADDR_MODE=domain; ADDR_DOMAIN=''; write_marker; show_node >/dev/null
    fi
    [[ "$(sha256sum "$CONFIG" "$SELF_SITE" "$SELF_WEB/index.html" "$SELF_DIR/state.json" "$SELF_DIR/acme/live/$SNI/"*.pem)" == "$address_before" ]]
    [[ "$server_pid" == "$address_pid" ]]; kill -0 "$address_pid"
    printf '真实 IP/域名 Address 切换、SNI/证书/配置保留及免重启 / %s 通过\n' "$mode"
    page_invariants="$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE" "$SELF_SITE" "$SELF_DIR/state.json" "$SELF_DIR/acme/live/$SNI/"*.pem)"
    nginx_pid="$(< /run/nginx.pid)"
    page_started="$(date +%s%3N)"
    website_random > "$TEST_DIR/website-random.log" 2>&1 || { cat "$TEST_DIR/website-random.log"; exit 1; }
    printf '网页更换本机实测 / %s：%s ms\n' "$mode" "$(( $(date +%s%3N) - page_started ))"
    [[ "$(sha256sum "$SELF_WEB/index.html")" != "$page_digest" ]]
    page_digest="$(sha256sum "$SELF_WEB/index.html")"
    [[ "$(sha256sum "$CONFIG" "$MARKER" "$LINK_FILE" "$SELF_SITE" "$SELF_DIR/state.json" "$SELF_DIR/acme/live/$SNI/"*.pem)" == "$page_invariants" ]]
    [[ "$server_pid" == "$address_pid" && "$(< /run/nginx.pid)" == "$nginx_pid" ]]; kill -0 "$address_pid"
    self_file_owned "$SELF_WEB/index.html"; self_site_http_matches "$SNI" "$SELF_WEB/index.html"
    self_http_check "$SNI" "$container_ip" 443
    self_client_probe "$SNI" "$container_ip"
    [[ -z "$(find "$SELF_DIR/work" -name 'site-backup.*' -o -name 'site-response.*')" && -z "$(find "$SELF_WEB" -name '.page.*')" ]]
    printf '真实随机网页更换、HTTPS/H2 内容、节点/证书/链接保留及免重启 / %s 通过\n' "$mode"
    before="$(wc -l < "$TEST_DIR/origin.log")"
    for bad in bad-uuid bad-reality bad-public-key; do
        result=0; self_client_probe "$SNI" "$container_ip" 443 "$bad" || result=$?
        [[ "$result" == 1 ]] || { echo "错误认证应被拒绝而非测试准备失败：$bad / $result"; exit 1; }
    done
    [[ "$(wc -l < "$TEST_DIR/origin.log")" == "$before" ]] || { echo '错误认证不应访问代理目的站'; exit 1; }
    if [[ "$mode" == off ]]; then
        # 模拟上一 PR 的已归属旧模板，验证升级命令实际加载 Host 严格校验。
        digest="$(sha256sum "$CONFIG")"
        sed -i '/^map /d; /if (\$vless_self_/d; /if (\$host /d; /return 421;/d' "$SELF_SITE"
        self_track "$SELF_SITE"; nginx -t; nginx -s reload; sleep 0.3
        if self_authority_check "$SNI"; then echo '旧模板不应虚假通过 Host 检查'; exit 1; fi
        security_apply > "$TEST_DIR/security-apply.log" 2>&1 || { cat "$TEST_DIR/security-apply.log"; exit 1; }
        [[ "$(sha256sum "$CONFIG")" == "$digest" ]]
    fi
    self_authority_check "$SNI" 443 "$container_ip"
    if [[ "$mode" == off ]]; then
        # 仅 DNS/账户与系统调度是替身；权限、进程 UID、TLS、Host、正负向代理请求均真实执行。
        (
            public_ipv4() { printf '%s' "$container_ip"; }
            self_dns_check() { return 0; }
            security_dns_changed() { return 3; }
            security_caa_check() { return 3; }
            self_renew_ready() { return 0; }
            security_check
        ) > "$TEST_DIR/security-check.log" 2>&1 || { cat "$TEST_DIR/security-check.log"; exit 1; }
        jq -e '.failed_checks==0 and .external=="unverified"' "$SELF_DIR/security-last.json" >/dev/null
        [[ "$(stat -c %a "$SELF_DIR/security-last.json")" == 600 ]]
        # 仅注入公网 TCP 超时；NAT 路由判定及本地 TLS、HTTP/2、Vision 客户端均真实执行。
        (
            NAT_TEST=1
            public_ipv4() { printf '93.184.215.14'; }
            self_dns_check() { return 0; }; self_renew_ready() { return 0; }
            rc=0; check_self || rc=$?
            [[ "$rc" == 3 ]]
            self_http_check "$SNI" 127.0.0.1 443
            kill -0 "$server_pid"
        ) > "$TEST_DIR/nat-check.log" 2>&1 || { cat "$TEST_DIR/nat-check.log"; exit 1; }
        jq -e '.result=="pending" and .external=="unverified" and .public_probe=="unverified"' "$SELF_DIR/network-check.json" >/dev/null
        [[ "$(stat -c %a "$SELF_DIR/network-check.json")" == 600 ]]
    fi
    if [[ "$mode" == off ]]; then
        # 网页模式与回落限流：真实 Nginx 返回 404、超限返回 503；只重载 Nginx，Xray 进程不变。
        website_pid="$server_pid"
        website_command mode minimal > "$TEST_DIR/website.log" 2>&1 || { cat "$TEST_DIR/website.log"; exit 1; }
        [[ "$(command curl --noproxy '*' --http2 -sS -o /dev/null -w '%{http_code}' --resolve "$SNI:443:$container_ip" "https://$SNI/")" == 404 ]]
        self_http_check "$SNI" "$container_ip" 443
        self_authority_check "$SNI" 443 "$container_ip"
        website_command limit on > "$TEST_DIR/website.log" 2>&1 || { cat "$TEST_DIR/website.log"; exit 1; }
        nginx -t >/dev/null 2>&1
        sleep 3
        codes="$(for attempt in {1..10}; do command curl --noproxy '*' --http1.1 -sS -o /dev/null -w '%{http_code}\n' \
            --resolve "$SNI:8443:127.0.0.1" "https://$SNI:8443/"; done | sort | uniq -c | tr '\n' ' ')"
        [[ "$codes" == *' 404 '* && "$codes" == *' 503 '* ]] || { echo "回落限流未按预期生效：$codes"; exit 1; }
        sleep 3
        website_command limit off > "$TEST_DIR/website.log" 2>&1 || { cat "$TEST_DIR/website.log"; exit 1; }
        website_command mode normal > "$TEST_DIR/website.log" 2>&1 || { cat "$TEST_DIR/website.log"; exit 1; }
        self_site_http_matches "$SNI" "$SELF_WEB/index.html"
        self_http_check "$SNI" "$container_ip" 443
        [[ "$server_pid" == "$website_pid" ]]; kill -0 "$server_pid"
        [[ -z "$(find "$SELF_DIR/work" -name 'website-backup.*')" ]]
        self_file_owned "$SELF_SITE"; self_file_owned "$SELF_DIR/state.json"
        printf '真实 Nginx：网页 404 模式、回落限流 503、恢复与 Xray 不重启通过\n'
    fi
    transport_invariants="$(sha256sum "$SELF_SITE" "$SELF_WEB/index.html" "$SELF_DIR/acme/live/$SNI/"*.pem)"
    original_marker="$(head -10 "$MARKER")"
    tcp_config="$(jq -S . "$CONFIG" | sha256sum)"; tcp_link="$(sha256sum "$LINK_FILE")"
    switch_transport xhttp
    [[ "$(config_transport)" == xhttp && "$(config_uuid)" == "$uuid" && ! -e "$SELF_DIR/network-check.json" ]]
    path="$(config_xhttp_path)"
    [[ "$(< "$LINK_FILE")" == *"&type=xhttp&path=%2F${path#/}&mode=auto"* && "$(< "$LINK_FILE")" != *'&flow='* ]]
    security_link_check
    self_http_check "$SNI" "$container_ip" 443
    self_client_probe "$SNI" "$container_ip"
    if [[ "$mode" == off ]]; then
        before="$(wc -l < "$TEST_DIR/origin.log")"
        result=0; self_client_probe "$SNI" "$container_ip" 443 bad-uuid || result=$?
        [[ "$result" == 1 && "$(wc -l < "$TEST_DIR/origin.log")" == "$before" ]]
        self_authority_check "$SNI" 443 "$container_ip"
        # v2.5.0 已运行的 XHTTP 没有第 11 行，切回时接管实际正在用的 Path。
        sed -i '11,$d' "$MARKER"
    fi
    xhttp_link="$(sha256sum "$LINK_FILE")"
    switch_transport tcp
    [[ "$(jq -S . "$CONFIG" | sha256sum)" == "$tcp_config" && "$(sha256sum "$LINK_FILE")" == "$tcp_link" ]]
    [[ "$(head -10 "$MARKER")" == "$original_marker" && "$(sed -n '11p' "$MARKER")" == "$path" ]]
    [[ "$(sha256sum "$SELF_SITE" "$SELF_WEB/index.html" "$SELF_DIR/acme/live/$SNI/"*.pem)" == "$transport_invariants" ]]
    if [[ "$mode" == off ]]; then
        switch_transport xhttp
        [[ "$(config_xhttp_path)" == "$path" && "$(sha256sum "$LINK_FILE")" == "$xhttp_link" ]]
        # 实际运行 TCP 配置但在事务收尾前强制结束后台任务，然后恢复原 XHTTP 节点。
        rc=0
        (
            sync() {
                if [[ "$*" == "-- $CONFIG $MARKER" ]]; then kill -KILL "$BASHPID"; fi
                command sync "$@"
            }
            transport_apply tcp
        ) > "$TEST_DIR/interrupted.log" 2>&1 || rc=$?
        server_pid="$(< "$TEST_DIR/server.pid")"
        [[ "$rc" == 137 && "$(config_transport)" == tcp ]] || { cat "$TEST_DIR/interrupted.log"; exit 1; }
        transport_pending
        transport_recover > "$TEST_DIR/recovered.log" 2>&1 || { cat "$TEST_DIR/recovered.log"; exit 1; }
        server_pid="$(< "$TEST_DIR/server.pid")"
        [[ "$(config_xhttp_path)" == "$path" && "$(sha256sum "$LINK_FILE")" == "$xhttp_link" ]]
        self_client_probe "$SNI" "$container_ip"
        self_http_check "$SNI" "$container_ip" 443
        printf '真实 Xray 在后台任务被强制结束后恢复 XHTTP、原链接和 HTTPS 回落通过\n'
    fi
    printf '真实 TCP + Vision / XHTTP 双向切换、导入链接与 HTTPS 回落 / %s 通过\n' "$mode"
    stop_server
    [[ "$(sha256sum "$SELF_WEB/index.html")" == "$page_digest" ]]
    printf '真实 HTTPS/Host/SNI、认证拒绝、权限及回落限速/Vision/%s 通过\n' "$mode"
done
# 实际删除容器内资源与账号，不触碰只读挂载的官方二进制或仓库。
tested_binary="$XRAY_BIN"; XRAY_BIN=/usr/local/bin/xray
install -m 755 "$tested_binary" "$XRAY_BIN"
cp "$ROOT/install.sh" "$MANAGER"; chmod 700 "$MANAGER"
printf '%s\n' "$SHORTCUT_TAG" > "$SHORTCUT"; chmod 755 "$SHORTCUT"
printf 'ExecStart=/usr/local/bin/xray run -config /usr/local/etc/xray/config.json\n' > "$SERVICE"
mkdir -p "$SELF_DIR/logs"; printf 'private log\n' > "$SELF_DIR/logs/test.log"
# 模拟 SIGKILL 留在私有工作目录的半成品，卸载应一并清理。
printf 'interrupted page\n' > "$SELF_DIR/work/site.orphan"
printf 'interrupted public HTML\n' > "$SELF_WEB/.well-known/acme-challenge/.page.orphan"
mkdir "$SELF_DIR/work/site-backup.orphan"; cp "$SELF_WEB/index.html" "$SELF_DIR/work/site-backup.orphan/index.html"
mkdir "$SELF_DIR/work/token-backup.orphan" "$SELF_DIR/logs/token-probe.orphan"
printf 'private old token fixture\n' > "$SELF_DIR/work/token-backup.orphan/old.ini"
printf 'redacted token diagnostic\n' > "$SELF_DIR/logs/token-probe.orphan/provider.log"
printf 'dns_cloudflare_api_token = cleanup-test-only\n' > "$SELF_DIR/cloudflare.ini"
self_track "$SELF_DIR/cloudflare.ini"
confirm() { return 0; }
uninstall_node
for path in "$XRAY_BIN" "$SERVICE" "$CONFIG_DIR" "$SELF_DIR" "$SELF_SITE" "$SELF_WEB" "$MANAGER" "$SHORTCUT" "$LINK_FILE"; do
    [[ ! -e "$path" && ! -L "$path" ]] || { echo "实际卸载仍残留：$path"; exit 1; }
done
if getent passwd xray >/dev/null || getent group xray >/dev/null; then echo '专用账号仍有残留'; exit 1; fi
[[ -z "$(ss -H -ltn '( sport = :443 or sport = :8443 )')" ]]
result=0; (uninstall_node >/dev/null 2>&1) || result=$?
[[ "$result" == 1 ]] # 原命令在已经无残留时明确返回“未发现”，不创建或删除其他资源。
printf '真实 Nginx 停止、节点/证书/Token/日志/账号/管理入口卸载及重复检查通过\n'
