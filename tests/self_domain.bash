#!/usr/bin/env bash
set -Eeuo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=/dev/null
source <(sed '$d' "$ROOT/install.sh")
APT_HISTORY=/nonexistent/vless-apt-history # 测试不得读取主机的 apt 历史。
TEST_DIR="$(mktemp -d)"
trap 'rm -rf -- "$TEST_DIR"' EXIT
CONFIG_DIR="$TEST_DIR/xray"; CONFIG="$CONFIG_DIR/config.json"; MARKER="$CONFIG_DIR/.vless-reality-owned"
LINK_FILE="$TEST_DIR/link.txt"; SELF_DIR="$TEST_DIR/self"; SELF_WEB="$TEST_DIR/web"; SELF_SITE="$TEST_DIR/site.conf"
SELF_RENEW_SERVICE="$TEST_DIR/cert.service"; SELF_RENEW_TIMER="$TEST_DIR/cert.timer"
mkdir -p "$CONFIG_DIR"
need_root() { :; }
ensure_dns_tool() { :; } # 此测试使用下方的 DNS 回复替身，不访问系统包管理器。
chown() { :; }
public_ipv4() { printf '203.0.113.1'; }
DNS_CASE=valid
DNS_RETRY_DELAY=0
self_dns_query() {
    case "$DNS_CASE" in
        NXDOMAIN|SERVFAIL|REFUSED) printf ';; status: %s, id: 1\n' "$DNS_CASE"; return 0 ;;
        timeout) printf 'communications error: timed out\n' >&2; return 9 ;;
        noheader) printf 'unrecognized response\n'; return 0 ;;
        aaaa-error) if [[ "$3" == AAAA ]]; then printf ';; status: SERVFAIL, id: 1\n'; return 0; fi ;;
        resolver-error) if [[ "$1" == 8.8.8.8 ]]; then printf ';; status: REFUSED, id: 1\n'; return 0; fi ;;
    esac
    printf ';; ->>HEADER<<- status: NOERROR, id: 1\n'
    if [[ "$3" == A ]]; then
        case "$DNS_CASE" in
            valid|aaaa-error|resolver-error) printf '%s 60 IN A 203.0.113.1\n' "$2" ;;
            wrong) printf '%s 60 IN A 203.0.113.2\n' "$2" ;;
            cname) printf '%s 60 IN CNAME cdn.example.com.\n%s 60 IN A 203.0.113.1\n' "$2" "$2" ;;
            missing) : ;;
        esac
    elif [[ "$DNS_CASE" == ipv6 ]]; then printf '%s 60 IN AAAA 2001:db8::1\n' "$2"; fi
}
self_dns_check node.example.com
for DNS_CASE in wrong cname missing ipv6; do
    if self_dns_check node.example.com >/dev/null 2>&1; then echo "DNS 应拒绝 $DNS_CASE"; exit 1; fi
done
for DNS_CASE in NXDOMAIN SERVFAIL REFUSED timeout noheader aaaa-error resolver-error; do
    if output="$(self_dns_check node.example.com 2>&1)"; then echo "DNS 应拒绝 $DNS_CASE"; exit 1; fi
    [[ "$output" == *'node.example.com'* ]]
    case "$DNS_CASE" in
        NXDOMAIN|SERVFAIL|REFUSED) [[ "$output" == *"$DNS_CASE"* ]] ;;
        timeout) [[ "$output" == *'未完成'* ]] ;;
        noheader) [[ "$output" == *'UNKNOWN'* ]] ;;
        aaaa-error) [[ "$output" == *'AAAA'*'SERVFAIL'* ]] ;;
        resolver-error) [[ "$output" == *'8.8.8.8'*'REFUSED'* ]] ;;
    esac
done
DNS_CASE=wrong
output="$(self_dns_check node.example.com 2>&1 || true)"
[[ "$output" == *'203.0.113.2'*'203.0.113.1'* ]]
# 网络超时重试：偶发超时后成功即通过；持续超时共尝试 3 次；记录错误不重试。
(
    flaky_query() { printf '%s\n' "$*" >> "$TEST_DIR/dns-attempts"; [[ -f "$TEST_DIR/dns-attempts.ok" ]] || { touch "$TEST_DIR/dns-attempts.ok"; return 9; }; }
    real_query="$(declare -f self_dns_query)"
    eval "${real_query/self_dns_query/base_dns_query}"
    self_dns_query() { flaky_query "$@" || return 9; base_dns_query "$@"; }
    DNS_CASE=valid; rm -f "$TEST_DIR/dns-attempts" "$TEST_DIR/dns-attempts.ok"
    output="$(self_dns_checked_query 1.1.1.1 node.example.com A 2>&1)"
    [[ "$output" == *'203.0.113.1'* && "$(wc -l < "$TEST_DIR/dns-attempts")" == 2 ]]
)
(
    self_dns_query() { printf 'x\n' >> "$TEST_DIR/dns-timeouts"; return 9; }
    rm -f "$TEST_DIR/dns-timeouts"
    output="$(self_dns_checked_query 8.8.8.8 node.example.com AAAA 2>&1)" && exit 1
    [[ "$output" == *'8.8.8.8 查询 node.example.com 的 AAAA 记录未完成（已尝试 3 次）'* && "$(wc -l < "$TEST_DIR/dns-timeouts")" == 3 ]]
    self_dns_query() { printf 'x\n' >> "$TEST_DIR/dns-nx"; printf ';; status: NXDOMAIN, id: 1\n'; }
    rm -f "$TEST_DIR/dns-nx"
    output="$(self_dns_checked_query 8.8.8.8 node.example.com A 2>&1)" && exit 1
    [[ "$output" == *'NXDOMAIN'* && "$(wc -l < "$TEST_DIR/dns-nx")" == 1 ]]
)
# 诊断不得显示内部通过标记（一个解析器通过、另一个失败时也一样）。
for DNS_CASE in wrong resolver-error; do
    output="$(self_dns_check node.example.com 2>&1 || true)"; [[ -n "$output" && "$output" != *vless-dns-verified* ]]
done
(
    self_dns_resolver_check() { printf '解析器 %s 附加输出\n' "$3" >&2; }
    if output="$(self_dns_check node.example.com 2>&1)"; then exit 1; fi
    [[ "$output" == *'附加输出'* && "$output" != *vless-dns-verified* ]]
)
# Bash 5.0 不能 wait 较早的进程替换（返回 127）：结论只看检查输出，不受 wait 退出码影响。
(
    wait() { return 127; }
    DNS_CASE=valid; self_dns_check node.example.com
    for DNS_CASE in wrong cname ipv6 resolver-error; do
        if output="$(self_dns_check node.example.com 2>&1)"; then echo "Bash 5.0 下 DNS 应拒绝 $DNS_CASE"; exit 1; fi
        [[ "$output" != *vless-dns-verified* ]]
    done
)
DNS_CASE=valid
PORT=443; SNI=node.example.com; SERVER_IP=203.0.113.1; NODE_NAME=Test; PUBLIC_KEY=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB; SHORT_ID=0123456789abcdef
NODE_MODE=self; VLESS_DECRYPTION=none
write_config 00000000-0000-4000-8000-000000000000 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
write_marker
load_metadata
[[ "$NODE_MODE" == self ]]
jq -e '.inbounds[0].streamSettings.realitySettings.target=="127.0.0.1:8443"' "$CONFIG" >/dev/null
show_node >/dev/null
[[ "$(< "$LINK_FILE")" == *'@node.example.com:443?'* && "$(< "$LINK_FILE")" == *'sni=node.example.com&'* ]]
refresh_ip >/dev/null
[[ "$(< "$LINK_FILE")" != *'@203.0.113.1'* ]]
if (change_port 8444 >/dev/null 2>&1); then echo '自有域名不能改到其他端口'; exit 1; fi
if (change_sni auto >/dev/null 2>&1); then echo '自有域名不能切到第三方 SNI'; exit 1; fi
SELF_METHOD=http; SELF_EMAIL=admin@example.com
port_free() { [[ "$1" != "${OCCUPIED:-}" ]]; }
for OCCUPIED in 443 8443 80; do
    if (self_preflight >/dev/null 2>&1); then echo "应拒绝占用端口 $OCCUPIED"; exit 1; fi
done
unset OCCUPIED
self_preflight
NODE_MODE=external; write_config 00000000-0000-4000-8000-000000000000 AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
jq -e '.inbounds[0].streamSettings.realitySettings.target=="node.example.com:443"' "$CONFIG" >/dev/null
write_marker
# 兼容旧版六行安装记录。
sed -i '7,$d' "$MARKER"
load_metadata
[[ "$NODE_MODE" == external && "$CLIENT_ENCRYPTION" == none ]]
printf '自有域名 DNS、端口、元数据、链接和普通模式兼容测试通过\n'
